import AppKit

enum CaptureSelectionHandles {
    private enum Edge { case min, mid, max }

    private static let positions: [(x: Edge, y: Edge)] = [
        (.min, .min), (.mid, .min), (.max, .min),
        (.min, .mid),               (.max, .mid),
        (.min, .max), (.mid, .max), (.max, .max),
    ]

    @MainActor
    static func cursor(for index: Int) -> NSCursor {
        let handle = positions[index]
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition
            switch (handle.x, handle.y) {
            case (.min, .max): position = .topLeft
            case (.mid, .max): position = .top
            case (.max, .max): position = .topRight
            case (.min, .mid): position = .left
            case (.max, .mid): position = .right
            case (.min, .min): position = .bottomLeft
            case (.mid, .min): position = .bottom
            default:           position = .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        if handle.x == .mid { return .resizeUpDown }
        if handle.y == .mid { return .resizeLeftRight }
        return .crosshair
    }

    static func points(for rect: NSRect) -> [NSPoint] {
        positions.map { point(for: $0, in: rect) }
    }

    private static func point(for position: (x: Edge, y: Edge), in rect: NSRect) -> NSPoint {
        NSPoint(x: coord(position.x, rect.minX, rect.maxX), y: coord(position.y, rect.minY, rect.maxY))
    }

    private static func coord(_ edge: Edge, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        switch edge {
        case .min: return lo
        case .mid: return (lo + hi) / 2
        case .max: return hi
        }
    }

    static func index(at location: NSPoint, in rect: NSRect) -> Int? {
        let radius: CGFloat = 8
        guard location.x >= rect.minX - radius, location.x <= rect.maxX + radius,
              location.y >= rect.minY - radius, location.y <= rect.maxY + radius else { return nil }
        return positions.firstIndex {
            let handle = point(for: $0, in: rect)
            let dx = handle.x - location.x
            let dy = handle.y - location.y
            return abs(dx) <= radius && abs(dy) <= radius && hypot(dx, dy) <= radius
        }
    }

    static func resized(_ r: NSRect, handle index: Int, dx: CGFloat, dy: CGFloat) -> NSRect {
        let handle = positions[index]
        var left = r.minX, right = r.maxX, bottom = r.minY, top = r.maxY
        switch handle.x {
        case .min: left += dx
        case .max: right += dx
        case .mid: break
        }
        switch handle.y {
        case .min: bottom += dy
        case .max: top += dy
        case .mid: break
        }
        return NSRect(x: min(left, right), y: min(bottom, top), width: abs(right - left), height: abs(top - bottom))
    }

    static func clamped(_ r: NSRect, to limits: NSRect) -> NSRect {
        var r = r
        r.size.width = min(r.width, limits.width)
        r.size.height = min(r.height, limits.height)
        r.origin.x = min(max(limits.minX, r.minX), limits.maxX - r.width)
        r.origin.y = min(max(limits.minY, r.minY), limits.maxY - r.height)
        return r
    }
}
