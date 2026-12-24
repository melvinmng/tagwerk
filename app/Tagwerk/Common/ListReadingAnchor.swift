import SwiftUI

enum ListReadingAlignment {
    static let row = UnitPoint(x: 0.5, y: 0.33)
}

/// Lists recycle their cells while applying new font metrics. Store the visible frames
/// separately for each size so the first new frame never replaces the previous reading point.
@MainActor
final class ListReadingAnchor<Scope: Equatable> {
    var viewport: CGRect = .zero
    private var entries: [DynamicTypeSize: [AnyHashable: (scope: Scope, frame: CGRect)]] = [:]

    func record(_ id: AnyHashable, on scope: Scope, at size: DynamicTypeSize, frame: CGRect?) {
        if let frame, !frame.isEmpty {
            entries[size, default: [:]][id] = (scope, frame)
        } else if entries[size]?[id]?.scope == scope {
            entries[size]?[id] = nil
        }
    }

    /// The point can lie in an inset or on the moving "now" line. Find the nearest
    /// visible row, but leave the list alone when the reader is outside this section.
    func take(on scope: Scope, from size: DynamicTypeSize, lastRow: AnyHashable? = nil) -> AnyHashable? {
        defer { entries[size] = nil }
        guard let rows = entries[size], !viewport.isEmpty else { return nil }
        // A person who reached the end of the list should stay there, even when the
        // new type size leaves room for fewer rows above the final action.
        if let lastRow, isVisible(lastRow, on: scope, at: size),
           let frame = rows[lastRow]?.frame, viewport.maxY - frame.maxY < viewport.height * 0.25 {
            return lastRow
        }
        let point = viewport.minY + viewport.height * ListReadingAlignment.row.y
        var nearest: AnyHashable?
        var best = min(72, viewport.height / 5)
        for (id, row) in rows where row.scope == scope && row.frame.intersects(viewport) {
            let distance = max(row.frame.minY - point, point - row.frame.maxY, 0)
            if distance < best {
                nearest = id
                best = distance
            }
        }
        return nearest
    }

    func isVisible(_ id: AnyHashable, on scope: Scope, at size: DynamicTypeSize) -> Bool {
        guard let entry = entries[size]?[id], entry.scope == scope else { return false }
        let visible = viewport.intersection(entry.frame)
        return !visible.isNull && visible.height >= min(viewport.height / 2, entry.frame.height)
    }
}

private struct ListRowFrame: Equatable {
    let size: DynamicTypeSize
    let frame: CGRect
}

struct ListReadingRow<Scope: Equatable>: ViewModifier {
    let scope: Scope
    let rowID: AnyHashable
    let anchor: ListReadingAnchor<Scope>?
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        let category = size
        content
            .onGeometryChange(for: ListRowFrame.self) { geometry in
                ListRowFrame(size: category, frame: geometry.frame(in: .global))
            } action: { measurement in
                anchor?.record(rowID, on: scope, at: measurement.size, frame: measurement.frame)
            }
            .onDisappear { anchor?.record(rowID, on: scope, at: category, frame: nil) }
    }
}

struct KeepReadingPosition<Scope: Equatable>: ViewModifier {
    let scope: Scope
    let anchor: ListReadingAnchor<Scope>?
    let proxy: ScrollViewProxy
    var lastRow: AnyHashable? = nil
    @Environment(\.dynamicTypeSize) private var size
    @State private var target: Target?

    private struct Target: Equatable {
        let id: AnyHashable
        let scope: Scope
        let size: DynamicTypeSize
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { geometry in
                let frame = geometry.frame(in: .global)
                let insets = geometry.safeAreaInsets
                return CGRect(x: frame.minX, y: frame.minY + insets.top, width: frame.width,
                              height: max(0, frame.height - insets.top - insets.bottom))
            } action: { anchor?.viewport = $0 }
            .onChange(of: size) { previous, current in
                let visible = anchor?.take(on: scope, from: previous, lastRow: lastRow)
                // A sequence of size changes can recycle intermediate cells before they
                // settle. Stay with the reader's original row until they move again.
                target = (target?.id ?? visible).map { Target(id: $0, scope: scope, size: current) }
            }
            .onChange(of: scope) { target = nil }
            .onChange(of: lastRow) { target = nil }
            .onDisappear { target = nil }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .animating { target = nil }
            }
            .task(id: target) {
                guard let target, let anchor, target.scope == scope, target.size == size else { return }
                // Restore after the new cell layout. A tall off-screen summary can change
                // the estimated height once more when the list realizes its new cells.
                await Task.yield()
                guard !Task.isCancelled else { return }
                restore(target)
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                if !anchor.isVisible(target.id, on: scope, at: size) { restore(target) }
            }
    }

    private func restore(_ target: Target) {
        var transaction = Transaction(animation: nil)
        transaction.scrollContentOffsetAdjustmentBehavior = .disabled
        withTransaction(transaction) {
            proxy.scrollTo(target.id, anchor: target.id == lastRow ? .bottom : ListReadingAlignment.row)
        }
    }
}
