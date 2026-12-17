import AppKit
import AVFoundation
import SwiftUI

// MARK: - Visual effect background

/// Shared NSVisualEffectView backdrop used by both the live tooltip and
/// pinned notes. Corner radius is applied at the layer level so AppKit
/// owns the rounded clip — this avoids the visible lag you get when SwiftUI
/// tries to clip a hosted NSVisualEffectView during a frame-by-frame resize.
struct VisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = true
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.layer?.cornerRadius = cornerRadius
    }
}

// MARK: - Adaptive glass surface

/// On macOS 26+ with a Swift 6.2+ toolchain this uses native Liquid Glass.
/// Older compilers or runtime OS versions keep the established AppKit
/// `NSVisualEffectView` material, so the package still builds and runs on
/// macOS 14+.
struct AdaptiveGlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    let fallbackMaterial: NSVisualEffectView.Material

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            liquidGlassSurface(content)
        } else {
            fallbackSurface(content)
        }
        #else
        fallbackSurface(content)
        #endif
    }

    private func fallbackSurface(_ content: Content) -> some View {
        content
            .background(VisualEffectBackground(material: fallbackMaterial, cornerRadius: cornerRadius))
    }

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    private func liquidGlassSurface(_ content: Content) -> some View {
        content
            .glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
    }
    #endif
}

/// A pinned window keeps the popover's material and edge, so pinning only
/// takes the arrow away. Empty space drags the window.
struct PinnedSurface: View {
    let cornerRadius: CGFloat

    var body: some View {
        ZStack {
            VisualEffectBackground(material: .popover, cornerRadius: cornerRadius)
            WindowDragHandle()
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
    }
}

/// Scrolls without a scroll bar, which takes a wide strip out of a small
/// floating window once a mouse is attached. An edge with more content
/// beyond it fades out instead.
struct FadingScrollView<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @State private var contentFrame: CGRect = .zero
    @State private var viewport: CGRect = .zero
    private let fade: CGFloat = 20

    var body: some View {
        // Both frames are read in window coordinates: the scroll view hosts
        // its content separately, so preferences don't reach out of it.
        ScrollView {
            content()
                .background(FrameReader(frame: $contentFrame))
        }
        .scrollIndicators(.never)
        .background(FrameReader(frame: $viewport))
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(moreAbove ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(moreBelow ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: fade)
            }
            .animation(.easeOut(duration: 0.15), value: moreAbove)
            .animation(.easeOut(duration: 0.15), value: moreBelow)
        }
    }

    private var moreAbove: Bool { contentFrame.minY < viewport.minY - 1 }
    private var moreBelow: Bool { contentFrame.maxY > viewport.maxY + 1 }
}

private struct FrameReader: View {
    @Binding var frame: CGRect

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .onAppear { frame = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { _, new in frame = new }
        }
    }
}

// MARK: - Motion

enum TooltipMotion {
    static let glide = Animation.smooth(duration: 0.18)
}

/// A plain `.frame` reports only its final size while it animates. Being
/// `Animatable`, this one lays out every step, so the panel can follow along.
struct GlidingFrame: ViewModifier, Animatable {
    var width: CGFloat?
    var height: CGFloat?

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(width ?? 0, height ?? 0) }
        set {
            if width != nil { width = newValue.first }
            if height != nil { height = newValue.second }
        }
    }

    func body(content: Content) -> some View {
        content.frame(width: width, height: height, alignment: .topLeading)
    }
}

/// Keeps a tooltip's height in step with its content and glides to each new
/// size. SwiftUI owns the whole animation, AppKit only follows the fitting
/// size frame by frame. Changing `page` also swaps the content with
/// `transition`.
struct SmoothHeight<Content: View>: View {
    var isAnimated = true
    var page = 0
    var transition: AnyTransition = .opacity
    @ViewBuilder var content: () -> Content

    @State private var height: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            content()
                .readHeight(follow)
                .id(page)
                .transition(transition)
        }
        .modifier(GlidingFrame(height: glides ? height : nil))
        .clipped()
        .animation(glides ? TooltipMotion.glide : nil, value: page)
    }

    private var glides: Bool { isAnimated && !reduceMotion }

    private func follow(_ natural: CGFloat) {
        if glides, height != nil {
            withAnimation(TooltipMotion.glide) { height = natural }
        } else {
            height = natural
        }
    }
}

