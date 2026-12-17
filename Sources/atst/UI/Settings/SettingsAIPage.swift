import SwiftUI

struct SettingsAIPage: View {
    @Binding var draft: AppConfiguration
    @ObservedObject var settingsStore: SettingsStore
    var save: () -> Void
    var debouncedSave: () -> Void
    var openPromptsPage: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsSection {
                    SettingsToggleRow(
                        title: L.pick("Enable AI translation", "启用 AI 翻译"),
                        subtitle: L.pick("Text goes to the service you set up below", "文字会发给下面填写的服务"),
                        isOn: $draft.aiEnabled,
                        onChange: save
                    )
                }
                modelSection
                SettingsAITrial(draft: draft, settingsStore: settingsStore)
                SettingsSection(title: L.pick("Output", "译文")) {
                    SettingsNavRow(
                        title: L.pick("Translation preferences", "翻译偏好"),
                        subtitle: L.pick("Set the tone, wording and what to explain", "自定义语气、用词和注释要求"),
                        action: openPromptsPage
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Phonetics", "音标"),
                        subtitle: L.pick("Show how an English word is pronounced", "翻译英文单词时显示国际音标"),
                        isOn: $draft.phoneticEnabled,
                        onChange: save
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Smart explanations", "智能注释"),
                        subtitle: L.pick("Explain words and idioms under the translation", "在译文下面解释词义、习语和术语"),
                        isOn: $draft.smartExplanationEnabled,
                        onChange: save
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Open explanations right away", "默认展开注释"),
                        subtitle: L.pick("Turn off to open them with a click", "关闭后点一下译文旁的箭头再看"),
                        isOn: $draft.smartExplanationExpandedByDefault,
                        onChange: save
                    )
                    .disabled(!draft.smartExplanationEnabled)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: 500)
    }

    private var modelSection: some View {
        let overrides = settingsStore.overrides
        let locked = overrides.locks(\.baseURL) || overrides.locks(\.apiKey)
        return SettingsSection(title: L.pick("AI service · OpenAI-compatible", "AI 服务 · 兼容 OpenAI 接口")) {
            SettingsTextRow(
                title: L.pick("Service address", "服务地址"),
                subtitle: L.pick("The base URL your provider gives you, or a server on this Mac", "服务商提供的接口地址，也可以是本机模型"),
                text: $draft.baseURL,
                placeholder: "http://localhost:11434/v1",
                onChange: debouncedSave
            )
            .disabled(locked)
            if draft.chatCompletionsURL == nil {
                SettingsNotice(text: L.pick("Use an HTTPS address or a server on this Mac.", "请填写 HTTPS 地址，或本机服务的地址"), isWarning: true)
                    .padding(.horizontal, 10)
            }
            SettingsTextRow(
                title: L.pick("API key", "API 密钥"),
                subtitle: L.pick("Kept in your Mac's Keychain", "保存在系统钥匙串"),
                text: $draft.apiKey,
                placeholder: L.pick("Optional for local models", "本机模型可留空"),
                isSecure: true,
                onChange: debouncedSave
            )
            .disabled(locked || draft.chatCompletionsURL == nil)
            if !locked && !draft.access.ai.isEmpty && draft.apiKey.isEmpty {
                SettingsNotice(text: L.pick(
                    "Your previous key stays with its original service. Enter a new one if needed.",
                    "原密钥仅用于原服务。新服务如需密钥，请重新填写。"
                ))
                .padding(.horizontal, 10)
            }
            SettingsTextRow(
                title: L.pick("Text model", "翻译模型"),
                text: $draft.textModel,
                placeholder: L.pick("Model name from your service", "填写服务提供的模型名"),
                onChange: debouncedSave
            )
            .disabled(overrides.locks(\.textModel))
            SettingsTextRow(
                title: L.pick("Screenshot model", "截图模型"),
                subtitle: L.pick("Reads screenshots when no text is found on this Mac", "本机认不出截图里的字时，用它看图翻译"),
                text: $draft.screenshotModel,
                placeholder: L.pick("Optional · must support images", "选填，需支持图片输入"),
                onChange: debouncedSave
            )
            .disabled(overrides.locks(\.screenshotModel))
            SettingsNumberRow(
                title: L.pick("Longest wait, in seconds", "最长等待秒数"),
                subtitle: L.pick("Stops if the service has not answered by then", "超过后提示超时，可以重试"),
                value: $draft.timeoutSeconds,
                format: .number,
                onChange: debouncedSave
            )
        }
    }
}

struct SettingsAITrial: View {
    let draft: AppConfiguration
    @ObservedObject var settingsStore: SettingsStore
    @State private var task: Task<Void, Never>?
    @State private var result: String?

    var body: some View {
        let host = draft.chatCompletionsURL?.host
        let canTry = host != nil && !draft.textModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return SettingsSection {
            SettingsRow(
                title: L.pick("Try these settings", "试试当前设置"),
                subtitle: canTry
                    ? L.pick("Sends “\(draft.sampleText)” to \(host ?? "")", "把「\(draft.sampleText)」发给 \(host ?? "")")
                    : L.pick("Enter an address and a text model first", "请先填写服务地址和翻译模型")
            ) {
                Button(task == nil ? L.pick("Test model", "试译示例") : L.pick("Cancel", "取消")) {
                    if task != nil { cancel() } else { run() }
                }
                .controlSize(.small)
                .disabled(!canTry)
            }
            if let result {
                Text(verbatim: result)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .onReceive(settingsStore.didClosePanel) { cancel() }
        .onDisappear { cancel() }
        .onChange(of: draft) { cancel() }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        result = nil
    }

    private func run() {
        result = nil
        task = Task { @MainActor in
            do {
                for try await item in OpenAIProvider(configuration: draft).translate(text: draft.sampleText) {
                    guard !Task.isCancelled else { return }
                    if item.isFinal {
                        let output = item.output
                        guard !output.result.isEmpty else { throw AppError.emptyTranslation }
                        let lines = [output.result, output.phonetic, output.description].compactMap { $0 }
                        result = String(lines.joined(separator: "\n").prefix(400))
                    }
                }
                guard !Task.isCancelled else { return }
                if result?.isEmpty != false { throw AppError.emptyTranslation }
            } catch {
                guard !Task.isCancelled else { return }
                result = (error as? AppError)?.errorDescription ?? L.pick("Test failed. Check your model.", "试译失败，请检查模型设置")
            }
            task = nil
        }
    }
}
