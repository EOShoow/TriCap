import AppKit
import ApplicationServices
import CoreGraphics
import TriCapKit

/// A bounded, read-only view of the accessibility elements belonging to the selected window.
@MainActor
struct WindowAccessibility {
    private static let webAreaRole = "AXWebArea"
    private let application: AXUIElement
    private let quartzFrame: CGRect
    let window: AXUIElement
    let focus: AXUIElement?
    let deadline: TimeInterval

    init?(candidate: WindowCandidate) {
        guard AXIsProcessTrusted(), let pid = candidate.processID,
              let height = NSScreen.screens.first?.frame.height else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.06)
        guard let focusedWindow: AXUIElement = Self.attribute(app, kAXFocusedWindowAttribute),
              let position: AXValue = Self.attribute(focusedWindow, kAXPositionAttribute),
              let size: AXValue = Self.attribute(focusedWindow, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        let quartzFrame = CGRect(origin: point, size: dimensions)
        let frame = CoordinateConverter.appKitRect(fromQuartzRect: quartzFrame, primaryHeightInPoints: height)
        guard Self.framesMatch(frame, candidate.frame) else { return nil }
        application = app
        self.quartzFrame = quartzFrame
        window = focusedWindow
        deadline = ProcessInfo.processInfo.systemUptime + 0.18
        if let element: AXUIElement = Self.attribute(app, kAXFocusedUIElementAttribute),
           let owner: AXUIElement = Self.attribute(element, kAXWindowAttribute), CFEqual(owner, focusedWindow) {
            focus = element
        } else {
            focus = nil
        }
    }

    var title: String? { string(window, kAXTitleAttribute) }

    var focusedChain: [AXUIElement] { focusedChain(limit: 12) }

    func focusedChain(limit: Int) -> [AXUIElement] {
        let result = ancestorChain(from: focus, limit: limit)
        if let last = result.last, CFEqual(last, window) { return result }
        return result + [window]
    }

    /// `point` uses Quartz/AX global points, with the primary display's top-left as its origin.
    func hitChain(at point: CGPoint) -> [AXUIElement] {
        guard quartzFrame.contains(point), withinDeadline else { return [] }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return [] }
        if withinDeadline, let owner: AXUIElement = Self.attribute(hit, kAXWindowAttribute) {
            guard CFEqual(owner, window) else { return [] }
            return ancestorChain(from: hit, limit: 28, stopAtWebArea: true)
        }
        let result = ancestorChain(from: hit, limit: 28)
        if let last = result.last, CFEqual(last, window) { return result }
        return []
    }

    private func ancestorChain(from first: AXUIElement?, limit: Int, stopAtWebArea: Bool = false) -> [AXUIElement] {
        var result: [AXUIElement] = []
        var element = first
        while let current = element, result.count < limit, withinDeadline {
            result.append(current)
            if CFEqual(current, window) || (stopAtWebArea && role(current) == Self.webAreaRole) { break }
            element = Self.attribute(current, kAXParentAttribute)
        }
        return result
    }

    var document: String? {
        for element in focusedChain {
            if let location = string(element, kAXDocumentAttribute) { return location }
            if role(element) == Self.webAreaRole, let location = string(element, kAXURLAttribute) { return location }
        }
        return nil
    }

    var selectedText: String? {
        let chain = focusedChain
        guard let focus, chain.contains(where: { role($0) == Self.webAreaRole }), withinDeadline,
              !chain.contains(where: { string($0, kAXSubroleAttribute) == kAXSecureTextFieldSubrole }), withinDeadline,
              let selected: String = Self.attribute(focus, kAXSelectedTextAttribute) else { return nil }
        return WindowObjectRules.label(selected, limit: 1600)
    }

    func string(_ element: AXUIElement, _ name: String) -> String? {
        guard withinDeadline else { return nil }
        if let result: String = Self.attribute(element, name) { return result }
        if let result: URL = Self.attribute(element, name) { return result.absoluteString }
        return nil
    }

    func role(_ element: AXUIElement) -> String? { string(element, kAXRoleAttribute) }

    func pageMarkers(_ element: AXUIElement) -> [String] {
        guard withinDeadline else { return [] }
        let names = ["AXDOMClassList", "AXDOMIdentifier", kAXIdentifierAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &values) == .success,
              let values = values as? [Any] else { return [] }
        return values.flatMap { value -> [String] in
            if let classes = value as? [String] { return classes }
            return (value as? String)?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []
        }
    }

    func children(_ element: AXUIElement, _ attribute: String = kAXChildrenAttribute, limit: Int = 20) -> [AXUIElement] {
        guard withinDeadline else { return [] }
        var result: CFArray?
        guard AXUIElementCopyAttributeValues(element, attribute as CFString, 0, limit, &result) == .success,
              let elements = result as? [AXUIElement] else { return [] }
        return elements
    }

    func frame(of element: AXUIElement) -> CGRect? {
        guard withinDeadline,
              let position: AXValue = Self.attribute(element, kAXPositionAttribute),
              let size: AXValue = Self.attribute(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    func firstDescendant<T>(limit: Int, matching predicate: (AXUIElement) -> T?) -> T? {
        var queue = [window]
        var index = 0
        while index < queue.count, withinDeadline {
            let element = queue[index]
            if let result = predicate(element) { return result }
            if queue.count < limit { queue += children(element, limit: min(20, limit - queue.count)) }
            index += 1
        }
        return nil
    }

    private func childrenWithStatus(_ element: AXUIElement, limit: Int) -> (elements: [AXUIElement], failed: Bool) {
        guard withinDeadline else { return ([], true) }
        var result: CFArray?
        let err = AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, 0, limit, &result)
        switch err {
        case .success:
            return ((result as? [AXUIElement]) ?? [], false)
        case .attributeUnsupported, .noValue:
            return ([], false)
        default:
            return ([], true)
        }
    }

    func descendants<T>(limit: Int, childLimit: Int = 64, matching predicate: (AXUIElement) -> T?) -> (matches: [T], complete: Bool) {
        var queue = [window]
        var index = 0
        var matches: [T] = []
        var incomplete = false
        while index < queue.count, withinDeadline {
            let element = queue[index]
            if let result = predicate(element) { matches.append(result) }
            if queue.count < limit {
                let step = childrenWithStatus(element, limit: min(childLimit, limit - queue.count))
                if step.failed || (step.elements.count == childLimit && queue.count + step.elements.count < limit) {
                    incomplete = true
                }
                queue += step.elements
            } else {
                incomplete = true
            }
            index += 1
        }
        let complete = !incomplete && index >= queue.count && withinDeadline
        return (matches, complete)
    }

    private var withinDeadline: Bool { ProcessInfo.processInfo.systemUptime < deadline }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result as? T
    }

    static func framesMatch(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 3 && abs(lhs.minY - rhs.minY) <= 3
            && abs(lhs.width - rhs.width) <= 3 && abs(lhs.height - rhs.height) <= 3
    }
}
