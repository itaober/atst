import SwiftUI

extension APIProviderEntry {
    var settingsName: String {
        switch kind {
        case .google: return "Google"
        case .microsoft: return "Microsoft"
        case .azure: return "Azure Translator"
        case .googleCloud: return "Google Cloud"
        case .deepL: return "DeepL"
        case .ai, .glossary, .none: return id
        }
    }
}

struct SettingsAPIPage: View {
    @Binding var draft: AppConfiguration
    var save: () -> Void
    var debouncedSave: () -> Void
    @State private var expanded: TranslationProviderID?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsSection {
                    SettingsToggleRow(
                        title: L.pick("Enable online translation", "启用在线翻译"),
                        subtitle: L.pick("Text goes to the services turned on below", "文字会发给下面开启的服务"),
                        isOn: $draft.apiEnabled,
                        onChange: save
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Compare translations", "同时显示多个译文"),
                        subtitle: L.pick("Turn off to keep only the first service that is on", "关闭后，只保留第一个已开启的服务"),
                        isOn: Binding(get: { draft.compareProviders }, set: { draft.setComparison($0) }),
                        onChange: save
                    )
                }
                SettingsSection(title: draft.compareProviders
                    ? L.pick("Services · choose one or more", "翻译服务 · 可多选，按顺序显示")
                    : L.pick("Services · choose one", "翻译服务 · 单选")) {
                    ForEach(Array(draft.apiProviders.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().padding(.horizontal, 10) }
                        providerRow(index, entry)
                    }
                }
                if draft.apiEnabled && draft.enabledAPIProviderKinds.isEmpty {
                    SettingsNotice(text: L.pick("Turn on at least one service.", "请至少开启一个翻译服务"), isWarning: true)
                        .padding(.horizontal, 4)
                }
                SettingsNotice(text: L.pick(
                    "Google and Microsoft use unofficial services that may stop working. Other services use your own account and may incur charges.",
                    "Google 和 Microsoft 使用非官方接口，可能暂时不可用。其他服务需要自备账号，可能收费。"
                ))
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: 500)
    }

    @ViewBuilder
    private func providerRow(_ index: Int, _ entry: APIProviderEntry) -> some View {
        let key = keyBinding(for: entry.kind)
        let needsSetup = key?.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
        let isExpanded = expanded == entry.kind && key != nil
        let configure = L.pick("Set up \(entry.settingsName)", "设置 \(entry.settingsName)")
        let toggleDetails = { expanded = isExpanded ? nil : entry.kind }
        HStack(alignment: .settingsTitle, spacing: 8) {
            if key != nil {
                Button(action: toggleDetails) {
                    providerLabel(entry, subtitle: needsSetup
                        ? L.pick("Needs your API key", "需填写你的 API 密钥")
                        : L.pick("API key saved", "已填写 API 密钥"))
                }
                .buttonStyle(.plain)
                .accessibilityHint(configure)
                Button(action: toggleDetails) {
                    Image(systemName: "gear")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 18, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
                .help(configure)
                .accessibilityLabel(configure)
            } else {
                providerLabel(entry, subtitle: L.pick("Free, no account needed", "免费，无需账号"))
            }
            reorderButton(index, offset: -1)
            reorderButton(index, offset: 1)
            Toggle(entry.settingsName, isOn: Binding(
                get: { entry.enabled },
                set: { enabled in
                    if enabled && needsSetup {
                        expanded = entry.kind
                        return
                    }
                    guard let kind = entry.kind else { return }
                    draft.setProvider(kind, enabled: enabled)
                    save()
                }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(!draft.apiEnabled)
        }
        .settingsRowInsets()
        if let key, isExpanded {
            DetailsFields(kind: entry.kind, key: key, draft: $draft, save: save, debouncedSave: debouncedSave)
        }
    }

    private func keyBinding(for kind: TranslationProviderID?) -> Binding<String>? {
        switch kind {
        case .azure: return $draft.azureKey
        case .googleCloud: return $draft.googleCloudKey
        case .deepL: return $draft.deepLKey
        case .google, .microsoft, .ai, .glossary, .none: return nil
        }
    }

    private func providerLabel(_ entry: APIProviderEntry, subtitle: String) -> some View {
        SettingsLabel(title: entry.settingsName, subtitle: subtitle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func reorderButton(_ index: Int, offset: Int) -> some View {
        let destination = index + offset
        let label = offset < 0 ? L.pick("Move up", "上移") : L.pick("Move down", "下移")
        return Button {
            guard draft.apiProviders.indices.contains(index), draft.apiProviders.indices.contains(destination) else { return }
            draft.apiProviders.swapAt(index, destination)
            save()
        } label: {
            Image(systemName: offset < 0 ? "chevron.up" : "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(!draft.apiProviders.indices.contains(destination))
        .help(label)
        .accessibilityLabel(label)
    }

    private struct DetailsFields: View {
        let kind: TranslationProviderID?
        @Binding var key: String
        @Binding var draft: AppConfiguration
        let save: () -> Void
        let debouncedSave: () -> Void

        var body: some View {
            VStack(spacing: 0) {
                if kind == .azure {
                    SettingsTextRow(
                        title: L.pick("Azure resource region", "Azure 资源区域"),
                        text: $draft.azureRegion,
                        placeholder: L.pick("Leave blank for global", "全球资源可留空"),
                        onChange: debouncedSave
                    )
                }
                if kind == .deepL {
                    SettingsToggleRow(
                        title: L.pick("DeepL API Pro plan", "DeepL API Pro 付费版"),
                        subtitle: draft.deepLPro ? "api.deepl.com" : "api-free.deepl.com",
                        isOn: $draft.deepLPro,
                        onChange: save
                    )
                }
                SettingsTextRow(
                    title: L.pick("API key", "API 密钥"),
                    subtitle: L.pick("Kept in your Mac's Keychain", "保存在系统钥匙串"),
                    text: $key,
                    placeholder: L.pick("Required to turn on this service", "填好后可开启此服务"),
                    isSecure: true,
                    onChange: {
                        if let kind, key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            draft.setProvider(kind, enabled: false)
                        }
                        debouncedSave()
                    }
                )
            }
            .padding(.bottom, 6)
        }
    }
}
