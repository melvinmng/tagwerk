import SwiftUI

enum ListReadingAlignment {
    static let row = UnitPoint(x: 0.5, y: 0.33)
    static let viewport = "readingViewport"
}

/// The list can report the new row frames before SwiftUI delivers the size change.
/// Remember the entry at reading height without redrawing the list on every scroll.
@MainActor
final class ListReadingAnchor<Scope: Equatable> {
    private var entries: [DynamicTypeSize: (scope: Scope, id: AnyHashable)] = [:]

    func record(_ id: AnyHashable, on scope: Scope, at size: DynamicTypeSize, visible: Bool) {
        if visible {
            entries[size] = (scope, id)
        } else if entries[size]?.scope == scope, entries[size]?.id == id {
            entries[size] = nil
        }
    }

    func take(on scope: Scope, from size: DynamicTypeSize) -> AnyHashable? {
        guard let entry = entries.removeValue(forKey: size), entry.scope == scope else { return nil }
        return entry.id
    }
}

struct ListReadingRow<Scope: Equatable>: ViewModifier {
    let scope: Scope
    let rowID: AnyHashable
    let anchor: ListReadingAnchor<Scope>?
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        let category = size
        content
            .onGeometryChange(for: DynamicTypeSize?.self) { geometry in
                guard let viewport = geometry.bounds(of: .named(ListReadingAlignment.viewport)) else { return nil }
                // Include the row insets so the reading point can fall between two labels.
                let point = viewport.minY + viewport.height * ListReadingAlignment.row.y
                return (-10..<(geometry.size.height + 10)).contains(point) ? category : nil
            } action: { match in
                anchor?.record(rowID, on: scope, at: category, visible: match != nil)
            }
            .onDisappear { anchor?.record(rowID, on: scope, at: category, visible: false) }
    }
}

struct KeepReadingPosition<Scope: Equatable>: ViewModifier {
    let scope: Scope
    let anchor: ListReadingAnchor<Scope>?
    let proxy: ScrollViewProxy
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content
            .coordinateSpace(name: ListReadingAlignment.viewport)
            .onChange(of: size) { previous, _ in
                guard let id = anchor?.take(on: scope, from: previous) else { return }
                withAnimation(nil) { proxy.scrollTo(id, anchor: ListReadingAlignment.row) }
            }
    }
}
