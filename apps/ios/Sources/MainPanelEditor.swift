import PadClientCore
import PadProtocol
import SwiftUI

/// Edit only local preferences. No command handlers are mounted on these keys.
struct MainPanelEditor: View {
    @Binding var draft: PadMainPanel
    let catalog: [String: QuickAction]
    let rows: [[String]]
    let spacing: CGFloat
    let smallHeight: CGFloat
    let largeHeight: CGFloat
    let voiceTitle: String
    let returnTitle: String
    @State private var drag: Drag?
    @GestureState private var tracking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var phase
    let fitsFive: Bool

    private struct Drag {
        let id: String
        var origin: CGPoint?
        var offset: CGSize = .zero
        var target: String?
        var preview: [String: CGRect] = [:]
        var order: PadMainPanel?
        var settling = false
    }

    private var spring: Animation? {
        reduceMotion ? nil : .spring(duration: 0.24, bounce: 0.12)
    }

    // Keep the spring for pickup and release. Sliding keys should settle quickly
    // before the finger crosses the next slot.
    private var reflow: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.16)
    }

    // The viewport depends on the key inventory, never on their order.
    // Wide keys can wrap differently during a move without resizing the touchpad.
    private var gridHeight: CGFloat {
        let units = rows.joined().reduce(0) { $0 + PadMainPanel.span($1) }
        let capacity = dynamicTypeSize.isAccessibilitySize ? 2 : 4
        let count = max(1, (units + capacity - 1) / capacity)
        let normal = CGFloat(count) * (smallHeight + spacing) + largeHeight - smallHeight
        return max(normal, CGFloat(count + 1) * (44 + spacing)) - spacing
    }

    private func frames(_ grid: [[String]], in size: CGSize) -> [String: CGRect] {
        let gaps = CGFloat(grid.count - 1) * spacing
        let h = min(largeHeight, max(0, size.height - gaps) / CGFloat(max(1, grid.count)))
        var result: [String: CGRect] = [:]
        var y: CGFloat = 0
        for row in grid {
            let unit = (size.width + spacing) / CGFloat(row.map(PadMainPanel.span).reduce(0, +))
            var x: CGFloat = 0
            for id in row {
                let w = max(0, unit * CGFloat(PadMainPanel.span(id)) - spacing)
                result[id] = CGRect(x: x, y: y, width: w, height: h)
                x += w + spacing
            }
            y += h + spacing
        }
        return result
    }

    var body: some View {
        GeometryReader { proxy in
            let original = frames(rows, in: proxy.size)
            ZStack(alignment: .topLeading) {
                if let drag, let slot = drag.preview[drag.id] ?? original[drag.id] {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(Color.accentColor.opacity(0.1))
                        .overlay { RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor.opacity(0.6)) }
                        .frame(width: slot.width, height: slot.height)
                        .position(x: slot.midX, y: slot.midY)
                        .animation(reflow, value: slot)
                        .allowsHitTesting(false)
                }
                // One stable identity per key, including moves between different rows.
                let ids = rows.flatMap { $0 }
                ForEach(ids.sorted(), id: \.self) { id in
                    if let base = original[id] {
                        let lifted = drag?.id == id && drag?.settling != true
                        let slot = lifted ? base : drag?.preview[id] ?? base
                        let offset = lifted ? drag?.offset ?? .zero : .zero
                        let center = CGPoint(x: slot.midX + offset.width, y: slot.midY + offset.height)
                        Group {
                            if id == "more" {
                                addMenu(height: slot.height).disabled(drag != nil)
                            } else if let item = catalog[id] {
                                key(item, height: slot.height)
                                    .modifier(KeyWiggle(id: id, enabled: !reduceMotion && drag == nil && phase == .active))
                                    .highPriorityGesture(reorder(id, original: original, size: proxy.size))
                            }
                        }
                        .frame(width: slot.width, height: slot.height)
                        .animation(spring) { content in
                            content.scaleEffect(lifted && !reduceMotion ? 1.035 : 1)
                                .shadow(color: .black.opacity(lifted ? 0.14 : 0), radius: 6, y: 3)
                        }
                        .position(center)
                        .zIndex(lifted ? 1 : 0)
                        .accessibilitySortPriority(-Double(ids.firstIndex(of: id) ?? ids.count))
                        .animation(lifted ? nil : reflow, value: center)
                    }
                }
            }
            .coordinateSpace(name: "panelGrid")
        }
        .frame(height: gridHeight)
        .onChange(of: tracking) { _, active in
            // Cancellation has no onEnded callback.
            if !active && drag?.settling != true { drag = nil }
        }
        .onChange(of: rows) { _, _ in
            // Wait until the parent has delivered the committed rows. Dropping
            // the preview earlier exposes the previous order for one frame.
            drag = nil
        }
        .onChange(of: phase) { _, _ in drag = nil }
        .sensoryFeedback(.impact(weight: .light), trigger: drag?.id) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: draft.order)
    }

    private func title(_ item: QuickAction) -> String {
        switch item.button.id {
        case "voice-f6": voiceTitle
        case "return": returnTitle
        case "undo-voice": "撤回"
        default: item.button.title
        }
    }

    private func addMenu(height: CGFloat) -> some View {
        Menu {
            ForEach(catalog.values.filter { !draft.order.contains($0.id) }
                .sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }) { item in
                Button(title(item), systemImage: item.button.systemImage) { draft.toggle(item.id) }
                    .accessibilityIdentifier("yunpad.panel.add.\(item.id)")
            }
            Divider()
            Button("恢复默认主面板", systemImage: "arrow.counterclockwise") { draft = .init() }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: "plus.circle.fill")
                Text("添加").font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: height)
            .contentShape(Rectangle())
        }
        .keySurface()
        .accessibilityIdentifier("yunpad.panel.add")
    }

    private func key(_ item: QuickAction, height: CGFloat) -> some View {
        let id = item.id
        let label = title(item)
        return VStack(spacing: 3) {
            Image(systemName: item.button.systemImage).actionTint(item.tint)
            Text(label).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, minHeight: height)
        .contentShape(Rectangle())
        .keySurface()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier("yunpad.panel.key.\(id)")
        .accessibilityAdjustableAction { direction in
            let keys = rows.flatMap { $0 }.filter { $0 != "more" }
            guard let index = keys.firstIndex(of: id) else { return }
            let next = index + (direction == .increment ? 1 : -1)
            if keys.indices.contains(next) { draft.move(id, to: keys[next], available: Set(keys)) }
        }
        .overlay(alignment: .topLeading) {
            Button { draft.toggle(id) } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除" + label)
            .accessibilityIdentifier("yunpad.panel.remove.\(id)")
            .offset(x: -5, y: -5)
            .opacity(drag == nil ? 1 : 0)
        }
    }

    private func destination(_ point: CGPoint, in slots: [String: CGRect]) -> String? {
        slots.first { $0.key != "more" && $0.value.insetBy(dx: -spacing / 2, dy: -spacing / 2).contains(point) }?.key
    }

    private func reorder(_ id: String, original: [String: CGRect], size: CGSize) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("panelGrid")))
            .updating($tracking) { _, active, _ in active = true }
            .onChanged { value in
                guard case .second(true, let movement) = value else { return }
                guard drag == nil || drag?.id == id else { return }
                var next = drag ?? Drag(id: id)
                if let movement, let base = original[id] {
                    // The first sample after a long press can already be outside the source key.
                    let start = next.origin ?? (base.contains(movement.startLocation)
                        ? movement.startLocation : CGPoint(x: base.midX, y: base.midY))
                    next.origin = start
                    next.offset = CGSize(width: movement.location.x - start.x, height: movement.location.y - start.y)
                }
                let target = movement.flatMap { movement in
                    // A small dead band prevents rapid reversals along slot edges.
                    if let current = next.target, let rect = original[current],
                       rect.insetBy(dx: -spacing, dy: -spacing).contains(movement.location) {
                        return current
                    }
                    return destination(movement.location, in: original)
                }
                // Translation follows the finger directly. Only a slot crossing needs a new layout.
                if target != next.target {
                    next.target = target
                    next.preview = [:]
                    next.order = nil
                    if let target, target != id {
                        var preview = draft
                        let available = Set(catalog.keys)
                        preview.move(id, to: target, available: available)
                        next.order = preview
                        let grid = preview.rows(available: available, accessible: dynamicTypeSize.isAccessibilitySize,
                                                fitsFive: fitsFive)
                        next.preview = frames(grid, in: size)
                    }
                }
                drag = next
            }
            .onEnded { value in
                guard drag?.id == id else { return }
                // Keep the preview mounted until the new rows arrive.
                if case .second(true, let movement?) = value,
                   destination(movement.location, in: original) != nil,
                   let order = drag?.order, order != draft {
                    drag?.settling = true
                    draft = order
                } else {
                    drag = nil
                }
            }
    }
}

private struct KeyWiggle: ViewModifier {
    let id: String
    let enabled: Bool
    @State private var running = false

    func body(content: Content) -> some View {
        let seed = id.utf8.reduce(0) { ($0 + Int($1)) % 13 }
        let angle = (PadMainPanel.span(id) == 2 ? 0.22 : 0.4) * (seed.isMultiple(of: 2) ? 1.0 : -1.0)
        content
            .rotationEffect(.degrees(enabled ? (running ? angle : -angle) : 0))
            .animation(enabled ? .easeInOut(duration: 0.30 + Double(seed) * 0.005)
                .repeatForever(autoreverses: true) : nil, value: running)
            .onChange(of: enabled, initial: true) { _, active in running = active }
    }
}

/// Share leftover width among the keys in a row without leaving empty grid cells.
struct PanelRow: Layout {
    let spans: [Int]
    let height: CGFloat
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 320, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let unit = (bounds.width + spacing) / CGFloat(max(1, spans.reduce(0, +)))
        var x = bounds.minX
        for (view, span) in zip(subviews, spans) {
            let width = max(0, unit * CGFloat(span) - spacing)
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}
