import Foundation

public struct R8Size: Equatable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct R8Rect: Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum AnamorphicDesqueeze: String, CaseIterable {
    case off = "OFF"
    case x133 = "1.33x"
    case x15 = "1.5x"
    case x18 = "1.8x"
    case x20 = "2.0x"

    public var factor: Double {
        switch self {
        case .off: return 1.0
        case .x133: return 1.33
        case .x15: return 1.5
        case .x18: return 1.8
        case .x20: return 2.0
        }
    }

    public func next() -> AnamorphicDesqueeze {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .off }
        return all[(idx + 1) % all.count]
    }

    public func displaySize(for source: R8Size) -> R8Size {
        guard source.width > 0, source.height > 0 else { return R8Size(width: 0, height: 0) }
        return R8Size(width: source.width * factor, height: source.height)
    }
}

public enum FrameGuide: String, CaseIterable {
    case off = "OFF"
    case scope239 = "2.39:1"
    case widescreen = "16:9"
    case classic = "4:3"
    case square = "1:1"
    case vertical = "9:16"

    public var aspectRatio: Double? {
        switch self {
        case .off: return nil
        case .scope239: return 2.39
        case .widescreen: return 16.0 / 9.0
        case .classic: return 4.0 / 3.0
        case .square: return 1.0
        case .vertical: return 9.0 / 16.0
        }
    }

    public func next() -> FrameGuide {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .off }
        return all[(idx + 1) % all.count]
    }

    /// Computes a centered crop guide rectangle inside `container`.
    /// Returns `nil` when disabled or when `container` has non-positive dimensions.
    public func guideRect(in container: R8Rect) -> R8Rect? {
        guard let targetAspect = aspectRatio,
              container.width > 0,
              container.height > 0 else {
            return nil
        }

        let containerAspect = container.width / container.height
        if targetAspect >= containerAspect {
            let h = container.width / targetAspect
            let y = container.y + (container.height - h) / 2.0
            return R8Rect(x: container.x, y: y, width: container.width, height: h)
        } else {
            let w = container.height * targetAspect
            let x = container.x + (container.width - w) / 2.0
            return R8Rect(x: x, y: container.y, width: w, height: container.height)
        }
    }
}
