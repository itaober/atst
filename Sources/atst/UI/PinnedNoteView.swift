import SwiftUI

struct PinnedNoteView: View {
    @ObservedObject var run: TranslationRun
    @ObservedObject var layout: TooltipLayout
    let framed: Bool
    let phoneticEnabled: Bool
    let explanationEnabled: Bool
    var onClose: () -> Void
    var onSize: (CGSize) -> Void
    @State private var expanded: Bool

    init(
        run: TranslationRun, layout: TooltipLayout, configuration: AppConfiguration, framed: Bool = true,
        onClose: @escaping () -> Void, onSize: @escaping (CGSize) -> Void
    ) {
        self.run = run
        self.layout = layout
        self.framed = framed
        phoneticEnabled = configuration.phoneticEnabled
        explanationEnabled = configuration.smartExplanationEnabled
        _expanded = State(initialValue: configuration.smartExplanationExpandedByDefault)
        self.onClose = onClose
        self.onSize = onSize
    }

    private enum Metric {
        static let glassInset: CGFloat = 5
        static let horizontalPadding: CGFloat = 11
        static let verticalPadding: CGFloat = 8
        static let headerHeight: CGFloat = 22
        static let spacing: CGFloat = 6
    }

    /// Where the first row of content starts, from the window's top-left.
    static let contentOffset = CGSize(
        width: Metric.glassInset + Metric.horizontalPadding,
        height: Metric.glassInset + Metric.verticalPadding + Metric.headerHeight + Metric.spacing
    )

    var body: some View {
        Group {
            if framed {
                stack(horizontal: Metric.horizontalPadding, vertical: Metric.verticalPadding)
                    .modifier(AdaptiveGlassSurface(cornerRadius: 10, border: .accent))
                    .padding(Metric.glassInset)
            } else {
                stack(horizontal: 16, vertical: 16)
            }
        }
        .readSize(onSize)
        .onChange(of: run.state.currentOutput.untranslatable, initial: true) { _, keepSource in
            if keepSource { expanded = true }
        }
    }

    private func stack(horizontal: CGFloat, vertical: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Metric.spacing) {
            if framed { header }
            SmoothHeight {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: max(75, layout.maxContentHeight - (framed ? 48 : vertical * 2)))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, horizontal)
        .padding(.vertical, vertical)
        .frame(width: TooltipSizing.preferredWidth(forSource: run.state.sourceText), alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "pin.fill").foregroundStyle(Color.accentColor)
                .accessibilityLabel(L.pick("Pinned note", "已固定"))
            Text(run.state.sourceText)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            HeaderIconButton(icon: "xmark", title: L.pick("Close note", "关闭便签"), action: onClose)
                .padding(.trailing, -1)
        }
        .font(.system(size: 11, weight: .medium))
        .frame(height: Metric.headerHeight)
        .background(WindowDragHandle())
    }

    @ViewBuilder
    private var content: some View {
        switch run.state {
        case .text(let segments):
            if !segments.api.isEmpty { APISegmentsBlock(segments: segments.api) }
            if let ai = segments.ai {
                if !segments.api.isEmpty { Divider() }
                AISegmentBlock(
                    segment: ai, descriptionExpanded: expanded, toggleExpand: { withAnimation(TooltipMotion.glide) { expanded.toggle() } },
                    phoneticEnabled: phoneticEnabled, smartExplanationEnabled: explanationEnabled,
                    sourceText: segments.source, sourceLanguage: segments.choice.source
                )
            }
        case .screenshotStreaming(_, let output, _, _), .screenshotSuccess(let output, _, _):
            TranslationItems(output: output)
        case .failure(let error):
            Text(error.title).foregroundStyle(.secondary)
            if let message = error.message { Text(message).font(.caption) }
        default:
            ProgressView().controlSize(.small)
        }
    }
}
