import AppKit
import SwiftUI
import TriCapKit

@MainActor
@Observable
final class ReferenceDotShelfPresentation {
    struct Capture: Equatable {
        let itemID: ReferenceClipboard.Item.ID
        let token = UUID()
    }

    var capture: Capture?
    var hoveredID: ReferenceClipboard.Item.ID?
    var pulsingID: ReferenceClipboard.Item.ID?
    var scale: CGFloat = 1
    var dotPopScale: CGFloat = 1
    var rippleProgress: CGFloat = 0
    var borderGlow: Double = 0
    var badgeFlash: Double = 0
}

struct ReferenceDotShelfLayout {
    static let dotWidth: CGFloat = 22
    static let dotSpacing: CGFloat = 2
    static let controlHeight: CGFloat = 26
    static let actionWidth: CGFloat = 27
    static let actionSpacing: CGFloat = 2
    static let gripWidth: CGFloat = 22
    static let sidePadding: CGFloat = 8
    static let groupSpacing: CGFloat = 7
    static let bumpInset: CGFloat = 10
    static let capsuleHeight: CGFloat = 44
    static let overflowWidth: CGFloat = 12
    static let overflowSpacing: CGFloat = 4
    static let maxVisibleDots = 8

    let count: Int

    var hasOverflow: Bool { count > Self.maxVisibleDots }

    var allWidth: CGFloat { 61 + CGFloat(max(0, String(count).count - 2)) * 7 }

    var dotsWidth: CGFloat {
        let visible = CGFloat(min(count, Self.maxVisibleDots))
        return visible * Self.dotWidth + max(0, visible - 1) * Self.dotSpacing
    }

    var windowSize: CGSize {
        let overflow = hasOverflow ? Self.overflowWidth + Self.overflowSpacing : 0
        let actions = 2 * Self.actionWidth + Self.actionSpacing
        let width = Self.gripWidth + allWidth + dotsWidth + overflow + actions + 2 + 5 * Self.groupSpacing + 2 * Self.sidePadding
        return CGSize(width: width + 2 * Self.bumpInset, height: Self.capsuleHeight + 2 * Self.bumpInset)
    }
}

struct ReferenceDotShelfView: View {
    let clipboard: ReferenceClipboard
    let presentation: ReferenceDotShelfPresentation
    var onCopy: (ReferenceClipboard.Selection) -> Void = { _ in }
    var onEdit: (ReferenceClipboard.Item.ID?) -> Void = { _ in }
    var onHover: (ReferenceClipboard.Item.ID, NSView, Bool) -> Void = { _, _, _ in }
    var onNotice: (String, Bool) -> Void = { _, _ in }
    var onMove: () -> Void = {}
    var onInteractionChange: (Bool) -> Void = { _ in }
    var positionMenu: () -> NSMenu? = { nil }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Layout = ReferenceDotShelfLayout
    private var tint: Color { Color(nsColor: .controlAccentColor) }

    var body: some View {
        let layout = Layout(count: clipboard.items.count)
        let capsule = RoundedRectangle(cornerRadius: Layout.capsuleHeight / 2, style: .continuous)
        HStack(spacing: Layout.groupSpacing) {
            grip
            referenceHandle(layout)
            separator
            dotQueue(layout)
            separator
            HStack(spacing: Layout.actionSpacing) {
                action("编辑引用", symbol: "square.and.pencil") { onEdit(nil) }
                action("清空引用", symbol: "xmark") { clipboard.clear() }
            }
        }
        .padding(.horizontal, Layout.sidePadding)
        .frame(height: Layout.capsuleHeight)
        .background {
            ZStack {
                capsule.fill(Color(nsColor: .controlBackgroundColor))
                if presentation.borderGlow > 0 {
                    capsule.fill(tint.opacity(0.08 * presentation.borderGlow))
                }
            }
            .allowsHitTesting(false)
        }
        .overlay {
            ZStack {
                capsule.strokeBorder(.primary.opacity(0.11), lineWidth: 1)
                    .clipShape(capsule)
                if presentation.borderGlow > 0 {
                    capsule
                        .strokeBorder(tint.opacity(0.85 * presentation.borderGlow), lineWidth: 1.8)
                        .shadow(color: tint.opacity(0.55 * presentation.borderGlow), radius: 6, x: 0, y: 0)
                }
            }
            .allowsHitTesting(false)
        }
        .scaleEffect(presentation.scale)
        .padding(Layout.bumpInset)
    }

