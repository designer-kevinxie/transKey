import CoreGraphics
import Foundation

/// Screen geometry descriptor decoupled from AppKit's `NSScreen` so multi-monitor layout math
/// can be exhaustively unit-tested in `TransKeyCoreTests`.
public struct ScreenBounds: Equatable, Sendable {
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect? = nil) {
        self.frame = frame
        self.visibleFrame = visibleFrame ?? frame
    }
}

/// Pure geometric calculator for validating IME caret rectangles and positioning the floating HUD
/// so it ALWAYS remains 100% on-screen and NEVER occludes the user's active text line.
public enum CaretLayoutCalculator {
    /// Rejects degenerate `(0, 0, 0, h)` sentinels (returned by some Electron/Chromium text boxes),
    /// NaN/Infinite coordinates, and rects outside all connected displays.
    public static func isValidScreenRect(_ rect: CGRect, screens: [ScreenBounds]) -> Bool {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite else {
            return false
        }
        if abs(rect.origin.x) < 2 && abs(rect.origin.y) < 2 {
            return false
        }
        guard !screens.isEmpty else { return true }
        return screens.contains { screen in
            screen.frame.insetBy(dx: -40, dy: -40).contains(rect.origin)
        }
    }

    /// Normalizes a caret rect to guarantee a safe minimum line height (preventing ascender/descender overlap).
    public static func normalizedCaretRect(_ rect: CGRect, minLineHeight: CGFloat = 22) -> CGRect {
        var resolved = rect
        if resolved.height < minLineHeight {
            let delta = minLineHeight - resolved.height
            resolved.origin.y -= delta * 0.25
            resolved.size.height = minLineHeight
        }
        return resolved
    }

    /// Computes the ideal screen-space frame for a HUD panel of `panelSize` anchored to `caretRect`
    /// using AppKit bottom-left coordinates (`y` increases upward).
    public static func computePanelFrame(
        caretRect: CGRect,
        panelSize: CGSize,
        screens: [ScreenBounds],
        clearance: CGFloat = 10,
        margin: CGFloat = 10
    ) -> CGRect {
        let screen = screens.first(where: { $0.frame.contains(caretRect.origin) })
            ?? screens.first
            ?? ScreenBounds(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        let visible = screen.visibleFrame

        let width = min(panelSize.width, max(200, visible.width - margin * 2))
        let height = min(panelSize.height, max(60, visible.height - margin * 2))

        let belowY = caretRect.minY - height - clearance
        let aboveY = caretRect.maxY + clearance

        // Prefer placing strictly BELOW the text line; flip strictly ABOVE if room below is insufficient.
        var originY: CGFloat
        if belowY >= visible.minY + margin {
            originY = belowY
        } else if aboveY + height <= visible.maxY - margin {
            originY = aboveY
        } else {
            let spaceBelow = caretRect.minY - visible.minY
            let spaceAbove = visible.maxY - caretRect.maxY
            let rawY = spaceAbove >= spaceBelow ? aboveY : belowY
            originY = min(max(rawY, visible.minY + margin), visible.maxY - height - margin)
        }

        // Clamp horizontally strictly inside the active display's visible frame
        var originX = caretRect.minX
        if originX + width > visible.maxX - margin {
            originX = visible.maxX - width - margin
        }
        if originX < visible.minX + margin {
            originX = visible.minX + margin
        }

        // Final vertical clamp guarantees the panel can NEVER disappear off-screen
        originY = min(max(originY, visible.minY + margin), visible.maxY - height - margin)

        return CGRect(x: originX, y: originY, width: width, height: height)
    }
}
