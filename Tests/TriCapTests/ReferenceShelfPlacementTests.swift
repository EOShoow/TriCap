import Foundation
import Testing
import TriCapKit

@Suite struct ReferenceShelfPlacementTests {
    private let primary = ReferenceShelfPlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1000, height: 720),
                                                          visibleFrame: CGRect(x: 0, y: 24, width: 1000, height: 672))
    private let external = ReferenceShelfPlacement.Screen(frame: CGRect(x: 1000, y: -100, width: 800, height: 600),
                                                           visibleFrame: CGRect(x: 1000, y: -80, width: 800, height: 556))
    private let size = CGSize(width: 200, height: 56)

    @Test func supportsAllFourCornersAndGrowsAwayFromTheirEdges() {
        let expected: [(ReferenceShelfCorner, CGPoint)] = [
            (.topRight, CGPoint(x: 786, y: 626)), (.topLeft, CGPoint(x: 14, y: 626)),
            (.bottomRight, CGPoint(x: 786, y: 38)), (.bottomLeft, CGPoint(x: 14, y: 38)),
        ]
        let larger = CGSize(width: 350, height: 80)
        for (corner, origin) in expected {
            let placement = ReferenceShelfPlacement(corner: corner)
            let frame = placement.frame(size: size, screens: [primary], preferred: primary)
            let expanded = placement.frame(size: larger, screens: [primary], preferred: primary)
            #expect(frame == CGRect(origin: origin, size: size))
            if [.topRight, .bottomRight].contains(corner) { #expect(expanded.maxX == frame.maxX) }
            else { #expect(expanded.minX == frame.minX) }
            if [.topLeft, .topRight].contains(corner) { #expect(expanded.maxY == frame.maxY) }
            else { #expect(expanded.minY == frame.minY) }
            #expect(primary.visibleFrame.contains(expanded))
        }
    }

    @Test func customDragRemembersItsDisplayAndTheNearestEdges() {
        let left = CGRect(x: 1032, y: -40, width: size.width, height: size.height)
        let right = CGRect(x: 1562, y: 390, width: size.width, height: size.height)
        let larger = CGSize(width: 300, height: 72)
        let placement = ReferenceShelfPlacement()
        let leftSaved = placement.afterDrag(frame: left, on: external)
        let rightSaved = placement.afterDrag(frame: right, on: external)
        #expect(leftSaved.anchor?.screenFrame == external.frame)
        #expect(leftSaved.anchor?.corner == .bottomLeft)
        #expect(rightSaved.anchor?.corner == .topRight)
        #expect(leftSaved.frame(size: size, screens: [primary, external], preferred: primary) == left)
        #expect(rightSaved.frame(size: size, screens: [primary, external], preferred: primary) == right)
        let leftExpanded = leftSaved.frame(size: larger, screens: [primary, external], preferred: primary)
        let rightExpanded = rightSaved.frame(size: larger, screens: [primary, external], preferred: primary)
        #expect(leftExpanded.origin == left.origin)
        #expect(rightExpanded.maxX == right.maxX)
        #expect(rightExpanded.maxY == right.maxY)
        #expect(external.visibleFrame.contains(leftExpanded))
        #expect(external.visibleFrame.contains(rightExpanded))
    }

    @Test func missingOrReconfiguredDisplayFallsBackToTheChosenInsetCorner() {
        let configured = ReferenceShelfPlacement(corner: .bottomLeft)
        let saved = configured.afterDrag(frame: CGRect(x: 1450, y: 280, width: size.width, height: size.height), on: external)
        #expect(saved.frame(size: size, screens: [primary], preferred: primary).origin == CGPoint(x: 14, y: 38))
        let resized = ReferenceShelfPlacement.Screen(frame: external.frame.insetBy(dx: 20, dy: 20),
                                                       visibleFrame: external.visibleFrame.insetBy(dx: 20, dy: 20))
        #expect(saved.frame(size: size, screens: [primary, resized], preferred: resized).origin == CGPoint(x: 1034, y: -46))
    }

    @Test func settingsRoundTripAndOlderSettingsDefaultToTheTopRight() throws {
        let placement = ReferenceShelfPlacement(corner: .topLeft)
            .afterDrag(frame: CGRect(x: 1300, y: 250, width: size.width, height: size.height), on: external)
        let data = try JSONEncoder().encode(AppSettings(referenceShelfPlacement: placement))
        let restored = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(restored.referenceShelfPlacement == placement)
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(legacy.referenceShelfPlacement == ReferenceShelfPlacement())
    }
}
