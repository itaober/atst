import AppKit
import SwiftUI

struct TranslationResultView: View {
    @ObservedObject var viewModel: TranslatorViewModel
    @ObservedObject var layout: TooltipLayout
    /// A pinned window shows the same page without the arrow; the pin in its
    /// bar unpins, which closes the window.
    var isPinned = false
    var onClose: () -> Void
    var onContentSizeChange: (CGSize) -> Void = { _ in }
    var onPin: () -> Void = {}
    var onRetake: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onSubmitInput: (String) -> Void = { _ in }
    var onBack: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var descriptionExpanded: Bool = false
    @State private var lastSeenSourceForExpansion: String = ""
    @State private var showLines = false
    @FocusState private var inputFocused: Bool

    private enum Metric {
        static let inset: CGFloat = 16
        static let spacing: CGFloat = 12
        static let barGap: CGFloat = 5
        static let controlHeight: CGFloat = 22
        static let cornerRadius: CGFloat = 10

        /// Height around the scrolling content: both insets, or the top inset
        /// and the bar, whose controls sit closer to the edge than the content.
        static func chrome(withBar: Bool) -> CGFloat {
            withBar ? inset + spacing + 1 + barGap * 2 + controlHeight : inset * 2
        }
    }

    var body: some View {
        SmoothHeight(isAnimated: layout.isAnimated, page: page, transition: pageTransition) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        content(descriptionExpanded: descriptionExpanded)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlayScrollers()
                }
                .frame(maxHeight: max(75, layout.maxContentHeight - Metric.chrome(withBar: showsActionBar)))
                .fixedSize(horizontal: false, vertical: true)
                if showsActionBar {
                    Divider()
                        .padding(.top, Metric.spacing)
                    actionBar
                        .frame(height: Metric.controlHeight)
                        .padding(.vertical, Metric.barGap)
                }
            }
            .frame(width: preferredTooltipWidth - Metric.inset * 2)
            // Inside the clip, so hover backgrounds that reach into the inset stay whole.
            .padding([.horizontal, .top], Metric.inset)
            .padding(.bottom, showsActionBar ? 0 : Metric.inset)
        }
        .animation(glide, value: page)
        .modifier(GlidingFrame(width: preferredTooltipWidth))
        .animation(glide, value: preferredTooltipWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if isPinned { PinnedSurface(cornerRadius: Metric.cornerRadius) }
        }
        .readSize(onContentSizeChange)
        .onReceive(viewModel.$state) { state in
            syncExpansion(for: state)
            if case .idle = state { showLines = false }
        }
    }

    private var glide: Animation? { layout.isAnimated && !reduceMotion ? TooltipMotion.glide : nil }

    private var page: Int {
        switch viewModel.state {
        case .input: return 0
        case .glossary: return 2
        default: return 1
        }
    }

    private var pageTransition: AnyTransition {
        AnyTransition(PageSlide { [viewModel] in viewModel.isGoingBack })
    }

    private var preferredTooltipWidth: CGFloat {
        if case .input = viewModel.state { return TooltipSizing.preferredWidth(forSource: viewModel.inputText) }
        return TooltipSizing.preferredWidth(forSource: viewModel.state.sourceText)
    }

    private var showsActionBar: Bool {
        if isPinned { return !viewModel.state.takesTyping }
        switch viewModel.state {
        case .text: return true
        case .screenshotStreaming, .screenshotSuccess: return viewModel.state.canPin
        case .idle, .input, .glossary, .imageConfirmation, .screenshotLoading, .failure: return false
        }
    }

    /// Languages and actions sit under the result, the way system popovers
    /// open on their content and keep secondary controls at the bottom.
    private var actionBar: some View {
        HStack(spacing: 0) {
            if case .text(let segments) = viewModel.state {
                languageMenus(segments)
            }
            Spacer(minLength: 8)
            if case .text(let segments) = viewModel.state {
                HeaderIconButton(icon: "pencil", title: L.pick("Edit source text", "修改原文")) {
                    if viewModel.backDestination == .input { onBack() } else { viewModel.editSource(segments.source) }
                }
                if GlossaryEntry.canSave(segments.source), segments.hasAnyTerminalSuccess {
                    HeaderIconButton(
                        icon: "book.closed", title: L.pick("Always translate this term my way", "加入术语表，固定它的译法"),
                        action: viewModel.editGlossary
                    )
                }
            }
            if anyFromCache {
                HeaderIconButton(
                    icon: "arrow.clockwise", title: L.pick("Saved result. Translate again", "这是缓存的译文，点击重新翻译")
                ) {
                    viewModel.refresh()
                }
            }
            if isPinned {
                HeaderIconButton(icon: "pin.fill", title: L.pick("Unpin and close", "取消固定并关闭"), isOn: true, action: onPin)
            } else if viewModel.state.canPin {
                HeaderIconButton(icon: "pin", title: L.pick("Keep on screen", "固定在屏幕上"), action: onPin)
            }
        }
        .padding(.trailing, -5)
    }

    private func subtitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func languageMenus(_ segments: TextSegments) -> some View {
        HStack(spacing: 0) {
            languageMenu(
                segments.sourceLanguage.map { LanguageDetector.displayName(for: $0) } ?? L.pick("Auto", "自动检测"),
                help: L.pick("Change the source language for this text", "更改原文语言，仅这次生效")
            ) {
                Picker(L.pick("Translate from", "原文语言"), selection: Binding(
                    get: { segments.choice.source }, set: viewModel.changeSource
                )) {
                    Text(L.pick("Detect automatically", "自动检测")).tag(String?.none)
                    Divider()
                    ForEach(TargetLanguagePreset.sourceCodes, id: \.self) { code in
                        Text(LanguageDetector.displayName(for: code)).tag(String?.some(code))
                    }
                }
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            languageMenu(
                TargetLanguagePreset.displayName(segments.targetLanguage),
                help: L.pick("Change the target language for this text", "更改译文语言，仅这次生效")
            ) {
                Picker(L.pick("Translate into", "译文语言"), selection: Binding(
                    get: { segments.targetLanguage }, set: viewModel.changeTarget
                )) {
                    ForEach(TargetLanguagePreset.all, id: \.self) { language in
                        Text(TargetLanguagePreset.displayName(language)).tag(language)
                    }
                }
            }
        }
        .padding(.leading, -5)
    }

    private func languageMenu<Items: View>(
        _ title: String, help: String, @ViewBuilder items: () -> Items
    ) -> some View {
        Menu {
            items()
                .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .padding(.horizontal, 5)
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(HeaderControlStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .panelHelp(help)
    }

    private var anyFromCache: Bool {
        if case .text(let segments) = viewModel.state {
            return segments.allSegments.contains { segment in
                if case .success(_, _, true, _) = segment.state { return true }
                return false
            }
        }
        return false
    }

    @ViewBuilder
    private func content(descriptionExpanded expanded: Bool) -> some View {
        switch viewModel.state {
        case .idle:
            placeholder(L.pick(
                "Select text, then press the translate hotkey",
                "选中文字，按下翻译快捷键"
            ))
        case .input:
            inputBox
        case .glossary(let term):
            subtitle(viewModel.configuration.glossary.contains { $0.id == term.id }
                     ? L.pick("Edit glossary term", "修改术语译法") : L.pick("Add to glossary", "加入术语表"))
            GlossaryForm(term: term, saved: viewModel.configuration.glossary, save: viewModel.saveGlossary, cancel: onBack)
        case .imageConfirmation(let consent):
            imageConfirmation(consent)
        case .text(let segments):
            textContent(segments, descriptionExpanded: expanded)
        case .screenshotLoading(let message, let model, _):
            subtitle(model.isEmpty ? Branding.appName : model)
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .screenshotStreaming(_, let output, let model, _), .screenshotSuccess(let output, _, let model):
            subtitle(model.isEmpty ? Branding.appName : model)
            TranslationItems(output: output)
        case .failure(let error):
            failureBlock(error)
            HStack {
                Button(L.pick("Type text", "手动输入")) {
                    if viewModel.backDestination == .input { onBack() } else { viewModel.showInput() }
                }
                if error.canRetake {
                    Button(L.pick("Select again", "重新框选"), action: onRetake)
                }
                Button(L.pick("Settings", "打开设置"), action: onOpenSettings)
            }.controlSize(.small)
        }
    }

    private func imageConfirmation(_ consent: ImageConsent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(consent.ocrEnabled
                 ? L.pick("No text recognised on this Mac", "本机未识别到文字")
                 : L.pick("On-device recognition is off", "未开启「在本机识别文字」"))
                .font(.system(size: 14, weight: .semibold))
            if let destination = consent.destination {
                Text(L.pick(
                    "Send the entire selected image to \(destination) for translation?",
                    "要把整个框选区域的图片发给 \(destination) 翻译吗？"
                ))
                Text(consent.model).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L.pick(
                    "The image stayed on your Mac. Enable text recognition or set up an AI model that accepts images.",
                    "图片未发送。请开启「在本机识别文字」，或设置支持图片的 AI 模型。"
                ))
            }
            HStack {
                if consent.ocrEnabled || consent.destination != nil {
                    Button(L.pick("Select again", "重新框选"), action: onRetake)
                } else {
                    Button(L.pick("Recognition settings", "截图设置")) {
                        viewModel.showGeneralSettings()
                        onOpenSettings()
                    }
                }
                Spacer()
                if consent.destination != nil {
                    Button(L.pick("Send this once", "仅这次发图")) { viewModel.confirmImage(consent.id) }
                } else {
                    Button(L.pick("AI settings", "打开 AI 设置")) {
                        viewModel.showAISettings()
                        onOpenSettings()
                    }
                }
            }
            .controlSize(.small)
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func recognizedLines(_ lines: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Button {
                    showLines.toggle()
                } label: {
                    Label(L.pick("Recognised text", "识别出的原文"), systemImage: showLines ? "chevron.down" : "chevron.right")
                }.buttonStyle(.plain)
                Spacer()
                Button(L.pick("Edit text", "修改识别结果")) { viewModel.editSource(lines) }.buttonStyle(.borderless)
                CopyButton(text: lines, tooltip: L.pick("Copy recognised text", "复制识别结果"))
            }.font(.caption)
            if showLines {
                Text(lines).font(.system(size: 12)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
        }
    }

    @ViewBuilder
    private func textContent(_ segments: TextSegments, descriptionExpanded expanded: Bool) -> some View {
        if let lines = segments.ocrLines { recognizedLines(lines) }
        if segments.bothDisabled {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if !segments.api.isEmpty {
                    APISegmentsBlock(
                        segments: segments.api, onRetry: viewModel.retry, onDisable: viewModel.disableAPIProvider,
                        onSettings: {
                            viewModel.showOnlineSettings()
                            onOpenSettings()
                        }
                    )
                }
                if !segments.api.isEmpty && segments.ai != nil {
                    Divider()
                }
                if let ai = segments.ai {
                    AISegmentBlock(
                        segment: ai,
                        descriptionExpanded: expanded,
                        toggleExpand: {
                            withAnimation(TooltipMotion.glide) { descriptionExpanded.toggle() }
                        },
                        phoneticEnabled: viewModel.configuration.phoneticEnabled,
                        smartExplanationEnabled: viewModel.configuration.smartExplanationEnabled,
                        sourceText: segments.source,
                        sourceLanguage: segments.choice.source,
                        onRetry: { viewModel.retry(.ai) },
                        onSettings: {
                            viewModel.showAISettings()
                            onOpenSettings()
                        }
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "switch.2")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L.pick(
                        "No translator enabled",
                        "未启用任何翻译方式"
                    ))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    Text(L.pick(
                        "Choose an online service or turn on AI translation.",
                        "请开启一个在线翻译服务，或开启 AI 翻译。"
                    ))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                viewModel.showOnlineSettings()
                onOpenSettings()
            } label: {
                Text(L.pick("Choose a service", "选择翻译服务"))
                    .font(.system(size: 12, weight: .medium))
            }
            .controlSize(.small)
        }
    }

    private var inputBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $viewModel.inputText)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .focused($inputFocused)
                .frame(minHeight: 56, maxHeight: 160)
                .fixedSize(horizontal: false, vertical: true)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(alignment: .topLeading) {
                    if viewModel.inputText.isEmpty {
                        Text(L.pick("Type or paste text to translate…", "输入或粘贴要翻译的文本…"))
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 11)
                            .padding(.top, 6)
                            .allowsHitTesting(false)
                    }
                }
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) { return .ignored }
                    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() {
                        return .ignored
                    }
                    submitInput()
                    return .handled
                }
            HStack(spacing: 8) {
                Text(inputTooLong
                     ? L.pick("Too long. Shorten the text to translate.", "原文太长，请缩短后翻译。")
                     : L.pick("Shift+Return: new line", "Shift+回车换行"))
                    .font(.system(size: 11))
                    .foregroundStyle(inputTooLong ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                Spacer()
                Button(L.pick("Cancel", "取消"), action: viewModel.backDestination == nil ? onClose : onBack)
                // Return is handled by the editor, which leaves it alone while
                // an input method is composing, so the button only looks default.
                Button(L.pick("Translate", "翻译")) { submitInput() }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputTooLong || viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear {
            DispatchQueue.main.async { inputFocused = true }
        }
    }

    private var inputTooLong: Bool {
        viewModel.inputText.utf8.count > TranslationInput.maxBytes
    }

    private func submitInput() {
        guard !inputTooLong else { return }
        let text = viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onSubmitInput(text)
    }

    private func failureBlock(_ error: DisplayError) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(error.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                if let message = error.message {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func syncExpansion(for state: TranslationState) {
        let source = state.sourceText
        guard !source.isEmpty else {
            lastSeenSourceForExpansion = ""
            return
        }

        if source != lastSeenSourceForExpansion {
            lastSeenSourceForExpansion = source
            descriptionExpanded = viewModel.configuration.smartExplanationExpandedByDefault
        }

        if case .text(let segments) = state,
           let ai = segments.ai,
           case .success(let output, _, _, _) = ai.state,
           output.untranslatable,
           viewModel.configuration.smartExplanationEnabled,
           output.hasDescription,
           !descriptionExpanded {
            descriptionExpanded = true
        }
    }
}

private struct GlossaryForm: View {
    let saved: [GlossaryEntry]
    let save: (GlossaryEntry) throws -> Void
    let cancel: () -> Void

    @State private var source: String
    @State private var translation: String
    @State private var target: String
    @State private var failure: String?

    init(term: GlossaryEntry, saved: [GlossaryEntry], save: @escaping (GlossaryEntry) throws -> Void, cancel: @escaping () -> Void) {
        self.saved = saved
        self.save = save
        self.cancel = cancel
        _source = State(initialValue: term.source)
        _translation = State(initialValue: term.translation)
        _target = State(initialValue: term.targetLanguage)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(failure ?? L.pick(
                "Translating just this term shows your version at once. In a sentence, only AI translation follows it.",
                "以后单独翻译这个词，会直接显示你的译法；出现在句子里时，只有 AI 翻译会照用。"
            ))
            .font(.system(size: 11))
            .foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            .fixedSize(horizontal: false, vertical: true)
            GlossaryTermEditor(
                source: $source, translation: $translation, target: $target,
                saved: saved, focusesTranslation: true, style: .popover, onCancel: cancel
            ) { term, _ in
                do {
                    try save(term)
                } catch {
                    failure = (error as? SettingsError)?.errorDescription ?? L.pick("Unable to save the term", "术语保存失败")
                }
            }
            .padding(.top, 4)
        }
    }
}

struct AISegmentBlock: View {
    let segment: ProviderSegment
    let descriptionExpanded: Bool
    let toggleExpand: () -> Void
    let phoneticEnabled: Bool
    let smartExplanationEnabled: Bool
    let sourceText: String
    var sourceLanguage: String? = nil
    var onRetry: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil

    private let speaker = TooltipSpeaker()

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            header
            content
            footer
            if let description = segment.state.output.description,
               !description.isEmpty,
               smartExplanationEnabled, descriptionExpanded {
                TooltipDescription(markdown: description)
                    .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(segment.modelHint ?? segment.displayName)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch segment.state {
        case .loading:
            HStack {
                ProgressView()
                    .controlSize(.small)
                Spacer()
            }
            .padding(.vertical, 2)
        case .streaming(_, let output):
            TranslationItems(output: output)
        case .success(let output, _, _, _):
            TranslationItems(output: output)
        case .failure(let error):
            SegmentFailureRow(error: error, onRetry: onRetry, onSettings: onSettings)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if phoneticEnabled, let phonetic = segment.state.output.phonetic, !phonetic.isEmpty {
                Button {
                    speaker.speak(sourceText, language: sourceLanguage)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 11))
                        Text(phonetic)
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.borderless)
                .panelHelp(L.pick("Play / \(phonetic)", "朗读 / \(phonetic)"))
            }

            Spacer(minLength: 4)

            if smartExplanationEnabled, segment.state.output.hasDescription {
                Button(action: toggleExpand) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10))
                        .frame(width: 18, height: 14)
                        .contentShape(Rectangle())
                        .rotationEffect(.degrees(descriptionExpanded ? 180 : 0))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .panelHelp(descriptionExpanded
                      ? L.pick("Collapse explanation", "收起注释")
                      : L.pick("Expand explanation", "展开注释"))
            }
        }
    }
}
