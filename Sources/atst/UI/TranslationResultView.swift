import AppKit
import SwiftUI

struct TranslationResultView: View {
    @ObservedObject var viewModel: TranslatorViewModel
    @ObservedObject var layout: TooltipLayout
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

    private let cornerRadius: CGFloat = 10

    private enum ContentInset {
        static let horizontal: CGFloat = 11
        static let top: CGFloat = 8
        static let bottom: CGFloat = 7
    }

    private let dragHandleBottomBleed: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            SmoothHeight(isAnimated: layout.isAnimated, page: page, transition: pageTransition) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        content(descriptionExpanded: descriptionExpanded)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: max(75, layout.maxContentHeight - 48))
                .frame(width: preferredTooltipWidth - ContentInset.horizontal * 2)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(glide, value: page)
        .padding(.horizontal, ContentInset.horizontal)
        .padding(.top, ContentInset.top)
        .padding(.bottom, ContentInset.bottom)
        .modifier(GlidingFrame(width: preferredTooltipWidth))
        .animation(glide, value: preferredTooltipWidth)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(AdaptiveGlassSurface(cornerRadius: cornerRadius))
        .padding(5)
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

    private var header: some View {
        HStack(spacing: 6) {
            if let backTitle {
                HeaderIconButton(icon: "chevron.left", title: backTitle, action: onBack)
                    .padding(.leading, -5)
            }
            if case .text(let segments) = viewModel.state {
                languageMenus(segments)
            } else {
                headerLabel(headerTitle)
            }
            if let dot = statusDot {
                Circle()
                    .fill(dot.color)
                    .frame(width: 6, height: 6)
                    .frame(width: 12, height: 20)
                    .contentShape(Rectangle())
                    .panelHelp(dot.tooltipText)
                    .accessibilityLabel(Text(dot.tooltipText))
                    .padding(.leading, -4)
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                if case .text(let segments) = viewModel.state {
                    if viewModel.backDestination != .input {
                        HeaderIconButton(icon: "pencil", title: L.pick("Edit source text", "修改原文")) {
                            viewModel.editSource(segments.source)
                        }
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
                if canPin {
                    HeaderIconButton(icon: "pin", title: L.pick("Keep on screen", "固定在屏幕上"), action: onPin)
                }
                HeaderIconButton(icon: "xmark", title: L.pick("Close (Esc)", "关闭（Esc）"), action: onClose)
            }
            .padding(.trailing, -1)
        }
        .background(
            WindowDragHandle()
                .padding(.top, -ContentInset.top)
                .padding(.bottom, -dragHandleBottomBleed)
                .padding(.horizontal, -ContentInset.horizontal)
        )
    }

    private var backTitle: String? {
        switch viewModel.backDestination {
        case .settings: return L.pick("Back to settings", "返回设置")
        case .result: return L.pick("Back to the translation", "返回译文")
        case .input: return L.pick("Back to editing", "返回修改原文")
        case nil: return nil
        }
    }

    private func headerLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium, design: .rounded))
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
                .font(.system(size: 9, weight: .semibold))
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
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .lineLimit(1)
                .padding(.horizontal, 5)
                .frame(height: 20)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(HeaderControlStyle())
        .menuIndicator(.hidden)
        .panelHelp(help)
    }

    private var headerTitle: String {
        switch viewModel.state {
        case .screenshotLoading(_, let model, _),
             .screenshotStreaming(_, _, let model, _),
             .screenshotSuccess(_, _, let model):
            return model.isEmpty ? Branding.appName : model
        case .input:
            return viewModel.backDestination == .result
                ? L.pick("Edit source text", "修改原文") : L.pick("Type to translate", "输入翻译")
        case .glossary(let term):
            return viewModel.configuration.glossary.contains { $0.id == term.id }
                ? L.pick("Edit glossary term", "修改术语译法") : L.pick("Add to glossary", "加入术语表")
        case .imageConfirmation: return L.pick("Screenshot", "截图翻译")
        case .idle, .text, .failure:
            return Branding.appName
        }
    }

    private var canPin: Bool {
        switch viewModel.state {
        case .text(let segments):
            return segments.hasAnyContent
        case .screenshotStreaming(_, let output, _, _):
            return !output.result.isEmpty
        case .screenshotSuccess:
            return true
        case .idle, .input, .glossary, .imageConfirmation, .screenshotLoading, .failure:
            return false
        }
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

    private enum StatusDot {
        case success
        case untranslatable
        case partial
        case failure

        var color: Color {
            switch self {
            case .success: return .green
            case .partial: return .orange
            case .untranslatable: return .gray
            case .failure: return .red
            }
        }

        var tooltipText: String {
            switch self {
            case .success:
                return L.pick("Translated", "翻译完成")
            case .partial:
                return L.pick("Some services failed", "部分翻译服务没有返回结果")
            case .untranslatable:
                return L.pick(
                    "Nothing to translate. It may be a name or already in the target language",
                    "没有对应译文，可能是专有名词，或原文已是目标语言"
                )
            case .failure:
                return L.pick("Translation failed", "翻译失败")
            }
        }
    }

    private var statusDot: StatusDot? {
        switch viewModel.state {
        case .text(let segments):
            return statusDot(for: segments)
        case .screenshotSuccess(let output, _, _):
            return output.untranslatable ? .untranslatable : .success
        case .failure:
            return .failure
        case .idle, .input, .glossary, .imageConfirmation, .screenshotLoading, .screenshotStreaming:
            return nil
        }
    }

    private func statusDot(for segments: TextSegments) -> StatusDot? {
        if segments.bothDisabled { return nil }
        var successes = 0
        var failures = 0
        var untranslatables = 0
        var pending = 0
        for segment in segments.allSegments {
            switch segment.state {
            case .success(let output, _, _, _):
                if output.untranslatable {
                    untranslatables += 1
                } else {
                    successes += 1
                }
            case .failure:
                failures += 1
            case .loading, .streaming:
                pending += 1
            }
        }
        if pending > 0 { return nil }
        if failures > 0, successes == 0, untranslatables == 0 { return .failure }
        if successes == 0, untranslatables > 0, failures == 0 { return .untranslatable }
        if failures > 0 { return .partial }
        return .success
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
            GlossaryForm(term: term, saved: viewModel.configuration.glossary, save: viewModel.saveGlossary)
        case .imageConfirmation(let consent):
            imageConfirmation(consent)
        case .text(let segments):
            textContent(segments, descriptionExpanded: expanded)
        case .screenshotLoading(let message, _, _):
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .screenshotStreaming(_, let output, _, _):
            TranslationItems(output: output)
        case .screenshotSuccess(let output, _, _):
            TranslationItems(output: output)
        case .failure(let error):
            failureBlock(error)
            HStack {
                Button(L.pick("Type text", "手动输入")) { viewModel.showInput() }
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
            VStack(alignment: .leading, spacing: 8) {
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
                    Divider().padding(.vertical, 1)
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
            HStack {
                if inputTooLong {
                    Text(L.pick("Too long. Shorten the text to translate.", "原文太长，请缩短后翻译。"))
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    Text(L.pick("Return: translate · Shift+Return: new line", "回车翻译 · Shift+回车换行"))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L.pick("Translate", "翻译")) { submitInput() }
                    .controlSize(.small)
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

    @State private var source: String
    @State private var translation: String
    @State private var target: String
    @State private var failure: String?

    init(term: GlossaryEntry, saved: [GlossaryEntry], save: @escaping (GlossaryEntry) throws -> Void) {
        self.saved = saved
        self.save = save
        _source = State(initialValue: term.source)
        _translation = State(initialValue: term.translation)
        _target = State(initialValue: term.targetLanguage)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GlossaryTermEditor(
                source: $source, translation: $translation, target: $target,
                saved: saved, focusesTranslation: true
            ) { term, _ in
                do {
                    try save(term)
                } catch {
                    failure = (error as? SettingsError)?.errorDescription ?? L.pick("Unable to save the term", "术语保存失败")
                }
            }
            Text(failure ?? L.pick(
                "Translating just this term shows your version at once. In a sentence, only AI translation follows it.",
                "以后单独翻译这个词，会直接显示你的译法；出现在句子里时，只有 AI 翻译会照用。"
            ))
            .font(.system(size: 11))
            .foregroundStyle(failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
            .fixedSize(horizontal: false, vertical: true)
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
        VStack(alignment: .leading, spacing: 2) {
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
                .font(.system(size: 10, weight: .semibold, design: .rounded))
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
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(phonetic)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.borderless)
                .panelHelp(L.pick("Play / \(phonetic)", "朗读 / \(phonetic)"))
            }

            Spacer(minLength: 4)

            if smartExplanationEnabled, segment.state.output.hasDescription {
                Button(action: toggleExpand) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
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
