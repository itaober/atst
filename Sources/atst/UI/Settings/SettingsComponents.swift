import SwiftUI

/// Reusable rounded-card container used by every section on the settings
/// page. Centralises the background fill / border / spacing so individual
/// sections only deal with their own row content.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
    }
}

/// Two-line toggle row used for feature switches (audio playback, smart
/// explanation, etc).
struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    var onChange: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle(title, isOn: $isOn.saving(onChange))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

/// Tappable row that drills into a sub-page (e.g. the prompts editor).
struct SettingsNavRow: View {
    let title: String
    let subtitle: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Permission status row (Accessibility / Screen Recording). Shows a
/// coloured dot + free-form requirement label and an open-system-settings
/// button. Status is polled by the page, so there's no manual refresh.
struct SettingsPermissionRow: View {
    let title: String
    let requirement: String
    let granted: Bool
    let shortcut: String
    let isRecording: Bool
    var record: () -> Void
    var openSettings: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    Circle()
                        .fill(granted ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(L.pick(
                        "\(requirement) · \(granted ? "Granted" : "Not granted")",
                        "\(requirement) · \(granted ? "已授权" : "未授权")"
                    ))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Button(action: record) {
                HStack(spacing: 4) {
                    Text(isRecording ? L.pick("Press keys…", "按下组合键…") : shortcut)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Image(systemName: isRecording ? "record.circle" : "pencil")
                        .font(.system(size: 10))
                }
                .foregroundStyle(isRecording ? Color.accentColor : Color.secondary)
                .padding(.vertical, 4)
                .padding(.horizontal, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L.pick("Change shortcut", "修改快捷键"))
            .accessibilityLabel(L.pick("Shortcut for \(title)", "\(title)快捷键"))
            .accessibilityValue(shortcut)
            Button(action: openSettings) {
                Image(systemName: "gear")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(L.pick("Open System Settings", "打开系统设置"))
            .accessibilityLabel(L.pick("Manage \(title) permissions", "管理\(title)权限"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}

/// Labelled text field with the secondary-coloured caption layout used
/// throughout the settings panel.
struct SettingsTextRow: View {
    let title: String
    @Binding var text: String
    let placeholder: String
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text.saving(onChange))
                .accessibilityLabel(title)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

/// SecureField variant of `SettingsTextRow`.
struct SettingsSecureRow: View {
    let title: String
    @Binding var text: String
    let placeholder: String
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            SecureField(placeholder, text: $text.saving(onChange))
                .accessibilityLabel(title)
                .privacySensitive()
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
}

extension Binding {
    func saving(_ save: @escaping () -> Void) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { value in
                wrappedValue = value
                save()
            }
        )
    }
}
