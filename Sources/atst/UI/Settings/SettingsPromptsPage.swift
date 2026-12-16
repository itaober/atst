import SwiftUI

struct SettingsPromptsPage: View {
    @Binding var draft: AppConfiguration
    @ObservedObject var settingsStore: SettingsStore
    var save: () -> Void
    var debouncedSave: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsAITrial(draft: draft, settingsStore: settingsStore)
                PromptEditor(
                    title: L.pick("Translation", "翻译规则"),
                    subtitle: L.pick(
                        "Set the tone and wording. The app handles output formatting.",
                        "可指定语气和用词。输出格式由应用自动处理。"
                    ),
                    value: $draft.systemPrompt,
                    defaultText: TranslationDefaults.systemPrompt,
                    save: save,
                    debouncedSave: debouncedSave
                )
                PromptEditor(
                    title: L.pick("Smart explanations", "智能注释"),
                    subtitle: L.pick(
                        "Used only when smart explanations are on. Specify when to add examples or definitions.",
                        "开启智能注释后生效。可指定哪些词需要释义或例句。"
                    ),
                    value: $draft.smartExplanationPrompt,
                    defaultText: TranslationDefaults.smartExplanationPrompt,
                    save: save,
                    debouncedSave: debouncedSave
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: 500)
    }
}

private struct PromptEditor: View {
    let title: String
    let subtitle: String
    @Binding var value: String
    let defaultText: String
    var save: () -> Void
    var debouncedSave: () -> Void
    @State private var editingEmpty = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(L.pick("Reset this rule", "重置此项")) {
                    editingEmpty = false
                    value = ""
                    save()
                }
                .controlSize(.mini)
                .buttonStyle(.borderless)
                .disabled(value.isEmpty && !editingEmpty)
            }
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: Binding(
                get: { value.isEmpty && !editingEmpty ? defaultText : value },
                set: { text in
                    editingEmpty = text.isEmpty
                    value = text == defaultText ? "" : text
                    debouncedSave()
                }
            ))
            .focused($focused)
            .onChange(of: focused) { if !focused { editingEmpty = false } }
            .accessibilityLabel(title)
            .font(.system(size: 12))
            .frame(height: 142)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }
}
