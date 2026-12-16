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
                SettingsSection(title: L.pick("Online translation", "在线翻译")) {
                    SettingsToggleRow(
                        title: L.pick("Enable online translation", "启用在线翻译"),
                        subtitle: L.pick("Selected services receive the same text.", "文字会发给所有勾选的服务"),
                        isOn: $draft.apiEnabled,
                        onChange: save
                    )
                    Divider().padding(.horizontal, 10)
                    SettingsToggleRow(
                        title: L.pick("Compare translations", "多源对照"),
                        subtitle: L.pick("Turn off to keep only the first selected service.", "关闭后只保留勾选的第一个服务"),
                        isOn: Binding(get: { draft.compareProviders }, set: { draft.setComparison($0) }),
                        onChange: save
                    )
                }
                SettingsSection(title: draft.compareProviders
                    ? L.pick("Choose one or more services", "选择翻译源，可多选")
                    : L.pick("Choose one service", "选择翻译源，单选")) {
                    ForEach(Array(draft.apiProviders.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().padding(.horizontal, 10) }
                        providerRow(index, entry)
                    }
                }
                if draft.apiEnabled && draft.enabledAPIProviderKinds.isEmpty {
                    Text(L.pick("Choose at least one service to translate online.", "请至少选择一个在线服务"))
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
                Text(L.pick(
                    "Google and Microsoft use unofficial services that may stop working. Other services use your own account and may incur charges.",
                    "Google 和 Microsoft 使用非官方接口，可能暂时不可用。其他服务需要自备账号，可能收费。"
                ))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
        HStack(spacing: 8) {
            if key != nil {
                Button {
                    expanded = isExpanded ? nil : entry.kind
                } label: {
                    providerLabel(entry, needsSetup: needsSetup, expanded: isExpanded)
                }
                .buttonStyle(.plain)
                .accessibilityHint(L.pick("Configure", "配置"))
            } else {
                providerLabel(entry)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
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

    private func providerLabel(_ entry: APIProviderEntry, needsSetup: Bool = false, expanded: Bool? = nil) -> some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.settingsName)
                    .font(.system(size: 12, weight: .medium))
                Group {
                    if expanded == nil {
                        Text(L.pick("Experimental · no account needed", "实验性 · 无需注册"))
                    } else {
                        Text(needsSetup ? L.pick("Set up before enabling", "先配置，再启用") : L.pick("Configured · edit", "已配置 · 可修改"))
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
            if let expanded {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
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
                        title: L.pick("Resource region", "资源区域"),
                        text: $draft.azureRegion,
                        placeholder: L.pick("Leave blank for global", "全球资源可留空"),
                        onChange: debouncedSave
                    )
                }
                if kind == .deepL {
                    SettingsToggleRow(
                        title: L.pick("Use Pro endpoint", "使用 Pro 地址"),
                        subtitle: draft.deepLPro ? "api.deepl.com" : "api-free.deepl.com",
                        isOn: $draft.deepLPro,
                        onChange: save
                    )
                }
                SettingsSecureRow(
                    title: L.pick("API key · saved in Keychain", "访问密钥 · 保存到钥匙串"),
                    text: $key,
                    placeholder: L.pick("Required to enable this service", "填好后可开启此服务"),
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
