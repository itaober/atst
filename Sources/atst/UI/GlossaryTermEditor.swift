import SwiftUI

struct GlossaryTermEditor: View {
    /// Settings keeps the actions beside the language menu. The popover lines
    /// labels up with its left edge and ends on a row of actions, like its editor.
    enum Style { case settings, popover }

    @Binding var source: String
    @Binding var translation: String
    @Binding var target: String
    let saved: [GlossaryEntry]
    var editing: GlossaryEntry.ID? = nil
    var focusesTranslation = false
    var style: Style = .settings
    var onCancel: (() -> Void)? = nil
    let onSave: (_ term: GlossaryEntry, _ isUpdate: Bool) -> Void

    @FocusState private var translationFocused: Bool

    var body: some View {
        switch style {
        case .settings:
            fields
                .controlSize(.small)
                .font(.system(size: 12))
        case .popover:
            VStack(alignment: .leading, spacing: 12) {
                fields
                HStack(spacing: 8) {
                    Spacer()
                    if let onCancel {
                        Button(L.pick("Cancel", "取消"), action: onCancel)
                    }
                    saveButton
                        .buttonStyle(.borderedProminent)
                }
            }
            .font(.system(size: 13))
        }
    }

    private var fields: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                label(L.pick("Term", "原文"))
                TextField(L.pick("Case-sensitive", "区分大小写"), text: $source)
                    .onSubmit(submit)
            }
            GridRow {
                label(L.pick("Translate as", "译成"))
                TextField(L.pick("The translation to always use", "固定使用的译法"), text: $translation)
                    .focused($translationFocused)
                    .onSubmit(submit)
            }
            GridRow {
                label(L.pick("Language", "译文语言"))
                HStack(spacing: 8) {
                    Picker(L.pick("Language", "译文语言"), selection: $target) {
                        ForEach(targets, id: \.self) { Text(TargetLanguagePreset.displayName($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .buttonStyle(.borderless)
                    .labelsHidden()
                    .fixedSize()
                    Spacer(minLength: 0)
                    if style == .settings {
                        if let onCancel {
                            Button(L.pick("Cancel", "取消"), action: onCancel)
                        }
                        saveButton
                    }
                }
            }
            if let problem {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text(problem)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .onAppear {
            guard focusesTranslation else { return }
            DispatchQueue.main.async { translationFocused = true }
        }
    }

    private var saveButton: some View {
        Button(isUpdate ? L.pick("Update", "更新译法") : L.pick("Add", "添加"), action: submit)
            .disabled(!canSave)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .gridColumnAlignment(style == .settings ? .trailing : .leading)
    }

    private var targets: [String] {
        let choices = TargetLanguagePreset.all
        return choices.contains(target) || target.isEmpty ? choices : [target] + choices
    }

    private var term: GlossaryEntry? {
        GlossaryEntry.normalized([.init(source: source, translation: translation, targetLanguage: target)]).first
    }

    private var alreadySaved: Bool {
        guard let term else { return false }
        return saved.contains { $0.id == term.id }
    }

    private var isUpdate: Bool { editing != nil || alreadySaved }
    private var conflicts: Bool { editing != nil && editing != term?.id && alreadySaved }
    private var isFull: Bool { !isUpdate && saved.count >= GlossaryEntry.capacity }
    private var canSave: Bool { term != nil && !isFull && !conflicts }

    private var problem: String? {
        if conflicts { return L.pick("This term is already saved for this language.", "这种语言下已经有这个词语。") }
        if isFull { return L.pick("Glossary full. Remove a term first.", "术语表已满，请先移除一条。") }
        if !source.isEmpty && !translation.isEmpty && term == nil {
            return L.pick("Use one line, up to 80 and 240 characters.", "请用单行，原文最多 80 字，译文 240 字。")
        }
        return nil
    }

    private func submit() {
        guard canSave, let term else { return }
        onSave(term, isUpdate)
    }
}
