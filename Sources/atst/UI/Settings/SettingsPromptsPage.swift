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
                    title: L.pick("Translation rules", "翻译规则"),
                    subtitle: L.pick(
                        "Tell the AI what tone and wording to use. atst takes care of the output format.",
                        "告诉 AI 用什么语气和用词。输出格式由 atst 处理，不用写。"
                    ),
                    value: $draft.systemPrompt,
                    defaultText: TranslationDefaults.systemPrompt,
                    save: save,
                    debouncedSave: debouncedSave
                )
                PromptEditor(
                    title: L.pick("Explanation rules", "注释规则"),
                    subtitle: L.pick(
                        "Tell the AI what to explain and when to add examples. Used only when smart explanations are on.",
                        "告诉 AI 哪些词要解释、要不要例句。开启「智能注释」后生效。"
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
                Button(L.pick("Restore default", "恢复默认")) {
                    editingEmpty = false
                    value = ""
                    save()
                }
                .controlSize(.mini)
                .buttonStyle(.borderless)
                .disabled(value.isEmpty && !editingEmpty)
            }
            .padding(.horizontal, 4)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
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
