import AppKit
import SwiftUI

struct CopyButton: View {
    let text: String
    var tooltip: String = L.pick("Copy this", "复制这一条")

    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
            guard !text.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            resetTask?.cancel()
            copied = true
            resetTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                if !Task.isCancelled { copied = false }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11))
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(copied ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tertiary))
        .accessibilityLabel(tooltip)
        .panelHelp(copied ? L.pick("Copied", "已复制") : tooltip)
        .onChange(of: text) { _, _ in
            resetTask?.cancel()
            copied = false
        }
    }
}

struct SegmentFailureRow: View {
    let error: DisplayError
    var onRetry: (() -> Void)? = nil
    var onSettings: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(error.title)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panelHelp(error.message ?? error.title)
            if error.isFixedInSettings, let onSettings {
                Button(L.pick("Open settings", "去设置"), action: onSettings)
                    .buttonStyle(.link)
            } else if let onRetry {
                Button(L.pick("Retry", "重试"), action: onRetry)
                    .buttonStyle(.link)
                    .panelHelp(L.pick("Retry only this service", "仅重试这一项"))
            }
        }
        .font(.system(size: 13))
    }
}

struct APISegmentsBlock: View {
    let segments: [ProviderSegment]
    var onRetry: ((TranslationProviderID) -> Void)? = nil
    var onDisable: ((TranslationProviderID) -> Void)? = nil
    var onSettings: (() -> Void)? = nil


    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(mergedRows, id: \.id) { row in
                APISegmentRow(
                    title: row.title,
                    segment: row.segment,
                    onRetry: onRetry,
                    onDisable: onDisable,
                    onSettings: onSettings
                )
            }
        }
    }

    private struct Row {
        var id: String
        var title: String
        var segment: ProviderSegment
    }

    private var mergedRows: [Row] {
        var rows: [Row] = []
        var rowIndexByResult: [String: Int] = [:]
        for segment in segments {
            if case .success(let output, _, _, _) = segment.state {
                let key = output.result.trimmingCharacters(in: .whitespacesAndNewlines)
                if let index = rowIndexByResult[key] {
                    rows[index].title += " · " + segment.displayName
                    rows[index].id += "+" + segment.id.rawValue
                    continue
                }
                rowIndexByResult[key] = rows.count
            }
            rows.append(Row(id: segment.id.rawValue, title: segment.displayName, segment: segment))
        }
        return rows
    }
}

private struct APISegmentRow: View {
    let title: String
    let segment: ProviderSegment
    let onRetry: ((TranslationProviderID) -> Void)?
    let onDisable: ((TranslationProviderID) -> Void)?
    let onSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if !failureNamesService {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            content
        }
    }

    /// Most service errors already start with the service's name.
    private var failureNamesService: Bool {
        guard case .failure(let error) = segment.state, segment.consecutiveFailures < ProviderFailures.limit else { return false }
        return error.title.contains(segment.displayName)
    }

    @ViewBuilder
    private var content: some View {
        switch segment.state {
        case .loading:
            pendingRow
        case .streaming(_, let output):
            if output.result.isEmpty {
                pendingRow
            } else {
                successRows(output)
            }
        case .success(let output, _, _, _):
            successRows(output)
        case .failure(let error):
            if segment.consecutiveFailures >= ProviderFailures.limit {
                collapsedFailureRow(error)
            } else {
                SegmentFailureRow(error: error, onRetry: onRetry.map { retry in { retry(segment.id) } }, onSettings: onSettings)
            }
        }
    }

    private func collapsedFailureRow(_ error: DisplayError) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(L.pick(
                "Paused after \(segment.consecutiveFailures) failures",
                "连续失败 \(segment.consecutiveFailures) 次，已暂停"
            ))
            .foregroundStyle(.secondary)
            .panelHelp(error.message ?? error.title)
            Spacer(minLength: 4)
            if let onRetry {
                Button(L.pick("Retry", "重试")) { onRetry(segment.id) }
                    .panelHelp(L.pick("Retry only this service", "仅重试这一项"))
            }
            if let onDisable {
                Button(L.pick("Disable", "停用")) { onDisable(segment.id) }
                    .panelHelp(L.pick("Stop using this service. Turn it back on in settings", "不再使用这个翻译服务，可在设置里重新开启"))
            }
        }
        .buttonStyle(.link)
        .font(.system(size: 13))
    }

    private var pendingRow: some View {
        HStack {
            ProgressView().controlSize(.small).scaleEffect(0.7).frame(height: 14)
            Spacer()
        }
    }

    private func successRows(_ output: TranslationOutput) -> some View {
        TranslationItems(output: output)
    }
}

struct TranslationItems: View {
    let output: TranslationOutput
    private let fontSize: CGFloat = 14

    @ViewBuilder
    var body: some View {
        if output.items.isEmpty {
            ProgressView().controlSize(.small)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(output.items.enumerated()), id: \.offset) { _, item in
                    translationRow(text: item, showBullet: output.items.count > 1)
                }
            }
        }
    }

    private func translationRow(text: String, showBullet: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if showBullet {
                Text("•")
                    .font(.system(size: fontSize, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .font(.system(size: fontSize, weight: .regular))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(text: text)
        }
    }
}
