import CoreGraphics
import Testing
@testable import TransKeyCore

@Suite("Caret Layout & Multi-Monitor Positioning Tests")
struct CaretLayoutCalculatorTests {
    private let primaryScreen = ScreenBounds(
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 40, width: 1512, height: 910)
    )
    private let leftExternalScreen = ScreenBounds(
        frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055)
    )

    @Test("Rejects degenerate (0,0) sentinel rects returned by Electron/Chromium apps")
    func rejectsDegenerateOrigin() {
        let sentinel = CGRect(x: 0, y: 0, width: 0, height: 18)
        #expect(!CaretLayoutCalculator.isValidScreenRect(sentinel, screens: [primaryScreen]))

        let nearZero = CGRect(x: 1, y: 1, width: 2, height: 20)
        #expect(!CaretLayoutCalculator.isValidScreenRect(nearZero, screens: [primaryScreen]))

        let nanRect = CGRect(x: CGFloat.nan, y: 400, width: 2, height: 20)
        #expect(!CaretLayoutCalculator.isValidScreenRect(nanRect, screens: [primaryScreen]))

        let offScreen = CGRect(x: 5000, y: 5000, width: 2, height: 20)
        #expect(!CaretLayoutCalculator.isValidScreenRect(offScreen, screens: [primaryScreen]))

        let valid = CGRect(x: 320, y: 500, width: 2, height: 20)
        #expect(CaretLayoutCalculator.isValidScreenRect(valid, screens: [primaryScreen]))
    }

    @Test("Places HUD strictly below mid-screen caret with 10pt clearance and zero text overlap")
    func placesBelowMidScreenCaret() {
        let caret = CGRect(x: 400, y: 600, width: 4, height: 22)
        let panel = CaretLayoutCalculator.computePanelFrame(
            caretRect: caret,
            panelSize: CGSize(width: 440, height: 120),
            screens: [primaryScreen]
        )

        #expect(panel.maxY == caret.minY - 10)
        #expect(!panel.intersects(caret))
        #expect(primaryScreen.visibleFrame.contains(panel))
    }

    @Test("Flips HUD strictly above caret when near bottom edge of screen")
    func flipsAboveNearBottomEdge() {
        // Caret sits right above the Dock (y=75, visibleFrame.minY=40 -> only 35pt below)
        let caret = CGRect(x: 300, y: 75, width: 4, height: 22)
        let panel = CaretLayoutCalculator.computePanelFrame(
            caretRect: caret,
            panelSize: CGSize(width: 440, height: 130),
            screens: [primaryScreen]
        )

        #expect(panel.minY == caret.maxY + 10)
        #expect(!panel.intersects(caret))
        #expect(primaryScreen.visibleFrame.contains(panel))
    }

    @Test("Clamps horizontally inside visibleFrame when caret is near right screen edge")
    func clampsNearRightEdge() {
        let caret = CGRect(x: 1450, y: 500, width: 4, height: 22)
        let panel = CaretLayoutCalculator.computePanelFrame(
            caretRect: caret,
            panelSize: CGSize(width: 440, height: 120),
            screens: [primaryScreen]
        )

        #expect(panel.maxX <= primaryScreen.visibleFrame.maxX - 10)
        #expect(panel.minX >= primaryScreen.visibleFrame.minX + 10)
        #expect(!panel.intersects(caret))
    }

    @Test("Handles multi-monitor negative coordinates on left external display cleanly")
    func multiMonitorNegativeCoords() {
        let caret = CGRect(x: -900, y: 520, width: 4, height: 22)
        #expect(CaretLayoutCalculator.isValidScreenRect(caret, screens: [primaryScreen, leftExternalScreen]))

        let panel = CaretLayoutCalculator.computePanelFrame(
            caretRect: caret,
            panelSize: CGSize(width: 440, height: 120),
            screens: [primaryScreen, leftExternalScreen]
        )

        #expect(leftExternalScreen.visibleFrame.contains(panel))
        #expect(panel.minX == -900)
        #expect(panel.maxY == caret.minY - 10)
    }
}
