import SwiftUI
import TagwerkCore

/// The held event stays attached to the original canvas. A full grid at the same time scale takes
/// over the viewport, including the destination's ordinary event columns, blocks and travel times.
struct EventDragGrid: View {
    let drag: EventDayDrag
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { viewport in
            if let page = drag.page {
                destination(page)
                    .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
                    .id(page.plan.day)
                    .transition(reduceMotion ? .identity : .opacity)
                    .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: [])
            }
            if drag.isHeld {
                VStack(spacing: 0) {
                    weekStrip
                    if let page = drag.page {
                        let allDay = drag.model.allDayEvents(for: page.plan)
                        if !allDay.isEmpty {
                            Label(allDay.map(\.title).joined(separator: " · "), systemImage: "calendar")
                                .font(.caption).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                        }
                    }
                }
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
                .padding(.horizontal, EventDayDrag.stripInset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: drag.offset)
        .allowsHitTesting(false)
        .sensoryFeedback(.selection, trigger: drag.offset)
        .task(id: drag.page == nil ? 0 : drag.scrollDirection) {
            guard drag.page != nil, drag.scrollDirection != 0 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, drag.scroll(by: TaskGripDrag.edgeScrollStep / 2) else { return }
            }
        }
    }

    private func destination(_ page: EventDayDrag.Page) -> some View {
        let plan = page.plan
        var entries = drag.model.gridEntries(for: plan).filter { $0.id != drag.entry.id }
        entries.append(drag.displayEntry)
        let canvas = TimelineCanvas(model: drag.model, plan: plan, entries: entries, selectingIDs: nil, taskPreview: nil,
                                    onTap: { _ in }, onToggleSelection: { _ in }, onCommit: { _ in },
                                    isDragging: .constant(false), eventDrag: .constant(nil), canvasFrame: .constant(.zero),
                                    destination: drag)
        return canvas
            .environment(\.dayPageExtras, page.extras)
            .environment(\.isPagePreview, true)
            .padding(.horizontal)
            .offset(y: drag.gridY - TimelineCanvas.y(page.reference, canvas.shownRange))
    }

    private var weekStrip: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                let offset = drag.weekStart + index
                let day = drag.origin.adding(days: offset, calendar: drag.model.calendar)
                VStack(spacing: 2) {
                    Text(day.startDate(in: drag.model.calendar), format: .dateTime.weekday(.abbreviated))
                    Text(day.startDate(in: drag.model.calendar), format: .dateTime.day().month())
                }
                .font(.caption2.weight(.medium))
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: EventDayDrag.stripHeight)
                .background(offset == drag.offset ? Color.accentColor.opacity(0.28) : Color.clear, in: .rect(cornerRadius: 10))
            }
        }
    }
}