    private var grip: some View {
        ZStack {
            VStack(spacing: 3) {
                ForEach(0..<3) { _ in
                    HStack(spacing: 3) {
                        Circle().frame(width: 2.5, height: 2.5)
                        Circle().frame(width: 2.5, height: 2.5)
                    }
                }
            }
            .foregroundStyle(.secondary)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            WindowDragGrip(onMove: onMove, positionMenu: positionMenu)
        }
        .frame(width: Layout.gripWidth, height: 34)
    }

    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.12)).frame(width: 1, height: 18)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func referenceHandle(_ layout: Layout) -> some View {
        let count: Int
        let selected: Bool
        switch clipboard.shelfHandle {
        case .all(let total): (count, selected) = (total, false)
        case .selected(let total): (count, selected) = (total, true)
        }
        return HStack(spacing: 4) {
            Text(selected ? "已选" : "全部")
                .font(.system(size: 10, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? tint : Color.primary)
            Text(count, format: .number.grouping(.never))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .contentTransition(.numericText(value: Double(count)))
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: count)
                .foregroundStyle(presentation.badgeFlash > 0.35 ? Color.white : tint)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(tint.opacity(0.13 + 0.72 * presentation.badgeFlash), in: Capsule())
                .scaleEffect(1 + 0.14 * presentation.badgeFlash)
        }
        .fixedSize()
        .frame(width: layout.allWidth, height: Layout.controlHeight)
        .background(selected ? tint.opacity(0.12) : Color.primary.opacity(0.06), in: Capsule())
        .accessibilityHidden(true)
        .overlay {
            ReferenceDotDragArea(clipboard: clipboard, item: nil, onCopy: onCopy, onEdit: onEdit, onHover: onHover,
                                 onNotice: onNotice, onInteractionChange: onInteractionChange)
        }
    }

    private func dotQueue(_ layout: Layout) -> some View {
        HStack(spacing: Layout.overflowSpacing) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: Layout.dotSpacing) {
                        ForEach(clipboard.items) { item in dot(item) }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(width: layout.dotsWidth, height: Layout.controlHeight)
                .onChange(of: presentation.capture, initial: true) { _, capture in
                    guard layout.hasOverflow, let capture else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        scroll.scrollTo(capture.itemID, anchor: .trailing)
                    }
                }
            }
            if layout.hasOverflow {
                Image(systemName: "ellipsis")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: Layout.overflowWidth)
                    .help("横向滚动查看其余引用")
                    .accessibilityLabel("还有更多引用")
            }
        }
    }

    private func dot(_ item: ReferenceClipboard.Item) -> some View {
        let isSelected = clipboard.selectedIDs.contains(item.id)
        let isHovered = presentation.hoveredID == item.id
        let isPulsing = presentation.pulsingID == item.id
        return ZStack {
            if isPulsing && !reduceMotion {
                Circle()
                    .strokeBorder(tint.opacity(0.85 * (1 - presentation.rippleProgress)), lineWidth: 1.8)
                    .frame(width: 10, height: 10)
                    .scaleEffect(0.8 + 1.4 * presentation.rippleProgress)
            }
            Circle()
                .strokeBorder(tint.opacity(isHovered ? 0.75 : 0.38), lineWidth: 1.2)
                .frame(width: 18, height: 18)
                .opacity(isSelected || isHovered ? 1 : 0)
            Circle()
                .fill(isSelected || isPulsing ? tint : Color.primary.opacity(isHovered ? 0.43 : 0.29))
                .frame(width: 10, height: 10)
                .scaleEffect(isPulsing ? presentation.dotPopScale : 1)
        }
        .frame(width: Layout.dotWidth, height: Layout.controlHeight)
        .accessibilityHidden(true)
        .overlay {
            ReferenceDotDragArea(clipboard: clipboard, item: item, onCopy: onCopy, onEdit: onEdit, onHover: onHover,
                                 onNotice: onNotice, onInteractionChange: onInteractionChange)
        }
    }

    private func action(_ label: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: Layout.actionWidth, height: Layout.controlHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct WindowDragGrip: NSViewRepresentable {
    let onMove: () -> Void
    let positionMenu: () -> NSMenu?

    func makeNSView(context: Context) -> WindowDragHandle {
        let handle = WindowDragHandle()
        handle.setAccessibilityElement(true)
        handle.setAccessibilityLabel("移动引用暂存条")
        handle.setAccessibilityHelp("拖移浮窗，右键选择停靠角")
        return handle
    }

    func updateNSView(_ view: WindowDragHandle, context: Context) {
        view.onMove = onMove
        view.positionMenu = positionMenu
    }
}

private final class WindowDragHandle: NSView {
    var onMove: () -> Void = {}
    var positionMenu: () -> NSMenu? = { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        onMove()
        window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? { positionMenu() }
}

struct ReferenceDotPreview: View {
    static let size = CGSize(width: 270, height: 62)
    let item: ReferenceClipboard.Item

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
            if !item.summary.isEmpty {
                Text(item.summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 13)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.11)) }
    }
}

struct ReferenceCaptureBannerView: View {
    static let size = CGSize(width: 270, height: 34)
    let title: String
    let count: Int
    private var tint: Color { Color(nsColor: .controlAccentColor) }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text("#\(count)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(tint.opacity(0.13), in: Capsule())
        }
        .padding(.horizontal, 10)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.38), lineWidth: 1)
        }
    }
}
