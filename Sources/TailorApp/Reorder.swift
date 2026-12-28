import AppKit
import SwiftUI
import TailorCore
import UniformTypeIdentifiers

/// A section or an entry that can be dragged to another place in the CV.
enum Reorderable: Hashable {
    case section(String)
    case entry(EntryRef)

    /// The section, or the one the entry is in.
    var section: String {
        switch self {
        case let .section(id): id
        case let .entry(ref): ref.section
        }
    }
}

extension UTType {
    /// Tailor's own type, so that text fields and other apps don't take what is dragged for text.
    static let reorderable = UTType(exportedAs: "io.simson.tailor.reorderable")
}

extension AppModel {
    /// Where the dragged item would go when dropped on `item`: an entry takes the place of another one
    /// of its section, a section that of the section `item` is or belongs to.
    func dropTarget(over item: Reorderable) -> Reorderable? {
        switch (dragged, item) {
        case let (.section(id)?, _): item.section == id ? nil : .section(item.section)
        case let (.entry(ref)?, .entry(other)): ref.section == other.section && ref != other ? item : nil
        default: nil
        }
    }

    /// The side of `item` the dragged item would land on, when it is over it: below when it comes from above.
    func dropEdge(of item: Reorderable) -> VerticalEdge? {
        guard let dragged, dropTarget == item, let document else { return nil }
        let order: [Reorderable] = switch item {
        case .section: document.project.sections.map { .section($0.id) }
        case let .entry(ref):
            document.section(ref.section).map(document.rows)?.map { .entry(EntryRef(section: ref.section, id: $0["id"] ?? "")) } ?? []
        }
        guard let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: item) else { return nil }
        return from < to ? .bottom : .top
    }

    /// Notes what is being dragged, and makes it ready for the next drag when this one ends without a drop,
    /// which SwiftUI doesn't report: once the mouse button is up and what was dragged has slid back.
    func startDrag(_ item: Reorderable) {
        dragged = item
        let count = dragCount
        Task {
            while NSEvent.pressedMouseButtons & 1 != 0 { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(500))
            if dragCount == count { dragCount += 1 }
        }
    }

    func drop(on target: Reorderable) {
        switch (dragged, target) {
        case let (.section(id)?, .section(other)): change { $0.moveSection(id, to: other) }
        case let (.entry(ref)?, .entry(other)): change { $0.moveRow(ref, to: other) }
        default: break
        }
    }
}

/// The grip that a section or an entry is dragged by.
struct DragHandle: View {
    let item: Reorderable
    let title: String

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.tertiary)
            .frame(width: 18, height: 16)
            .dragSource(item, title: title)
            .help("Drag to reorder")
            // Entries can also be moved with their menus.
            .accessibilityHidden(true)
    }
}

extension View {
    /// Lets the view be dragged as `item`, shown as its title.
    func dragSource(_ item: Reorderable, title: String) -> some View {
        modifier(DragSource(item: item, title: title))
    }

    /// Lets a section or an entry be dropped here to take the place of `item`.
    func dropTarget(_ item: Reorderable) -> some View {
        modifier(DropTarget(item: item))
    }

    /// Draws a line where the dragged item would go when it takes the place of `item`, `spacing` being the
    /// gap to the views around this one. A view that is only the start or end of `item` has it on that edge.
    func dropLine(_ item: Reorderable, spacing: CGFloat, edges: VerticalEdge.Set = .all) -> some View {
        modifier(DropLine(item: item, spacing: spacing, edges: edges))
    }
}

private struct DragSource: ViewModifier {
    @Environment(AppModel.self) private var model
    let item: Reorderable
    let title: String

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onDrag {
                model.startDrag(item)
                let provider = NSItemProvider()
                // What is dragged is in the model; the data only has to be there.
                provider.registerDataRepresentation(forTypeIdentifier: UTType.reorderable.identifier, visibility: .ownProcess) {
                    $0(Data(), nil)
                    return nil
                }
                return provider
            } preview: {
                Text(title).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 6))
            }
            // SwiftUI may not start another drag from a view that was dragged before: make it anew.
            .id(model.dragCount)
    }
}

private struct DropTarget: ViewModifier {
    @Environment(AppModel.self) private var model
    let item: Reorderable

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onDrop(of: [.reorderable], delegate: ReorderDelegate(model: model, item: item))
    }
}

private struct DropLine: ViewModifier {
    @Environment(AppModel.self) private var model
    let item: Reorderable
    let spacing: CGFloat
    let edges: VerticalEdge.Set

    func body(content: Content) -> some View {
        let edge = model.dropEdge(of: item).flatMap { edges.contains(VerticalEdge.Set($0)) ? $0 : nil }
        content.overlay(alignment: edge == .bottom ? .bottom : .top) {
            if let edge {
                Capsule().fill(Color.accentColor).frame(height: 2)
                    .offset(y: (edge == .bottom ? 1 : -1) * (spacing / 2 + 1))
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct ReorderDelegate: DropDelegate {
    let model: AppModel
    let item: Reorderable

    func validateDrop(info: DropInfo) -> Bool { model.dropTarget(over: item) != nil }

    func dropEntered(info: DropInfo) { model.dropTarget = model.dropTarget(over: item) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        // Leaving the view before may be reported after entering this one.
        let target = model.dropTarget(over: item)
        if model.dropTarget != target { model.dropTarget = target }
        return DropProposal(operation: target == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) {
        if model.dropTarget == model.dropTarget(over: item) { model.dropTarget = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let target = model.dropTarget(over: item) else { return false }
        withAnimation {
            model.drop(on: target)
            model.dropTarget = nil
        }
        model.dragged = nil
        model.dragCount += 1
        return true
    }
}
