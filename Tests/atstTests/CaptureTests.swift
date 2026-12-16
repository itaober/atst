import AppKit
import Carbon
import XCTest
@testable import atst

final class CaptureTests: XCTestCase {
    @MainActor
    func testCopyRestoresAllTypesAndItems() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setData(Data([1, 2]), forType: .png)
        let richText = Data(#"{\rtf1\ansi Before}"#.utf8)
        first.setData(richText, forType: .rtf)
        first.setString("Before", forType: .string)
        let second = NSPasteboardItem()
        second.setString("file:///example", forType: .fileURL)
        XCTAssertTrue(board.writeObjects([first, second]))

        let text = try await SelectedTextProvider().copySelection(on: board, isCurrent: { true }) {
            board.clearContents()
            return board.setString(" Sample\n", forType: .string)
        }

        XCTAssertEqual(text, "Sample")
        let items = try XCTUnwrap(board.pasteboardItems)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first?.data(forType: .png), Data([1, 2]))
        XCTAssertEqual(items.first?.data(forType: .rtf), richText)
        XCTAssertEqual(items.first?.string(forType: .string), "Before")
        XCTAssertEqual(items.last?.string(forType: .fileURL), "file:///example")
    }

    @MainActor
    func testTimeoutLeavesImageUntouched() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setData(Data([1, 2]), forType: .png)
        let changes = board.changeCount
        let text = try await SelectedTextProvider().copySelection(on: board, isCurrent: { true }) { true }
        XCTAssertNil(text)
        XCTAssertEqual(board.changeCount, changes)
        XCTAssertEqual(board.data(forType: .png), Data([1, 2]))
    }

    @MainActor
    func testDoNotCopyOverPrivateContentOrReadPrivateResult() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let marker = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        board.setData(Data(), forType: marker)
        let changes = board.changeCount
        let provider = SelectedTextProvider()
        let text = try await provider.copySelection(on: board, isCurrent: { true }) {
            XCTFail("Unexpected copy")
            return false
        }
        XCTAssertNil(text)
        XCTAssertEqual(board.changeCount, changes)
        board.clearContents()
        let result = try await provider.copySelection(on: board, isCurrent: { true }) {
            board.clearContents()
            board.setData(Data(), forType: marker)
            return board.setString("Private", forType: .string)
        }
        XCTAssertNil(result)
    }

    @MainActor
    func testInterruptionAndNewerCopyWin() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let provider = SelectedTextProvider()
        for interrupted in [true, false] {
            var isCurrent = true
            let result = try await provider.copySelection(on: board, isCurrent: { isCurrent }) {
                if !interrupted {
                    board.clearContents()
                    board.setString("Selection", forType: .string)
                }
                isCurrent = !interrupted
                board.clearContents()
                return board.setString("Newer", forType: .string)
            }
            XCTAssertNil(result)
            XCTAssertEqual(board.string(forType: .string), "Newer")
        }
    }

    @MainActor
    func testCancelledCopyRestoresBeforeNextRequest() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Before", forType: .string)
        let provider = SelectedTextProvider()
        let posted = expectation(description: "First copy posted")
        let first = Task {
            try await provider.copySelection(on: board, isCurrent: { true }) {
                board.clearContents()
                posted.fulfill()
                return board.setString("First", forType: .string)
            }
        }
        await fulfillment(of: [posted], timeout: 1)
        first.cancel()
        let second = try await provider.copySelection(on: board, isCurrent: { true }) {
            XCTAssertEqual(board.string(forType: .string), "Before")
            board.clearContents()
            return board.setString("Second", forType: .string)
        }
        do {
            _ = try await first.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(second, "Second")
        XCTAssertEqual(board.string(forType: .string), "Before")
    }

    @MainActor
    func testTemporaryImageIsPrivateAndDeletedBeforeUse() async throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        var folder: URL?
        let result = try await ScreenshotProvider.withTemporaryImage { image in
            let directory = image.deletingLastPathComponent()
            folder = directory
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o700)
            try png.write(to: image)
        }
        XCTAssertEqual(result, png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(folder).path))
    }

    @MainActor
    func testFailedOrCancelledScreenshotLeavesNothingBehind() async throws {
        var folders = Set<URL>()
        for cancel in [true, false] {
            do {
                _ = try await ScreenshotProvider.withTemporaryImage { image in
                    folders.insert(image.deletingLastPathComponent())
                    try Data([1, 2]).write(to: image)
                    if cancel { throw CancellationError() }
                }
                XCTFail("Invalid screenshot")
            } catch is CancellationError {
                XCTAssertTrue(cancel)
            } catch AppError.screenshotFailed {
                XCTAssertFalse(cancel)
            }
        }
        XCTAssertEqual(folders.count, 2)
        for folder in folders { XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path)) }
    }

    @MainActor
    func testShortcutRecorderReceivesBindingsAndEscapeWithoutTriggeringTranslation() async {
        let monitor = GlobalHotKeyMonitor()
        let action = expectation(description: "Translation started once")
        action.assertForOverFulfill = true
        let key = UInt32(kVK_ANSI_D)
        let option = UInt32(optionKey)
        monitor.update(bindings: [.init(keyCode: key, modifiers: option, action: { action.fulfill() })])
        monitor.onEscape = { true }
        monitor.isRecordingShortcut = { true }
        XCTAssertFalse(monitor.handleKeyDown(keyCode: key, modifiers: option, isRepeat: false))
        XCTAssertFalse(monitor.handleKeyDown(keyCode: UInt32(kVK_Escape), modifiers: 0, isRepeat: false))
        monitor.isRecordingShortcut = { false }
        XCTAssertTrue(monitor.handleKeyDown(keyCode: UInt32(kVK_Escape), modifiers: 0, isRepeat: false))
        XCTAssertTrue(monitor.handleKeyDown(keyCode: key, modifiers: option, isRepeat: true))
        XCTAssertTrue(monitor.handleKeyDown(keyCode: key, modifiers: option, isRepeat: false))
        await fulfillment(of: [action], timeout: 1)
    }

    private func line(_ text: String, y: CGFloat, width: CGFloat = 0.6) -> VisionOCRService.Line {
        .init(text: text, box: CGRect(x: 0.1, y: y, width: width, height: 0.08))
    }

    func testSingleCharacterIsReadableButPunctuationIsNot() {
        for text in ["行", "A", "2", "あ"] {
            XCTAssertTrue(VisionOCRService.assemble([line(text, y: 0.5)]).hasText)
        }
        XCTAssertFalse(VisionOCRService.assemble([line("…?!", y: 0.5)]).hasText)
        XCTAssertFalse(VisionOCRService.assemble([]).hasText)
    }

    func testMenuLabelsStaySeparateAndParagraphsCanRecoverOriginalLines() {
        let menu = VisionOCRService.assemble([line("Paste", y: 0.6), line("剪切", y: 0.8), line("Copy", y: 0.7)])
        XCTAssertEqual(menu.text, "剪切\nCopy\nPaste")
        XCTAssertEqual(menu.lines, menu.text)
        let card = VisionOCRService.assemble([
            line("结果", y: 0.8), line("Google", y: 0.7, width: 0.15), line("这里是比较长的一段中文译文", y: 0.6)
        ])
        XCTAssertEqual(card.text, "结果\nGoogle\n这里是比较长的一段中文译文")
        let paragraph = VisionOCRService.assemble([
            line("The first line ends with a", y: 0.8), line("soft wrap.", y: 0.7), line("Next paragraph", y: 0.2)
        ])
        XCTAssertEqual(paragraph.text, "The first line ends with a soft wrap.\n\nNext paragraph")
        XCTAssertEqual(paragraph.lines, "The first line ends with a\nsoft wrap.\nNext paragraph")
    }
}
