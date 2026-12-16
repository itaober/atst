import SwiftUI

struct GlossaryPage: View {
    @Binding var draft: AppConfiguration
    var save: () -> Void
    @Binding var initialEntry: GlossaryEntry?

    @State private var source = ""
    @State private var translation = ""
    @State private var target = ""
    @State private var editing: GlossaryEntry.ID?
    @State private var undo: [GlossaryEntry]?
    @State private var status = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsSection(title: L.pick("Preferred translation", "首选译法")) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField(L.pick("Term · case-sensitive", "原文 · 区分大小写"), text: $source)
                        TextField(L.pick("Translation", "译文"), text: $translation)
                        HStack {
                            Picker(L.pick("Translate to", "译成"), selection: $target) {
                                ForEach(targets, id: \.self) { Text($0).tag($0) }
                            }
                            .fixedSize()
                            Spacer()
                            if editing != nil {
                                Button(L.pick("Cancel", "取消")) { reset() }
                            }
                            Button(isUpdate ? L.pick("Update", "更新译法") : L.pick("Add", "添加")) {
                                guard let term else { return }
                                undo = draft.glossary
                                status = isUpdate ? L.pick("Updated", "已更新") : L.pick("Added", "已添加")
                                draft.glossary.removeAll { $0.id == term.id || $0.id == editing }
                                draft.glossary.insert(term, at: 0)
                                reset()
                                save()
                            }
                            .disabled(term == nil || isFull || conflicts)
                        }
                        if conflicts {
                            Text(L.pick("This term already exists for the selected language.", "所选语言下已存在同名术语。"))
                        } else if isFull {
                            Text(L.pick("Glossary full. Remove an entry first.", "术语表已满，请先移除一条。"))
                        } else if !source.isEmpty && !translation.isEmpty && term == nil {
                            Text(L.pick("Use one line, up to 80 and 240 characters.", "请用单行，原文最多 80 字，译文 240 字。"))
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .padding(10)
                }
                Text(L.pick(
                    "Exact matches stay on this Mac. Sentences go to your selected services. AI also gets matching terms and their translations.",
                    "完全匹配时只查本机。句子会发给已选服务，启用 AI 时还会附上命中的术语和译法。"
                )).font(.caption).foregroundStyle(.secondary)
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
                    SettingsSection(title: L.pick("Saved", "已保存") + " · \(draft.glossary.count)") {
                        LazyVStack(spacing: 0) {
                            ForEach(draft.glossary) { entry in
                                HStack(spacing: 8) {
                                    Button { edit(entry) } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entry.source).font(.system(size: 12, weight: .medium))
                                            Text(entry.targetLanguage + " · " + entry.translation)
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
                                    }.buttonStyle(.borderless).accessibilityLabel(L.pick("Remove", "移除"))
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
        .onChange(of: initialEntry, initial: true) { _, entry in
            if target.isEmpty { target = draft.targetLanguage }
            if let entry {
                edit(entry)
                initialEntry = nil
            }
        }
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
        return draft.glossary.contains { $0.id == term.id }
    }

    private var isUpdate: Bool { editing != nil || alreadySaved }
    private var conflicts: Bool { editing != nil && editing != term?.id && alreadySaved }

    private var isFull: Bool { !isUpdate && draft.glossary.count >= GlossaryEntry.capacity }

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
