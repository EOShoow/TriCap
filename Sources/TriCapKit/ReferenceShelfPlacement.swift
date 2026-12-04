import Foundation

public enum ReferenceShelfCorner: String, Codable, CaseIterable, Sendable {
    case topRight, topLeft, bottomRight, bottomLeft

    private var isRight: Bool { self == .topRight || self == .bottomRight }
    private var isTop: Bool { self == .topRight || self == .topLeft }

    public var displayName: String {
        switch self {
        case .topRight: "Top Right"
        case .topLeft: "Top Left"
        case .bottomRight: "Bottom Right"
        case .bottomLeft: "Bottom Left"
        }
    }

    fileprivate func point(in frame: CGRect) -> CGPoint {
        CGPoint(x: isRight ? frame.maxX : frame.minX, y: isTop ? frame.maxY : frame.minY)
    }

    fileprivate func frame(from point: CGPoint, size: CGSize) -> CGRect {
        CGRect(x: isRight ? point.x - size.width : point.x, y: isTop ? point.y - size.height : point.y,
               width: size.width, height: size.height)
    }

    fileprivate static func nearest(to point: CGPoint, in area: CGRect) -> Self {
        switch (point.x >= area.midX, point.y >= area.midY) {
        case (true, true): .topRight
        case (false, true): .topLeft
        case (true, false): .bottomRight
        case (false, false): .bottomLeft
        }
    }
}

public struct ReferenceShelfPlacement: Codable, Equatable, Sendable {
    public struct Screen: Equatable, Sendable {
        public let frame: CGRect
        public let visibleFrame: CGRect

        public init(frame: CGRect, visibleFrame: CGRect) {
            self.frame = frame
            self.visibleFrame = visibleFrame
        }
    }

    public struct Anchor: Codable, Equatable, Sendable {
        public let point: CGPoint
        public let screenFrame: CGRect
        public let corner: ReferenceShelfCorner

        public init(point: CGPoint, screenFrame: CGRect, corner: ReferenceShelfCorner) {
            self.point = point
            self.screenFrame = screenFrame
            self.corner = corner
        }
    }

    public let corner: ReferenceShelfCorner
    public var anchor: Anchor?

    public init(corner: ReferenceShelfCorner = .topRight, anchor: Anchor? = nil) {
        self.corner = corner
        self.anchor = anchor
    }

    public func frame(size: CGSize, screens: [Screen], preferred: Screen?) -> CGRect {
        if let anchor, let screen = screens.first(where: { $0.frame == anchor.screenFrame }) {
            return Self.clamped(anchor.corner.frame(from: anchor.point, size: size), to: screen.visibleFrame)
        }
        guard let screen = preferred ?? screens.first else { return CGRect(origin: .zero, size: size) }
        let point = corner.point(in: screen.visibleFrame.insetBy(dx: 14, dy: 14))
        return Self.clamped(corner.frame(from: point, size: size), to: screen.visibleFrame)
    }

    public func afterDrag(frame: CGRect, on screen: Screen) -> Self {
        let frame = Self.clamped(frame, to: screen.visibleFrame)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let edge = ReferenceShelfCorner.nearest(to: center, in: screen.visibleFrame)
        return Self(corner: corner, anchor: Anchor(point: edge.point(in: frame), screenFrame: screen.frame, corner: edge))
    }

    public static func clamped(_ frame: CGRect, to visible: CGRect) -> CGRect {
        CGRect(x: max(visible.minX, min(frame.minX, visible.maxX - frame.width)),
               y: max(visible.minY, min(frame.minY, visible.maxY - frame.height)),
               width: frame.width, height: frame.height)
    }
}
