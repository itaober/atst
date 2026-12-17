import AppKit
import SwiftUI

/// Numbered steps under the System Settings window, for a list that doesn't
/// take a dragged app. It shows only while System Settings is in front.
@MainActor
final class PermissionStepsPanel {
    private static let gap: CGFloat = 10
    private let panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }()

    func show(title: String, steps: [String]) {
        let host = NSHostingView(rootView: PermissionStepsView(title: title, steps: steps))
        host.frame.size = host.fittingSize
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
    }

    /// Sits under the window, else beside it, so it never covers the list's
    /// buttons; over the window's bottom edge only when nothing else fits.
    func follow(_ settings: NSRect?) {
        guard let settings,
              let screen = NSScreen.screens.max(by: { Self.overlap($0.frame, settings) < Self.overlap($1.frame, settings) }),
              Self.overlap(screen.frame, settings) > 0
        else { return panel.orderOut(nil) }
        let size = panel.frame.size
        let visible = screen.visibleFrame
        let gap = Self.gap
        let candidates = [
            NSPoint(x: settings.midX - size.width / 2, y: settings.minY - gap - size.height),
            NSPoint(x: settings.maxX + gap, y: settings.minY),
            NSPoint(x: settings.minX - gap - size.width, y: settings.minY),
        ]
        var origin = candidates.first { visible.contains(NSRect(origin: $0, size: size)) }
            ?? NSPoint(x: settings.midX - size.width / 2, y: settings.minY + gap)
        origin.x = min(max(origin.x, visible.minX + gap), visible.maxX - size.width - gap)
        origin.y = min(max(origin.y, visible.minY + gap), visible.maxY - size.height - gap)
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let common = a.intersection(b)
        return common.isNull ? 0 : common.width * common.height
    }

    func close() {
        panel.orderOut(nil)
    }
}

struct PermissionStepsView: View {
    let title: String
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 28, height: 28)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                        Text(step)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(VisualEffectBackground(material: .popover, cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
    }
}
