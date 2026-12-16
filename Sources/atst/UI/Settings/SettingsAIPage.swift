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
                SettingsSection(title: L.pick("AI translation", "AI 翻译")) {
                    SettingsToggleRow(
                        title: L.pick("Enable AI translation", "启用 AI 翻译"),
                        subtitle: L.pick("Sends text to your configured service.", "文字发给你配置的服务"),
                        isOn: $draft.aiEnabled,
                        onChange: save
                    )
                }
                modelSection
                SettingsAITrial(draft: draft, settingsStore: settingsStore)
                SettingsSection(title: L.pick("Output", "译文")) {
                    SettingsNavRow(
                        title: L.pick("Translation preferences", "翻译偏好"),
                        subtitle: L.pick("Customize translation and explanation rules", "自定义翻译和释义规则"),
                        action: openPromptsPage
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Phonetics", "音标"),
                        subtitle: L.pick("Show IPA for English words", "英文单词显示国际音标"),
                        isOn: $draft.phoneticEnabled,
                        onChange: save
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Smart explanations", "智能注释"),
                        subtitle: L.pick("Explain words, idioms and technical terms", "解释词义、习语和术语"),
                        isOn: $draft.smartExplanationEnabled,
                        onChange: save
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Expand by default", "展开注释"),
                        subtitle: L.pick("Show explanations automatically", "自动展开智能注释"),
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
        return SettingsSection(title: L.pick("OpenAI-compatible service", "OpenAI 兼容服务")) {
            SettingsTextRow(
                title: L.pick("Service address", "服务地址"),
                text: $draft.baseURL,
                placeholder: "http://localhost:11434/v1",
                onChange: debouncedSave
            )
            .disabled(locked)
            if draft.chatCompletionsURL == nil {
                Text(L.pick("Use HTTPS or a local server.", "请使用 HTTPS 或本机服务"))
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            SettingsSecureRow(
                title: L.pick("API key · saved in Keychain", "访问密钥 · 保存到钥匙串"),
                text: $draft.apiKey,
                placeholder: L.pick("Optional for local models", "本机模型可留空"),
                onChange: debouncedSave
            )
            .disabled(locked || draft.chatCompletionsURL == nil)
            if !locked && !draft.access.ai.isEmpty && draft.apiKey.isEmpty {
                Text(L.pick(
                    "Your previous key stays with its original service. Enter a new one if needed.",
                    "原密钥仅用于原服务。新服务如需密钥，请重新填写。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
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
                title: L.pick("Vision model", "截图模型"),
                text: $draft.screenshotModel,
                placeholder: L.pick("Optional · must support images", "选填，需支持图片输入"),
                onChange: debouncedSave
            )
            .disabled(overrides.locks(\.screenshotModel))
            HStack(spacing: 10) {
                Text(L.pick("Response timeout", "等待响应"))
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                TextField("10", value: $draft.timeoutSeconds.saving(debouncedSave), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                Text(L.pick("s", "秒"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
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
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(draft.sampleText)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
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
            }
            Text(canTry
                ? L.pick("Sends this sample to \(host ?? "")", "示例将发给 \(host ?? "")")
                : L.pick("Enter an address and a text model first.", "请先填写服务地址和翻译模型"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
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
