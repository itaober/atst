import SwiftUI

struct GlossaryPage: View {
    @Binding var draft: AppConfiguration
    var save: () -> Void

    @State private var source = ""
    @State private var translation = ""
    @State private var target = ""
    @State private var editing: GlossaryEntry.ID?
    @State private var undo: [GlossaryEntry]?
    @State private var status = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsNotice(text: L.pick(
                    "Decide how a word is translated, for example “PR” as “pull request”. Translating just that word shows your version at once. In a sentence, AI translation follows it. Online translation does not.",
                    "给词语定好译法，比如「PR」固定译成「合并请求」。单独翻译这个词时，直接显示你的译法；出现在句子里时，AI 翻译会照用，在线翻译不会。"
                ))
                .padding(.horizontal, 4)
                SettingsSection(title: editing == nil ? L.pick("Add a term", "添加词语") : L.pick("Edit term", "修改词语")) {
                    GlossaryTermEditor(
                        source: $source, translation: $translation, target: $target,
                        saved: draft.glossary, editing: editing,
                        onCancel: editing == nil ? nil : reset
                    ) { term, isUpdate in
                        undo = draft.glossary
                        status = isUpdate ? L.pick("Updated", "已更新") : L.pick("Added", "已添加")
                        draft.saveTerm(term, replacing: editing)
                        reset()
                        save()
                    }
                    .padding(10)
                }
                if let undo {
                    HStack {
                        Text(status).lineLimit(1)
                        Spacer()
                        Button(L.pick("Undo", "撤销")) {
                            draft.glossary = undo
                            self.undo = nil
                            reset()
                            save()
                        }.controlSize(.small)
                    }
                }
                if !draft.glossary.isEmpty {
                    SettingsSection(title: L.pick("Saved terms", "已保存的词语") + " · \(draft.glossary.count)") {
                        LazyVStack(spacing: 0) {
                            ForEach(draft.glossary) { entry in
                                HStack(spacing: 8) {
                                    Button { edit(entry) } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entry.source).font(.system(size: 12, weight: .medium))
                                            Text(TargetLanguagePreset.displayName(entry.targetLanguage) + " · " + entry.translation)
                                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                        }
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain).help(L.pick("Edit", "编辑"))
                                    Button {
                                        undo = draft.glossary
                                        status = L.pick("Removed", "已移除")
                                        if editing == entry.id { reset() }
                                        draft.glossary.removeAll { $0.id == entry.id }
                                        save()
                                    } label: {
                                        Image(systemName: "trash")
                                    }.buttonStyle(.borderless).help(L.pick("Remove", "移除")).accessibilityLabel(L.pick("Remove", "移除"))
                                }.padding(10)
                                if entry.id != draft.glossary.last?.id { Divider() }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .frame(maxHeight: 500)
        .onAppear { if target.isEmpty { target = draft.targetLanguage } }
    }

    private func reset() {
        source = ""
        translation = ""
        editing = nil
    }

    private func edit(_ entry: GlossaryEntry) {
        editing = draft.glossary.first(where: { $0.id == entry.id })?.id
        source = entry.source
        target = entry.targetLanguage
        translation = entry.translation
    }
}
