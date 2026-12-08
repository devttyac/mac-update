import AppKit
import SwiftUI

enum MenuBarIconState: Equatable {
    case checking
    case upToDate
    case updatesAvailable(Int)
    case error
}

enum StatusIconRenderer {
    @MainActor
    static func menuBarImage(for state: MenuBarIconState) -> NSImage {
        switch state {
        case .checking:
            if let symbol = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Checking for updates") {
                symbol.isTemplate = true
                return symbol
            }
            return drawHexBadgeIcon(hasUpdates: false, isTemplate: true, description: "Checking for updates")
        case .upToDate:
            return drawHexBadgeIcon(hasUpdates: false, isTemplate: true, description: "All packages up to date")
        case .updatesAvailable(let count):
            let desc = count == 1 ? "1 update available" : "\(count) updates available"
            return drawHexBadgeIcon(hasUpdates: true, isTemplate: false, description: desc)
        case .error:
            if let symbol = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Update check failed") {
                symbol.isTemplate = true
                return symbol
            }
            return drawHexBadgeIcon(hasUpdates: false, isTemplate: true, description: "Update check failed")
        }
    }

    @MainActor
    private static func drawHexBadgeIcon(hasUpdates: Bool, isTemplate: Bool, description: String) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            let adaptiveTeal = NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return isDark
                    ? NSColor(srgbRed: 0.0, green: 0.84, blue: 0.78, alpha: 1.0)
                    : NSColor(srgbRed: 0.0, green: 0.54, blue: 0.50, alpha: 1.0)
            }
            let strokeColor: NSColor = hasUpdates ? adaptiveTeal : .labelColor

            // Open hexagon ("C"-shaped polygon modeled after cachy-update tray icon)
            let center = NSPoint(x: 8.2, y: 9.2)
            let radius: CGFloat = 6.5
            let hexAnglesDeg: [CGFloat] = [30, 90, 150, 210, 270, 330]
            let vertices: [NSPoint] = hexAnglesDeg.map { deg in
                let rad = deg * .pi / 180.0
                return NSPoint(
                    x: center.x + radius * cos(rad),
                    y: center.y + radius * sin(rad)
                )
            }

            let hexPath = NSBezierPath()
            hexPath.lineWidth = 2.1
            hexPath.lineCapStyle = .round
            hexPath.lineJoinStyle = .round
            hexPath.move(to: vertices[0])
            hexPath.line(to: vertices[1])
            hexPath.line(to: vertices[2])
            hexPath.line(to: vertices[3])
            hexPath.line(to: vertices[4])
            strokeColor.setStroke()
            hexPath.stroke()

            // Bottom-right badge circle
            let badgeRect = NSRect(x: 9.2, y: 1.2, width: 7.6, height: 7.6)
            let badgeCircle = NSBezierPath(ovalIn: badgeRect)
            if hasUpdates {
                strokeColor.setFill()
                badgeCircle.fill()

                // Upward arrow inside badge
                let arrow = NSBezierPath()
                arrow.lineWidth = 1.4
                arrow.lineCapStyle = .round
                arrow.lineJoinStyle = .round
                arrow.move(to: NSPoint(x: 13.0, y: 3.0))
                arrow.line(to: NSPoint(x: 13.0, y: 7.0))
                arrow.move(to: NSPoint(x: 11.4, y: 5.4))
                arrow.line(to: NSPoint(x: 13.0, y: 7.0))
                arrow.line(to: NSPoint(x: 14.6, y: 5.4))
                NSColor.white.setStroke()
                arrow.stroke()
            } else {
                // Hollow circle with checkmark
                let bgClear = NSBezierPath(ovalIn: badgeRect.insetBy(dx: -0.5, dy: -0.5))
                NSGraphicsContext.current?.saveGraphicsState()
                NSGraphicsContext.current?.compositingOperation = .clear
                bgClear.fill()
                NSGraphicsContext.current?.restoreGraphicsState()

                badgeCircle.lineWidth = 1.3
                strokeColor.setStroke()
                badgeCircle.stroke()

                let check = NSBezierPath()
                check.lineWidth = 1.35
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                check.move(to: NSPoint(x: 11.1, y: 4.9))
                check.line(to: NSPoint(x: 12.5, y: 3.5))
                check.line(to: NSPoint(x: 14.9, y: 6.3))
                strokeColor.setStroke()
                check.stroke()
            }

            return true
        }
        image.isTemplate = isTemplate
        image.accessibilityDescription = description
        return image
    }
}