/// New pages arrive from the right and leave to the left. Going back mirrors
/// it. The direction is read while the transition runs because a leaving view
/// keeps the values it was last rendered with.
struct PageSlide: Transition {
    let isGoingBack: @MainActor () -> Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let distance = phase.value * (isGoingBack() ? 14 : -14)
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .offset(x: distance)
    }
}

// MARK: - Header controls

/// Quiet until hovered, so the header stays calm while every clickable part
/// still answers the pointer.
struct HeaderControlStyle: ButtonStyle {
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        Control(configuration: configuration, isOn: isOn)
    }

    private struct Control: View {
        let configuration: Configuration
        let isOn: Bool
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : isHovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : isHovered ? 0.08 : 0))
                )
                .background(PointerTracker { isHovered = $0 })
                .animation(.easeOut(duration: 0.12), value: isHovered)
        }
    }
}

extension View {
    /// SwiftUI's `help` goes through the same hover tracking as `onHover`, so
    /// floating panels hand the text to AppKit's own tooltips instead.
    func panelHelp(_ text: String) -> some View {
        overlay(PanelHelp(text: text))
    }
}

private struct PanelHelp: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> PassthroughView { PassthroughView() }

    func updateNSView(_ view: PassthroughView, context: Context) { view.toolTip = text }

    final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// SwiftUI's `onHover` stays silent while atst is in the background,
    /// which is how every floating window is used.
    func onPointerHover(_ action: @escaping (Bool) -> Void) -> some View {
        background(PointerTracker(onChange: action))
    }
}

/// SwiftUI's `onHover` stays silent while atst is in the background, which is
/// how every tooltip is used, so the pointer is tracked by AppKit directly.
private struct PointerTracker: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView(onChange: onChange) }

    func updateNSView(_ view: TrackingView, context: Context) { view.onChange = onChange }

    final class TrackingView: NSView {
        var onChange: (Bool) -> Void
        private var isInside = false

        init(onChange: @escaping (Bool) -> Void) {
            self.onChange = onChange
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self
            ))
            resync()
        }

        // A panel that hides under the pointer never sends the exit.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(resync), name: NSWindow.didChangeOcclusionStateNotification, object: window
                )
            }
            resync()
        }

        @objc private func resync() {
            guard let window, window.isVisible else { return report(false) }
            report(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
        }

        override func mouseEntered(with event: NSEvent) { report(true) }
        override func mouseExited(with event: NSEvent) { report(false) }

        private func report(_ inside: Bool) {
            guard inside != isInside else { return }
            isInside = inside
            onChange(inside)
        }
    }
}

struct HeaderIconButton: View {
    let icon: String
    let title: String
    var isOn = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(HeaderControlStyle(isOn: isOn))
        .fixedSize()
        .accessibilityLabel(title)
        .panelHelp(title)
    }
}

// MARK: - Preference keys + size / height readers

struct HeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct SizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 0, next.height > 0 {
            value = next
        }
    }
}

extension View {
    func readHeight(_ onChange: @escaping (CGFloat) -> Void) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: HeightPreferenceKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(HeightPreferenceKey.self, perform: onChange)
    }

    func readSize(_ onChange: @escaping (CGSize) -> Void) -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: SizePreferenceKey.self, value: proxy.size)
            }
        )
        .onPreferenceChange(SizePreferenceKey.self, perform: onChange)
    }
}

// MARK: - Markdown rendering

enum TooltipMarkdown {
    /// Inline-only parse that always returns *something*. Block elements
    /// (headings, code fences) get collapsed to plain text — that's fine
    /// because our `<atst-desc>` is conventional inline-style content.
    static func render(_ source: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let attr = try? AttributedString(markdown: source, options: options) {
            return attr
        }
        return AttributedString(source)
    }
}

/// Indented explanation block with an accent-coloured leading bar.
/// Shared between live tooltip and pinned notes so the look stays in sync.
/// Generous line spacing keeps multi-line descriptions from feeling cramped;
/// the leading bar runs the full height of the rendered text.
struct TooltipDescription: View {
    let markdown: String

    var body: some View {
        // Collapse the model's `\n\n` paragraph breaks to single newlines —
        // SwiftUI's markdown renderer turns each blank line into a hefty
        // paragraph gap that looks airy inside a small tooltip section.
        // After the collapse `lineSpacing(2)` still gives readable
        // multi-line copy without the "balloon" feel.
        Text(TooltipMarkdown.render(compactedMarkdown))
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Color.accentColor.opacity(0.45))
                    .frame(width: 2)
            }
    }

    /// Squeeze runs of 2+ newlines down to a single newline so the rendered
    /// markdown doesn't leave a tall blank line between a bold header (e.g.
    /// `**💡 解释**`) and its body paragraph.
    private var compactedMarkdown: String {
        markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\n{2,}", with: "\n", options: .regularExpression)
    }
}

