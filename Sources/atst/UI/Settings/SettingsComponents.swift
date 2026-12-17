import SwiftUI

/// Reusable rounded-card container used by every section on the settings
/// page. Centralises the background fill / border / spacing so individual
/// sections only deal with their own row content.
struct SettingsSection<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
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

extension VerticalAlignment {
    private enum SettingsTitle: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    /// Controls beside a `SettingsLabel` line up with its title, as in System
    /// Settings, however far the subtitle wraps.
    static let settingsTitle = VerticalAlignment(SettingsTitle.self)
}

struct SettingsLabel: View {
    let title: String
    var subtitle: String? = nil
    var needsAttention = false

    private static let subtitleSize: CGFloat = 10
    private static let subtitleCapHeight = NSFont.systemFont(ofSize: subtitleSize).capHeight

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .alignmentGuide(.settingsTitle) { $0[VerticalAlignment.center] }
            if let subtitle {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if needsAttention {
                        Circle()
                            .fill(.orange)
                            .frame(width: 6, height: 6)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + Self.subtitleCapHeight / 2 }
                            .accessibilityHidden(true)
                    }
                    Text(subtitle)
                        .font(.system(size: Self.subtitleSize))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// The one layout every settings row goes through, so labels share a left edge
/// and controls share a right edge whatever the control is.
struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    var needsAttention = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .settingsTitle, spacing: 10) {
            SettingsLabel(title: title, subtitle: subtitle, needsAttention: needsAttention)
            Spacer(minLength: 4)
            control()
        }
        .settingsRowInsets()
    }
}

extension View {
    func settingsRowInsets() -> some View {
        frame(minHeight: 28)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
    }
}

struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    var onChange: () -> Void = {}

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: $isOn.saving(onChange))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }
}

/// Pop-up menu in the borderless style System Settings uses.
struct SettingsMenuRow<Value: Hashable, Options: View>: View {
    let title: String
    var subtitle: String? = nil
    @Binding var selection: Value
    @ViewBuilder var options: () -> Options

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            Picker(title, selection: $selection, content: options)
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                // The control keeps empty space after its arrows.
                .padding(.trailing, -4.5)
        }
    }
}

struct SettingsNumberRow<Format: ParseableFormatStyle>: View where Format.FormatOutput == String {
    let title: String
    let subtitle: String
    @Binding var value: Format.FormatInput
    let format: Format
    var onChange: () -> Void = {}

    var body: some View {
        SettingsRow(title: title, subtitle: subtitle) {
            TextField(title, value: $value.saving(onChange), format: format)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
        }
    }
}

struct SettingsNavRow: View {
    let title: String
    let subtitle: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRow(title: title, subtitle: subtitle) { SettingsChevron() }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
    }
}

/// Shortcut plus the permission it depends on. Status is polled by the page,
/// so there's no manual refresh.
struct SettingsPermissionRow: View {
    let title: String
    let usage: String
    let permission: String
    let granted: Bool
    let shortcut: String
    let isRecording: Bool
    var record: () -> Void
    var openSettings: () -> Void

    var body: some View {
        SettingsRow(
            title: title,
            subtitle: granted ? usage : L.pick(
                "Needs \(permission). Click the gear to allow it", "需要「\(permission)」权限，点齿轮去开启"
            ),
            needsAttention: !granted
        ) {
            HStack(spacing: 4) {
                Button(action: record) {
                    Text(isRecording ? L.pick("Press keys…", "按下组合键…") : shortcut)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 40, minHeight: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(isRecording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.07))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L.pick("Change shortcut", "修改快捷键"))
                .accessibilityLabel(L.pick("Shortcut for \(title)", "\(title)快捷键"))
                .accessibilityValue(shortcut)
                Button(action: openSettings) {
                    Image(systemName: "gear")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 20, height: 20, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(granted
                      ? L.pick("\(permission) is allowed. Manage in System Settings", "「\(permission)」权限已开启，点击到系统设置管理")
                      : L.pick("Allow \(permission) in System Settings", "到系统设置开启「\(permission)」权限"))
                .accessibilityLabel(L.pick("Manage \(permission) permission", "管理\(permission)权限"))
            }
        }
    }
}

struct SettingsTextRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var text: String
    let placeholder: String
    var isSecure = false
    var onChange: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            SettingsLabel(title: title, subtitle: subtitle)
            Group {
                if isSecure {
                    SecureField(placeholder, text: $text.saving(onChange))
                        .privacySensitive()
                } else {
                    TextField(placeholder, text: $text.saving(onChange))
                }
            }
            .accessibilityLabel(title)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
        }
        .settingsRowInsets()
    }
}

struct SettingsNotice: View {
    let text: String
    var isWarning = false

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(isWarning ? Color.orange : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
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
