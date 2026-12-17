import AppKit
import XCTest
@testable import atst

final class AnchorTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testOneLineSelectionIsFlippedIntoScreenCoordinates() {
        let rect = SelectionAnchor.rect(
            whole: CGRect(x: 100, y: 200, width: 80, height: 18),
            last: CGRect(x: 170, y: 200, width: 10, height: 18),
            mainScreenHeight: 900, screens: [screen]
        )
        XCTAssertEqual(rect, NSRect(x: 100, y: 682, width: 80, height: 18))
    }

    func testSelectionAcrossLinesPointsAtItsEnd() {
        let rect = SelectionAnchor.rect(
            whole: CGRect(x: 40, y: 200, width: 600, height: 54),
            last: CGRect(x: 300, y: 236, width: 9, height: 18),
            mainScreenHeight: 900, screens: [screen]
        )
        XCTAssertEqual(rect, NSRect(x: 300, y: 646, width: 9, height: 18))
    }

    func testMissingOrOffscreenBoundsFallBackToThePointer() {
        XCTAssertNil(SelectionAnchor.rect(whole: .zero, last: nil, mainScreenHeight: 900, screens: [screen]))
        XCTAssertNil(SelectionAnchor.rect(
            whole: CGRect(x: 5000, y: 200, width: 80, height: 18), last: nil, mainScreenHeight: 900, screens: [screen]
        ))
    }

    func testPointAnchorsSpanOneLineAndLargeRegionsUseThePointer() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let mouse = NSPoint(x: 500, y: 400)
        XCTAssertEqual(
            PopoverPlacement.anchorRect(for: .mouse, mouse: mouse, visible: visible),
            NSRect(x: 500, y: 391, width: 1, height: 18)
        )
        XCTAssertEqual(
            PopoverPlacement.anchorRect(for: .rect(NSRect(x: 60, y: 60, width: 1300, height: 700)), mouse: mouse, visible: visible),
            NSRect(x: 500, y: 391, width: 1, height: 18)
        )
        let small = NSRect(x: 200, y: 300, width: 240, height: 120)
        XCTAssertEqual(PopoverPlacement.anchorRect(for: .rect(small), mouse: mouse, visible: visible), small)
    }

    func testSideStaysBelowUnlessItIsCramped() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let roomy = PopoverPlacement.side(anchor: NSRect(x: 100, y: 400, width: 80, height: 18), visible: visible)
        XCTAssertEqual(roomy.edge, .minY)
        XCTAssertEqual(roomy.maxContentHeight, 368)

        let lowButEnough = PopoverPlacement.side(anchor: NSRect(x: 100, y: 380, width: 80, height: 18), visible: visible)
        XCTAssertEqual(lowButEnough.edge, .minY)

        let cramped = PopoverPlacement.side(anchor: NSRect(x: 100, y: 150, width: 80, height: 18), visible: visible)
        XCTAssertEqual(cramped.edge, .maxY)
        XCTAssertEqual(cramped.maxContentHeight, 675)
    }

    func testScreenIsChosenFromTheSelectionNotThePointer() {
        let pointerOnLaptop = NSPoint(x: 700, y: 400)
        let selectionAbove = NSRect(x: 300, y: 1200, width: 80, height: 18)
        XCTAssertEqual(PopoverPlacement.screenPoint(for: .rect(selectionAbove), mouse: pointerOnLaptop), NSPoint(x: 340, y: 1209))
        XCTAssertEqual(PopoverPlacement.screenPoint(for: .point(NSPoint(x: 10, y: 1300)), mouse: pointerOnLaptop), NSPoint(x: 10, y: 1300))
        XCTAssertEqual(PopoverPlacement.screenPoint(for: .mouse, mouse: pointerOnLaptop), pointerOnLaptop)
    }
}