// MARK: - Shared sizing rules

/// Width rules used by both the live tooltip and pinned notes.
///
/// The two views render the same kind of content (translation segments)
/// and would visibly drift if they computed widths independently. Anyone
/// changing the threshold or the wide/narrow values should do it here so
/// pinned notes stay visually consistent with the live tooltip they were
/// captured from.
enum TooltipSizing {
    static let narrowWidth: CGFloat = 320
    static let wideWidth: CGFloat = 480

    /// Long-source threshold: anything beyond ~one English sentence (or
    /// containing a newline) reads better in the wider column. Below this
    /// the narrow width gives single words / short phrases the tighter,
    /// more iconic look they deserve.
    static func preferredWidth(forSource source: String) -> CGFloat {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > 80 || trimmed.contains("\n") {
            return wideWidth
        }
        return narrowWidth
    }
}

// MARK: - Live tooltip layout state

/// Carries the maximum height the tooltip's scrollable content can occupy.
///
/// `FloatingPanelController` updates this whenever the panel's position
/// changes (on initial `show`, on `setContentSize`, and on every drag
/// completion). The SwiftUI view applies it as `frame(maxHeight: ...)`
/// on its inner `ScrollView`, so:
///
///   - When natural content height ≤ `maxContentHeight`, the ScrollView
///     reports the content's natural height and shows no scroll bar.
///   - When natural content height > `maxContentHeight`, the ScrollView
///     caps at that height and a scroll bar appears.
///
/// Drag the panel to a screen position with more room above the bottom
/// edge, and the limit grows; if the content now fits, the scroll bar
/// disappears automatically.
@MainActor
final class TooltipLayout: ObservableObject {
    /// `.infinity` means "no cap" — used during the very first layout pass
    /// before the controller has measured the screen.
    @Published var maxContentHeight: CGFloat = .infinity
    /// Off while the panel is hidden or being placed.
    @Published var isAnimated = false
}

// MARK: - Window drag handle

/// A transparent AppKit shim used as the `.background` of a SwiftUI view
/// to make that region drag the enclosing `NSWindow` when the user
/// presses-and-drags. Layered behind the tooltip's header HStack so the
/// model-name strip + spacer area initiate window drag, while the inline
/// buttons (refresh / pin / close) continue to capture their own clicks
/// because they sit *on top* of the background.
///
/// Pairs with `panel.isMovable = true`. Cursor switches to `openHand`
/// when hovering over the drag area so the affordance is discoverable.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DragInitiatorView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DragInitiatorView: NSView {
    private var trackingArea: NSTrackingArea?

    override func mouseDown(with event: NSEvent) {
        // performDrag enters a modal mouse-tracking loop owned by the
        // window server; it returns when the user releases the mouse.
        window?.performDrag(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        // `.cursorUpdate` lets us swap the cursor only while the mouse is
        // over the drag region — no global cursor stack manipulation.
        // `.inVisibleRect` keeps the tracking area aligned with our
        // (possibly resized) bounds automatically.
        let area = NSTrackingArea(
            rect: .zero,
            options: [.cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.openHand.set()
    }
}

// MARK: - Speech

/// Tiny `AVSpeechSynthesizer` wrapper used by tooltip footers to pronounce
/// the source text when the phonetic pill is tapped. Picks a voice whose
/// language matches the detected language of the text.
@MainActor
final class TooltipSpeaker {
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String, language: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = Self.voice(for: language ?? LanguageDetector.detect(trimmed)?.code ?? "en")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }

    /// Detected tags look like "en" / "zh-Hans" while installed voices are
    /// region-tagged ("en-US" / "zh-CN"), so match on the primary subtag
    /// and let the system default fill in when nothing is installed.
    private static func voice(for language: String) -> AVSpeechSynthesisVoice? {
        let primary = LanguageDetector.primary(language)
        let preferred: String? = switch language {
        case "zh", "zh-Hans": "zh-CN"
        case "zh-Hant": "zh-TW"
        default: nil
        }
        if let preferred, let voice = AVSpeechSynthesisVoice(language: preferred) {
            return voice
        }
        return AVSpeechSynthesisVoice.speechVoices()
            .first { $0.language.hasPrefix(primary + "-") || $0.language == primary }
    }
}
