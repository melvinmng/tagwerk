import Foundation
import HealthBridge
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

/// Empirical baseline measurements for the non-Quick-Win performance audit items.
/// Temporary diagnostic suite on `perf/audit-app-performance`; kept separate and never merged to `main`.
///
/// Output mechanism: `app/test-all.sh` and `scripts/ui-watchdog.py` suppress `print(...)` output of passing
/// tests and upload `test-failure-fast` only on failure. Recording each `PERF | ...` line via `Issue.record`
/// intentionally marks the diagnostic test red so CI prints every metric verbatim in the job log and attaches
/// diagnostics without modifying CI scripts or production code.
@MainActor
struct PerformanceAuditBenchmarks {
    nonisolated private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1_000.0
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000.0
    }

    nonisolated private static func fmt(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    nonisolated private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
        return sorted[idx]
    }

    nonisolated private static func measure(_ block: () throws -> Void) rethrows -> Double {
        let clock = ContinuousClock()
        let start = clock.now
        try block()
        return ms(start.duration(to: clock.now))
    }

    private static func measureAsync(_ block: () async throws -> Void) async rethrows -> Double {
        let clock = ContinuousClock()
        let start = clock.now
        try await block()
        return ms(start.duration(to: clock.now))
    }

    private static func makeTempFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "tagwerk-perf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func openSQLiteContainer(in folder: URL) throws -> ModelContainer {
        let storeURL = folder.appending(path: "tagwerk.sqlite")
        let config = ModelConfiguration(schema: ModelContainerFactory.schema, url: storeURL)
        let container = try ModelContainer(for: ModelContainerFactory.schema, configurations: config)
        container.mainContext.autosaveEnabled = false
        return container
    }

    /// Runs `body` with a SQLite-backed container whose `mainContext.autosaveEnabled` is disabled,
    /// releasing the container inside an `autoreleasepool` before removing the temporary folder.
    private static func withTempSQLiteContainer<T>(_ body: (ModelContainer, URL) throws -> T) throws -> T {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        return try autoreleasepool {
            let container = try openSQLiteContainer(in: folder)
            let result = try body(container, folder)
            if container.mainContext.hasChanges {
                try container.mainContext.save()
            }
            return result
        }
    }

    /// Async counterpart to `withTempSQLiteContainer`; releases the container before removing the folder.
    private static func withTempSQLiteContainerAsync<T>(_ body: (ModelContainer, URL) async throws -> T) async throws -> T {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let result: T
        do {
            let container = try openSQLiteContainer(in: folder)
            result = try await body(container, folder)
            if container.mainContext.hasChanges {
                try container.mainContext.save()
            }
        }
        autoreleasepool {}
        return result
    }

    private static func makeSyntheticJPEG(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 40, y: 40, width: width / 2, height: height / 2))
        }
        return image.jpegData(compressionQuality: 0.8) ?? Data()
    }

    private static func makeSyntheticPDF(at url: URL) throws {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            UIColor.white.setFill()
            ctx.fill(bounds)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16),
                .foregroundColor: UIColor.black,
            ]
            for row in 0..<25 {
                let text = "Invoice line \(row + 1) — Project milestone documentation and notes" as NSString
                text.draw(at: CGPoint(x: 40, y: 40 + row * 28), withAttributes: attrs)
            }
        }
        try data.write(to: url, options: .atomic)
    }

    private static func syntheticMarkdownDocument(sections: Int) -> String {
        var lines: [String] = ["# Weekly Planning Summary", ""]
        for i in 1...sections {
            lines.append("## Section \(i): Architecture and Tasks")
            lines.append("")
            lines.append("This paragraph summarizes **priority items**, *dependencies*, and `status` updates for milestone \(i).")
            lines.append("")
            lines.append("- [ ] Review pull request #\(500 + i) and verify edge cases")
            lines.append("- [x] Prepare weekly metrics for team sync \(i)")
            lines.append("- Follow up with stakeholder regarding delivery window")
            lines.append("")
        }
        lines.append("| Task | Owner | Estimate | Status |")
        lines.append("| --- | --- | ---: | --- |")
        for row in 1...6 {
            lines.append("| Milestone deliverable \(row) | Team \(row) | \(row * 30)m | In Progress |")
        }
        lines.append("")
        lines.append("```swift")
        lines.append("func computeBudget(minutes: Int, buffer: Int) -> Int { max(0, minutes - buffer) }")
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    /// Targeted re-measurement of the metrics affected by Run 52283639599 harness issues:
    /// - M4: isolated seed/reopen container lifetimes + split of `NoteStore.journalDays` vs. `HabitsModel` core
    /// - M6: wired `FakeCalendarStore` (60 events) without leaking `AppEnvironment` / real EventKit 1013
    /// - M8: explicit `autosaveEnabled = false`, explicit `save()`, and row-count assertions
    @Test func runAffectedBenchmarkRemeasurement() async throws {
        var lines: [String] = []
        lines.append(try benchM4ColdStartComponents())
        lines.append(try await benchM6WidgetAndWatchSnapshots())
        lines.append(try benchM8FriendsAndFinanceBodyReads())

        for line in lines {
            print("PERF | \(line)")
        }
        // Deliberate Issue.record: see top-of-file comment for CI log/diagnostics extraction.
        for line in lines {
            Issue.record("PERF | \(line)")
        }
    }

    // MARK: M1 - PlanningModel.reload() & loadNeighbours()

    private func benchM1PlanningReload() async throws -> String {
        try await Self.withTempSQLiteContainerAsync { container, _ in
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.planCalendarID = "plan"
        settings.deadlineCalendarIDs = ["deadlines"]
        try context.save()
        let calendar = testCalendar()
        let now = testNow()
        let today = PlanDay(date: now, calendar: calendar)

        let calStore = FakeCalendarStore()
        calStore.calendars = [
            ListInfo(id: "plan", title: "Tagwerk", colorHex: nil, kind: .calDAV),
            ListInfo(id: "work", title: "Arbeit", colorHex: nil, kind: .calDAV),
            ListInfo(id: "deadlines", title: "Fristen", colorHex: nil, kind: .calDAV),
        ]

        // 500 events across 120 days (40 time blocks, 10 deadlines, rest regular events)
        var tasks: [TaskItem] = []
        for i in 0..<100 {
            let dueDay = today.adding(days: (i % 30) - 5, calendar: calendar)
            var item = makeTask("Task \(i)", source: .local,
                                due: DueDate(year: dueDay.year, month: dueDay.month, day: dueDay.day))
            item.estimateMinutes = 30 + (i % 4) * 30
            item.priority = i % 5 == 0 ? .p1 : .p2
            tasks.append(item)
        }
        for i in 0..<500 {
            let dayOffset = (i % 120) - 20
            let day = today.adding(days: dayOffset, calendar: calendar)
            let hour = 8 + (i % 10)
            let start = day.startDate(in: calendar).addingTimeInterval(TimeInterval(hour * 3600))
            let end = start.addingTimeInterval(3600)
            let isBlock = i < 40
            let isDeadline = i >= 40 && i < 50
            let calID = isBlock ? "plan" : (isDeadline ? "deadlines" : "work")
            let url = isBlock ? TaskLinkURL.make(tasks[i % tasks.count].id) : nil
            calStore.storedEvents.append(CalendarEvent(
                id: "ev-\(i)", externalID: "ext-\(i)", calendarID: calID, title: "Event \(i)",
                start: start, end: end, isAllDay: false, url: url, isBusy: true, version: "1"
            ))
        }

        // 150 reminders, 20 recurring
        var reminders: [ReminderRecord] = []
        for i in 0..<150 {
            let dueDay = today.adding(days: i % 20, calendar: calendar)
            let rec: Recurrence? = i < 20
                ? Recurrence(rule: .weekly(interval: 1, weekdays: [2, 4]), start: today, end: nil, count: nil)
                : nil
            reminders.append(ReminderRecord(
                id: "rem-\(i)", title: "Reminder \(i)", notes: nil,
                due: DueDate(year: dueDay.year, month: dueDay.month, day: dueDay.day),
                ekPriority: 0, isCompleted: false, listID: "list-1",
                lastModified: now, recurrence: rec, createdAt: now, completedAt: nil, alarms: []
            ))
        }
        let remStore = InMemoryReminderStore(
            lists: [ListInfo(id: "list-1", title: "Tasks", colorHex: nil, kind: .calDAV)],
            records: reminders, defaultList: "list-1", now: { now }
        )

        let localProvider = FakeTaskProvider(source: .local, tasks: tasks)
        let taskList = TaskListModel(providers: [localProvider], now: { now }, calendar: calendar)
        await taskList.reload()

        let planStore = PlanStore(context: context)
        for i in 0..<25 { planStore.assign(tasks[i].id, to: today.adding(days: i % 5, calendar: calendar)) }

        let marks = EventMarkStore(context: context)
        let deadlineMarks = DeadlineMarkStore(context: context)
        for i in 40..<50 {
            deadlineMarks.mark(calStore.storedEvents[i], series: false)
        }
        for i in 0..<5 {
            let dlEvent = calStore.storedEvents[40 + i]
            let prepEvent = calStore.storedEvents[60 + i]
            deadlineMarks.link(prepEvent, toDeadline: "event:\(dlEvent.id)", title: dlEvent.title,
                               until: dlEvent.end, series: false)
        }

        let blocks = BlockPlanner(store: calStore, planStore: planStore, links: EventLinkStore(context: context),
                                  settings: settings, calendar: calendar)
        let planning = PlanningModel(taskList: taskList, calendarStore: calStore, reminderStore: remStore,
                                     planStore: planStore, efforts: RecurringEffortStore(context: context),
                                     blocks: blocks, settings: settings, marks: marks, deadlineMarks: deadlineMarks,
                                     now: { now }, calendar: calendar)
        planning.runsBackgroundLoads = true

        // Day scope
        let rBeforeDay = calStore.readCount
        let remBeforeDay = remStore.openReminderCalls
        let dayReloadMs = await Self.measureAsync { await planning.reload() }
        let rAfterDayReload = calStore.readCount - rBeforeDay
        let remAfterDayReload = remStore.openReminderCalls - remBeforeDay
        let dayNeighMs = await Self.measureAsync { await planning.neighbourLoad?.value }
        let rAfterDayAll = calStore.readCount - rBeforeDay
        let remAfterDayAll = remStore.openReminderCalls - remBeforeDay

        // Week scope
        planning.scope = .week
        let rBeforeWeek = calStore.readCount
        let remBeforeWeek = remStore.openReminderCalls
        let weekReloadMs = await Self.measureAsync { await planning.reload() }
        let weekNeighMs = await Self.measureAsync { await planning.neighbourLoad?.value }
        let rAfterWeekAll = calStore.readCount - rBeforeWeek
        let remAfterWeekAll = remStore.openReminderCalls - remBeforeWeek

        // Month scope
        planning.scope = .month
        let rBeforeMonth = calStore.readCount
        let remBeforeMonth = remStore.openReminderCalls
        let monthReloadMs = await Self.measureAsync { await planning.reload() }
        let rAfterMonth = calStore.readCount - rBeforeMonth
        let remAfterMonth = remStore.openReminderCalls - remBeforeMonth

        return "M1_PLANNING_RELOAD | day(reload=\(Self.fmt(dayReloadMs))ms, neigh=\(Self.fmt(dayNeighMs))ms, ekReads=\(rAfterDayReload)->\(rAfterDayAll), remCalls=\(remAfterDayReload)->\(remAfterDayAll)) | week(reload=\(Self.fmt(weekReloadMs))ms, neigh=\(Self.fmt(weekNeighMs))ms, ekReads=\(rAfterWeekAll), remCalls=\(remAfterWeekAll)) | month(reload=\(Self.fmt(monthReloadMs))ms, ekReads=\(rAfterMonth), remCalls=\(remAfterMonth))"
        }
    }

    // MARK: M2 - SearchModel & SearchResults & Estimate N+1

    private func benchM2SearchCorpus() async throws -> String {
        try await Self.withTempSQLiteContainerAsync { container, _ in
        let context = container.mainContext
        let calendar = testCalendar()
        let now = testNow()
        let today = PlanDay(date: now, calendar: calendar)

        // 300 open tasks, 300 completed, 1000 events, 300 notes, 80 friends, 40 shopping items
        let openTasks: [TaskItem] = (0..<300).map { i in
            let d = today.adding(days: (i % 60) - 10, calendar: calendar)
            return makeTask("Projekt Aufgabe \(i) Architektur Review", source: .local,
                            due: DueDate(year: d.year, month: d.month, day: d.day))
        }
        let completedTasks: [CompletedTask] = (0..<300).map { i in
            let item = makeTask("Erledigte Projekt Aufgabe \(i) Dokumentation", source: .reminders)
            return CompletedTask(item: item, completedAt: now.addingTimeInterval(TimeInterval(-i * 3600 * 12)))
        }
        let rawEvents: [CalendarEvent] = (0..<1000).map { i in
            let start = now.addingTimeInterval(TimeInterval((i - 500) * 3600 * 10))
            return CalendarEvent(id: "se-\(i)", externalID: nil, calendarID: i % 2 == 0 ? "work" : "personal",
                                 title: i % 10 == 0 ? "Projekt Sync \(i / 2)" : "Termin \(i) Planung",
                                 start: start, end: start.addingTimeInterval(3600),
                                 isAllDay: false, url: nil, isBusy: true, version: "1")
        }
        let sampleNoteMD = Self.syntheticMarkdownDocument(sections: 4)
        let rawNotes: [NoteRecord] = (0..<300).map { i in
            let text = "# Projekt Notiz \(i)\n\n" + sampleNoteMD
            let rec = NoteRecord(text: text, kind: .free, now: now.addingTimeInterval(TimeInterval(-i * 1800)))
            context.insert(rec)
            return rec
        }
        try context.save()

        let prepEventsMs = Self.measure {
            _ = SearchEvents.prepare(rawEvents, planCalendarID: "plan", merge: true)
        }
        let preparedEvents = SearchEvents.prepare(rawEvents, planCalendarID: "plan", merge: true)

        var noteItems: [NoteSearchItem] = []
        let plainTextMs = Self.measure {
            noteItems = rawNotes.enumerated().map { idx, n in
                AppEnvironment.searchItem(for: n, folderNames: [:],
                                          scanText: idx < 30 ? "Gescannte Rechnung Projekt \(idx) Betrag 120 EUR" : "")
            }
        }

        let friends: [FriendSearchItem] = (0..<80).map { i in
            FriendSearchItem(id: UUID(), name: "Freund Projekt \(i)", detail: "Enger Kreis")
        }
        let shopping: [ShoppingSearchItem] = (0..<40).map { i in
            ShoppingSearchItem(id: "shop-\(i)", name: "Artikel \(i)", quantity: "2x")
        }

        let sources = SearchSources(
            openTasks: { sortedTasks(openTasks, calendar: calendar) },
            events: { _ in preparedEvents },
            calendarNames: { ["work": "Arbeit", "personal": "Privat"] },
            completedTasks: { completedTasks },
            notes: { noteItems },
            shopping: { shopping },
            friends: { friends },
            settings: { SettingsSearchIndex.searchItems(for: $0) }
        )

        let model = SearchModel(sources: sources, now: { now }, calendar: calendar, sleep: { _ in })
        model.text = "Pr"
        try? await Task.sleep(for: .milliseconds(50)) // let initial event load complete

        let queries = ["Pr", "Pro", "Proj", "Proje", "Projek", "Projekt", "Projekt ", "Projekt 1"]
        var timesOpen: [Double] = []
        for q in queries {
            let elapsed = Self.measure { model.text = q }
            timesOpen.append(elapsed)
        }
        model.includeCompleted = true
        try? await Task.sleep(for: .milliseconds(50))
        var timesWithCompleted: [Double] = []
        for q in queries {
            let elapsed = Self.measure { model.text = q }
            timesWithCompleted.append(elapsed)
        }
        timesOpen.sort()
        timesWithCompleted.sort()

        // N+1 SwiftDataEstimateStore over 300 reminders vs 1 bulk fetch
        let estimateStore = SwiftDataEstimateStore(context: context)
        for i in 0..<300 { estimateStore.setMinutes(45, for: "rem-\(i)") }
        let nPlus1Ms = Self.measure {
            var sum = 0
            for i in 0..<300 { sum += estimateStore.minutes(for: "rem-\(i)") ?? 0 }
            _ = sum
        }
        let bulkMs = Self.measure {
            let all = (try? context.fetch(FetchDescriptor<ReminderEstimateRecord>())) ?? []
            let map = Dictionary(all.map { ($0.reminderID, $0.minutes) }, uniquingKeysWith: { a, _ in a })
            var sum = 0
            for i in 0..<300 { sum += map["rem-\(i)"] ?? 0 }
            _ = sum
        }

        return "M2_SEARCH | notePlainText300=\(Self.fmt(plainTextMs))ms | prepEvents1000=\(Self.fmt(prepEventsMs))ms | keystrokeOpen(p50=\(Self.fmt(Self.percentile(timesOpen, 0.5)))ms, p95=\(Self.fmt(Self.percentile(timesOpen, 0.95)))ms, sum8=\(Self.fmt(timesOpen.reduce(0, +)))ms) | keystrokeWithComp(p50=\(Self.fmt(Self.percentile(timesWithCompleted, 0.5)))ms, p95=\(Self.fmt(Self.percentile(timesWithCompleted, 0.95)))ms) | estimates300(N+1=\(Self.fmt(nPlus1Ms))ms vs bulk=\(Self.fmt(bulkMs))ms)"
        }
    }

    // MARK: M3 - Chat Streaming O(N^2) Markdown Parsing & NSCache Thrashing

    private func benchM3ChatStreamingMarkdown() -> String {
        let fullAnswer = Self.syntheticMarkdownDocument(sections: 6) // ~2.5-3 KB rich Markdown
        let chars = Array(fullAnswer)
        let chunkCount = 400
        let step = max(1, chars.count / chunkCount)
        var prefixes: [String] = []
        var end = step
        while end < chars.count {
            prefixes.append(String(chars[0..<end]))
            end += step
        }
        prefixes.append(fullAnswer)

        // Simulate static NSCache(countLimit = 200) from ChatMarkdownView
        final class Box { let blocks: [ChatBlock]; init(_ b: [ChatBlock]) { blocks = b } }
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 200

        let history: [String] = (0..<40).map { i in
            "## History message \(i)\n\nSummary for turn \(i) with **bold** and `code`.\n\n- Item A\n- Item B"
        }
        for msg in history {
            cache.setObject(Box(ChatMarkdown.blocks(msg)), forKey: msg as NSString)
        }
        let hitsBefore = history.filter { cache.object(forKey: $0 as NSString) != nil }.count

        let unthrottledMs = Self.measure {
            for p in prefixes {
                let key = p as NSString
                if cache.object(forKey: key) == nil {
                    cache.setObject(Box(ChatMarkdown.blocks(p)), forKey: key)
                }
            }
        }
        let hitsAfter = history.filter { cache.object(forKey: $0 as NSString) != nil }.count

        // Simulated 60ms throttling (~25 updates instead of ~400) without writing prefixes into history cache
        let throttledStride = max(1, prefixes.count / 25)
        var throttledCalls = 0
        let throttledMs = Self.measure {
            for idx in stride(from: 0, to: prefixes.count, by: throttledStride) {
                _ = ChatMarkdown.blocks(prefixes[idx])
                throttledCalls += 1
            }
            _ = ChatMarkdown.blocks(fullAnswer)
            throttledCalls += 1
        }
        let singleFinalMs = Self.measure { _ = ChatMarkdown.blocks(fullAnswer) }

        return "M3_CHAT_STREAM | len=\(chars.count)ch | unthrottled(\(prefixes.count) parses)=\(Self.fmt(unthrottledMs))ms | throttled(\(throttledCalls) parses)=\(Self.fmt(throttledMs))ms | single=\(Self.fmt(singleFinalMs))ms | historyCacheHits(before=\(hitsBefore)/40, after=\(hitsAfter)/40)"
    }

    // MARK: M4 - Cold Start Components (Temp SQLite + Files on Disk)

    private func benchM4ColdStartComponents() throws -> String {
        let folder = try Self.makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = testNow()
        let calendar = testCalendar()
        let today = PlanDay(date: now, calendar: calendar)
        let attachDir = folder.appending(path: "NoteAttachments", directoryHint: .isDirectory)
        let travelURL = folder.appending(path: "travel-times.json")

        // Phase 1: Seed synthetic corpus and close the seed container completely before reopening.
        try autoreleasepool {
            let seedContainer = try Self.openSQLiteContainer(in: folder)
            let seedCtx = seedContainer.mainContext
            let settings = try AppSettings.current(in: seedCtx)
            settings.movementSourceMigrated = true

            let seedNotes = NoteStore(context: seedCtx, now: { now })
            seedNotes.ensureDefaultFolders()
            let sampleText = Self.syntheticMarkdownDocument(sections: 2)
            var noteIDs: [UUID] = []
            for i in 0..<500 {
                let n = NoteRecord(text: "# Note \(i)\n\n\(sampleText)", kind: i < 60 ? .journal : .free,
                                   dayKey: i < 60 ? NoteDayKey.string(today.adding(days: -i, calendar: calendar)) : nil,
                                   now: now.addingTimeInterval(TimeInterval(-i * 3600)))
                seedCtx.insert(n)
                noteIDs.append(n.id)
            }
            try FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
            let smallPayload = Data(repeating: 0xAB, count: 4096)
            for i in 0..<100 {
                let rec = NoteAttachmentRecord(noteID: noteIDs[i], fileName: "img-\(i).jpg",
                                               typeIdentifier: "public.jpeg", byteCount: smallPayload.count,
                                               createdAt: now, roleRaw: "image")
                seedCtx.insert(rec)
                try smallPayload.write(to: attachDir.appending(path: "\(rec.id.uuidString).jpg"))
            }

            let intake = IntakeStore(context: seedCtx)
            for d in 0..<90 {
                let dayDate = today.adding(days: -d, calendar: calendar).startDate(in: calendar).addingTimeInterval(10 * 3600)
                intake.addDrink(DrinkValue(id: UUID(), date: dayDate, milliliters: 500))
                if d % 2 == 0 {
                    intake.addWorkout(WorkoutValue(id: "w-\(d)", activity: .running, start: dayDate, minutes: 40, kilocalories: 350, sourceName: "Tagwerk", isOwn: true))
                }
            }
            let habitStore = HabitStore(context: seedCtx)
            for h in 0..<10 {
                let habit = Habit(name: "Habit \(h)", symbol: "star", order: h,
                                  source: h == 0 ? .water : (h == 1 ? .movement : .manual),
                                  start: today.adding(days: -90, calendar: calendar))
                habitStore.save(habit)
                for d in 0..<60 { _ = habitStore.setCheck(habit.id, on: today.adding(days: -d, calendar: calendar), checked: true, at: now) }
            }
            let routineStore = RoutineStore(context: seedCtx)
            for d in 0..<90 {
                let day = today.adding(days: -d, calendar: calendar)
                routineStore.update(day) { $0.closeCompletedAt = now }
            }
            for i in 0..<20 {
                seedCtx.insert(RecurringEffortValue(reminderID: "reminders:r-\(i)", from: today, minutes: 30))
            }
            try seedCtx.save()

            var travelCache = TravelTimeCache(fileURL: travelURL)
            for i in 0..<300 {
                travelCache.store(minutes: 15 + (i % 30), forTrip: "trip-\(i)", now: now)
            }
            travelCache.save()
        }

        // Phase 2: Measure cold reopen on a fresh ModelContainer after the seed container is deallocated.
        return try autoreleasepool {
            var reopened: ModelContainer!
            let openSQLiteMs = try Self.measure {
                reopened = try Self.openSQLiteContainer(in: folder)
            }
            let ctx = reopened.mainContext
            let loadedSettings = try AppSettings.current(in: ctx)

            var noteCount = 0
            var attachmentCount = 0
            let notesAndOrphansMs = Self.measure {
                let att = NoteAttachmentStore(context: ctx, directory: attachDir, now: { now })
                let ns = NoteStore(context: ctx, now: { now }, attachments: att)
                ns.ensureDefaultFolders()
                let allNotes = ns.allNotes()
                noteCount = allNotes.count
                att.purgeOrphans(existingNoteIDs: Set(allNotes.map(\.id)))
                attachmentCount = att.index().count
            }
            let recurringMigMs = Self.measure { _ = RecurringEffortStore(context: ctx) }
            let experimentInitMs = Self.measure { _ = ExperimentStore(container: reopened, now: { now }, calendar: calendar) }
            let travelInitMs = Self.measure { _ = TravelTimeCache(fileURL: travelURL) }
            let adviceDeckMs = Self.measure { _ = AdviceDeck.shared(for: .current) }

            let window = HabitRules.window(today: today, calendar: calendar)
            let windowInterval = DateInterval(start: window.lowerBound.startDate(in: calendar),
                                              end: today.adding(days: 1, calendar: calendar).startDate(in: calendar))
            let ns = NoteStore(context: ctx, now: { now })
            let rs = RoutineStore(context: ctx)
            let habitStore = HabitStore(context: ctx)
            let intake = IntakeStore(context: ctx)

            // Verify every synthetic dataset was persisted and reloaded cleanly.
            let drinksCount = intake.drinks(in: windowInterval).count
            let workoutsCount = intake.workouts(in: windowInterval).count
            let habitsCount = habitStore.habits().count
            let checksCount = habitStore.checks(in: window).values.reduce(0) { $0 + $1.count }
            let closedDaysCount = rs.closedDays(in: window).count
            let effortsCount = try ctx.fetchCount(FetchDescriptor<RecurringEffortValue>())
            #expect(noteCount == 500)
            #expect(attachmentCount == 100)
            #expect(drinksCount == 90)
            #expect(workoutsCount == 45)
            #expect(habitsCount == 10)
            #expect(checksCount == 600)
            #expect(closedDaysCount == 90)
            #expect(effortsCount == 20)

            // Split HabitsModel init: (a) NoteStore.journalDays alone (triggers NoteStore.notes(.all) sort),
            // (b) HabitsModel without journalDays, (c) full HabitsModel init as wired in AppEnvironment.
            var journalDaysCount = 0
            let journalDaysMs = Self.measure {
                journalDaysCount = ns.journalDays(in: window).count
            }
            #expect(journalDaysCount == 60)

            let habitsCoreMs = Self.measure {
                _ = HabitsModel(
                    store: HabitStore(context: ctx), intake: IntakeStore(context: ctx),
                    health: FakeHealthStore(), settings: loadedSettings,
                    daySources: HabitDaySources(closedDays: { rs.closedDays(in: $0) },
                                                journalDays: { _ in [] },
                                                bibleStudyDays: { ns.completedSessionDays(in: $0) }),
                    calendar: calendar, now: { now }
                )
            }
            let habitsFullMs = Self.measure {
                _ = HabitsModel(
                    store: HabitStore(context: ctx), intake: IntakeStore(context: ctx),
                    health: FakeHealthStore(), settings: loadedSettings,
                    daySources: HabitDaySources(closedDays: { rs.closedDays(in: $0) },
                                                journalDays: { ns.journalDays(in: $0) },
                                                bibleStudyDays: { ns.completedSessionDays(in: $0) }),
                    calendar: calendar, now: { now }
                )
            }
            if ctx.hasChanges { try ctx.save() }
            let sumWithoutJournal = openSQLiteMs + notesAndOrphansMs + recurringMigMs + experimentInitMs + travelInitMs + adviceDeckMs + habitsCoreMs
            let sumFull = openSQLiteMs + notesAndOrphansMs + recurringMigMs + experimentInitMs + travelInitMs + adviceDeckMs + habitsFullMs

            return "M4_COLD_START | sqliteOpen=\(Self.fmt(openSQLiteMs))ms | notes+purgeOrphans=\(Self.fmt(notesAndOrphansMs))ms | recurringMig=\(Self.fmt(recurringMigMs))ms | expInit=\(Self.fmt(experimentInitMs))ms | travelCache300=\(Self.fmt(travelInitMs))ms | adviceDeck=\(Self.fmt(adviceDeckMs))ms | journalDays60=\(Self.fmt(journalDaysMs))ms | habitsCore90d=\(Self.fmt(habitsCoreMs))ms | habitsFull90d=\(Self.fmt(habitsFullMs))ms | sumNoJournal=\(Self.fmt(sumWithoutJournal))ms | sumFull=\(Self.fmt(sumFull))ms [verified: notes=\(noteCount), att=\(attachmentCount), drinks=\(drinksCount), workouts=\(workoutsCount), habits=\(habitsCount), checks=\(checksCount), closed=\(closedDaysCount), efforts=\(effortsCount)]"
        }
    }

    // MARK: M5 - BackupService synchronous @MainActor cost

    private func benchM5BackupMainActor() throws -> String {
        try Self.withTempSQLiteContainer { container, folder in
        let ctx = container.mainContext
        let settings = try AppSettings.current(in: ctx)
        let now = testNow()
        let attachDir = folder.appending(path: "BackupAttachments", directoryHint: .isDirectory)
        let safetyDir = folder.appending(path: "BackupSafety", directoryHint: .isDirectory)
        let att = NoteAttachmentStore(context: ctx, directory: attachDir, now: { now })
        let notes = NoteStore(context: ctx, now: { now }, attachments: att)
        notes.ensureDefaultFolders()

        let md = Self.syntheticMarkdownDocument(sections: 2)
        let jpeg100k = Self.makeSyntheticJPEG(width: 1200, height: 900)
        for i in 0..<300 {
            let n = try #require(notes.create(text: "# Backup Note \(i)\n\n\(md)"))
            if i < 40 {
                _ = try att.addImage(data: jpeg100k, to: n.id, name: "photo-\(i).jpg")
            }
        }
        let friends = FriendsStore(context: ctx, now: { now })
        for i in 0..<60 {
            if let f = friends.addFriend(givenName: "Person \(i)", familyName: "Test", circle: .friends) {
                friends.logContact(friendID: f.id, day: PlanDay(date: now, calendar: testCalendar()), kind: .met)
            }
        }

        let keyStore = BackupKeyStore.inMemory()
        let backup = BackupService(context: ctx, settings: settings, calendar: testCalendar(), appVersion: "1.0-bench",
                                   now: { now }, attachments: att, keyStore: keyStore, safetyCopyDirectory: safetyDir)

        var plainBytes = 0
        let plainMs = try Self.measure {
            let (data, _) = try backup.makeBackupFile()
            plainBytes = data.count
        }
        let material = BackupCrypto.KeyMaterial(key: Data(repeating: 0x42, count: 32),
                                                salt: Data(repeating: 0x11, count: 16),
                                                iterations: BackupCrypto.iterations)
        try backup.enableEncryption(with: material)
        var encBytes = 0
        let encMs = try Self.measure {
            let (data, _) = try backup.makeBackupFile()
            encBytes = data.count
        }

        return "M5_BACKUP_MAINACTOR | plain=\(Self.fmt(plainMs))ms (\(plainBytes / 1024)KB) | encrypted=\(Self.fmt(encMs))ms (\(encBytes / 1024)KB) [300 notes, 40 JPEGs, 60 friends]"
        }
    }

    // MARK: M6 - WidgetSnapshot.make & WidgetSnapshotWriter (wired FakeCalendarStore, no AppEnvironment leak)

    private func benchM6WidgetAndWatchSnapshots() async throws -> String {
        try await Self.withTempSQLiteContainerAsync { container, folder in
        let ctx = container.mainContext
        let snapDir = folder.appending(path: "Snapshots", directoryHint: .isDirectory)
        let now = testNow()
        let calendar = testCalendar()
        let today = PlanDay(date: now, calendar: calendar)
        let settings = try AppSettings.current(in: ctx)
        settings.setupCompleted = true
        settings.planCalendarID = "plan"
        settings.widgetShowsNutrition = true
        settings.movementSourceMigrated = true

        let tasks: [TaskItem] = (0..<100).map { i in
            let dueDay = today.adding(days: i % 10, calendar: calendar)
            return makeTask("Snapshot Task \(i)", source: .local,
                            due: DueDate(year: dueDay.year, month: dueDay.month, day: dueDay.day))
        }
        let calStore = FakeCalendarStore()
        calStore.calendars = [
            ListInfo(id: "plan", title: "Tagwerk", colorHex: "#2EB8A1", kind: .calDAV),
            ListInfo(id: "work", title: "Arbeit", colorHex: "#3B82F6", kind: .calDAV),
        ]
        for i in 0..<60 {
            let start = today.adding(days: i % 5, calendar: calendar).startDate(in: calendar)
                .addingTimeInterval(TimeInterval((8 + (i % 10)) * 3600))
            let isBlock = i < 15
            calStore.storedEvents.append(CalendarEvent(
                id: "we-\(i)", externalID: nil, calendarID: isBlock ? "plan" : "work",
                title: "Snapshot Event \(i)", start: start, end: start.addingTimeInterval(1800),
                isAllDay: false, url: isBlock ? TaskLinkURL.make(tasks[i].id) : nil,
                isBusy: true, version: "1"
            ))
        }
        let remStore = InMemoryReminderStore(lists: [ListInfo(id: "l1", title: "Tasks", colorHex: nil, kind: .calDAV)], now: { now })
        let taskList = TaskListModel(providers: [FakeTaskProvider(source: .local, tasks: tasks)], now: { now }, calendar: calendar)
        await taskList.reload()

        let planStore = PlanStore(context: ctx)
        for i in 0..<20 { planStore.assign(tasks[i].id, to: today.adding(days: i % 3, calendar: calendar)) }
        let blocks = BlockPlanner(store: calStore, planStore: planStore, links: EventLinkStore(context: ctx),
                                  settings: settings, calendar: calendar)
        let planning = PlanningModel(taskList: taskList, calendarStore: calStore, reminderStore: remStore,
                                     planStore: planStore, efforts: RecurringEffortStore(context: ctx),
                                     blocks: blocks, settings: settings, marks: EventMarkStore(context: ctx),
                                     deadlineMarks: DeadlineMarkStore(context: ctx), now: { now }, calendar: calendar)
        await planning.reload()

        let intake = IntakeStore(context: ctx)
        intake.addDrink(DrinkValue(id: UUID(), date: today.startDate(in: calendar).addingTimeInterval(9 * 3600), milliliters: 750))
        let budgets = DayBudgets(intake: intake, goals: GoalStore(context: ctx, settings: settings, calendar: calendar),
                                 dayHealth: DayHealthStore(context: ctx, now: { now }),
                                 health: FakeHealthStore(), settings: settings, calendar: calendar, now: { now })
        let habitStore = HabitStore(context: ctx)
        for h in 0..<5 {
            habitStore.save(Habit(name: "Snap Habit \(h)", symbol: "star", order: h, source: .manual,
                                  start: today.adding(days: -14, calendar: calendar)))
        }
        let habits = HabitsModel(store: habitStore, intake: intake, health: FakeHealthStore(),
                                 settings: settings, calendar: calendar, now: { now })
        try ctx.save()

        let writer = WidgetSnapshotWriter(directory: snapDir, reload: {})
        var snap: WidgetSnapshot!
        let makeMs = Self.measure {
            habits.refreshLocal(notify: false)
            let figures = budgets.figures(on: today)
            let todayIntake = SnapshotIntake(
                kcal: figures.totals.kcal, hasEstimate: figures.totals.hasEstimate, goalKcal: figures.plan.kcal,
                waterMilliliters: figures.totals.waterMilliliters, goalWaterMilliliters: figures.plan.waterMilliliters,
                steps: nil, goalSteps: figures.plan.stepsPerDay, creditedKcal: figures.budget.credited
            )
            snap = WidgetSnapshot.make(
                createdAt: now, days: planning.snapshotInput(from: today, days: 3),
                todayIntake: todayIntake, todayHabits: habits.todayCounter,
                unplanned: planning.snapshotUnplanned(today: today),
                showsNutrition: settings.widgetShowsNutrition, calendar: calendar
            )
        }
        let totalEvents = try snap.days.reduce(0) { acc, day in acc + (try #require(day.eventCount)) }
        let totalBlocks = try snap.days.reduce(0) { acc, day in acc + (try #require(day.blockCount)) }
        #expect(snap.days.count == 3)
        #expect(totalEvents > 0)
        #expect(totalBlocks > 0)

        let writeColdMs = Self.measure { writer.write(snap) }
        let writeUnchangedMs = Self.measure { writer.write(snap) }
        let fpMs = Self.measure { _ = snap.contentFingerprint() }
        let encMs = Self.measure { _ = try? snap.encoded() }

        return "M6_SNAPSHOT | makeSnapshot=\(Self.fmt(makeMs))ms | writeCold=\(Self.fmt(writeColdMs))ms | writeUnchanged=\(Self.fmt(writeUnchangedMs))ms | fingerprint=\(Self.fmt(fpMs))ms | encode=\(Self.fmt(encMs))ms [verified: days=\(snap.days.count), events=\(totalEvents), blocks=\(totalBlocks)]"
        }
    }

    // MARK: M7 - Notes Thumbnails (ImageIO/PDFKit) & Global ModelContext.didSave Invalidation

    private func benchM7NotesThumbnailsAndCacheInvalidation() throws -> String {
        try Self.withTempSQLiteContainer { container, folder in
        let ctx = container.mainContext
        let now = testNow()
        let attachDir = folder.appending(path: "ThumbAttachments", directoryHint: .isDirectory)
        let att = NoteAttachmentStore(context: ctx, directory: attachDir, now: { now })
        let notes = NoteStore(context: ctx, now: { now }, attachments: att)
        notes.ensureDefaultFolders()

        let jpegData = Self.makeSyntheticJPEG(width: 2048, height: 1536)
        var jpegIDs: [UUID] = []
        var pdfIDs: [UUID] = []
        let pdfSource = folder.appending(path: "sample.pdf")
        try Self.makeSyntheticPDF(at: pdfSource)

        let hostNote = try #require(notes.create(text: "# Attachments Host"))
        for i in 0..<20 {
            let rec = try att.addImage(data: jpegData, to: hostNote.id, name: "pic-\(i).jpg")
            jpegIDs.append(rec.id)
        }
        for _ in 0..<10 {
            let rec = try att.addFile(at: pdfSource, to: hostNote.id)
            pdfIDs.append(rec.id)
        }
        // Seed 500 notes to measure didSave cache invalidation penalty
        for i in 0..<500 {
            ctx.insert(NoteRecord(text: "# Cache Note \(i)\nBody content line for note \(i)", kind: .free, now: now))
        }
        try ctx.save()

        var jpegTimes: [Double] = []
        for id in jpegIDs {
            jpegTimes.append(Self.measure { _ = att.thumbnail(for: id, edge: 96) })
        }
        let jpegWarmTotal = Self.measure {
            for id in jpegIDs { _ = att.thumbnail(for: id, edge: 96) }
        }
        var pdf96Times: [Double] = []
        for id in pdfIDs {
            pdf96Times.append(Self.measure { _ = att.thumbnail(for: id, edge: 96) })
        }
        var pdf1024JpegTimes: [Double] = []
        for id in pdfIDs {
            pdf1024JpegTimes.append(Self.measure {
                if let img = att.thumbnail(for: id, edge: 1024) {
                    _ = img.jpegData(compressionQuality: 0.8)
                }
            })
        }
        let indexMs = Self.measure { _ = att.index() }

        // Warm NoteStore cache, then save an UNRELATED TaskActivityRecord
        _ = notes.allNotes()
        let warmNotesReadMs = Self.measure { _ = notes.allNotes() }
        let activity = TaskActivityStore(context: ctx)
        activity.record([TaskActivityEntry(kind: .created, taskKey: "local:unrelated", title: "X", projectKeys: [], occurredAt: now)])
        let postUnrelatedSaveReadMs = Self.measure { _ = notes.allNotes() }

        jpegTimes.sort()
        pdf96Times.sort()
        pdf1024JpegTimes.sort()

        return "M7_NOTES_IO | jpeg96x20(coldSum=\(Self.fmt(jpegTimes.reduce(0, +)))ms, p95=\(Self.fmt(Self.percentile(jpegTimes, 0.95)))ms, warmSum=\(Self.fmt(jpegWarmTotal))ms) | pdf96x10(sum=\(Self.fmt(pdf96Times.reduce(0, +)))ms, p95=\(Self.fmt(Self.percentile(pdf96Times, 0.95)))ms) | pdf1024+jpegx10(sum=\(Self.fmt(pdf1024JpegTimes.reduce(0, +)))ms) | attIndex=\(Self.fmt(indexMs))ms | noteCache(warm=\(Self.fmt(warmNotesReadMs))ms vs afterUnrelatedSave=\(Self.fmt(postUnrelatedSaveReadMs))ms)"
        }
    }

    // MARK: M8 - FriendsModel, FinanceModel & TasksEntrySection uncached body reads

    private func benchM8FriendsAndFinanceBodyReads() throws -> String {
        try Self.withTempSQLiteContainer { container, _ in
        let ctx = container.mainContext
        let settings = try AppSettings.current(in: ctx)
        settings.financeEnabled = true
        try ctx.save()
        let calendar = testCalendar()
        let now = testNow()
        let today = PlanDay(date: now, calendar: calendar)

        let friendsStore = FriendsStore(context: ctx, now: { now }, calendar: calendar)
        for i in 0..<100 {
            let circle: FriendCircle = i % 3 == 0 ? .close : (i % 3 == 1 ? .friends : .acquaintances)
            if let f = friendsStore.addFriend(givenName: "Vorname\(i)", familyName: "Nachname\(i)", circle: circle) {
                for c in 0..<6 {
                    friendsStore.logContact(friendID: f.id, day: today.adding(days: -(20 + c * 15 + (i % 10)), calendar: calendar), kind: .met)
                }
            }
        }
        let friendsModel = FriendsModel(store: friendsStore, rhythm: { settings.friendRhythm },
                                        showNotice: { _ in }, locale: Locale(identifier: "de_DE"))

        let financeStore = FinanceStore(context: ctx, now: { now }, calendar: calendar)
        var accountIDs: [UUID] = []
        for i in 0..<10 {
            if let acc = financeStore.addAccount(name: "Konto \(i)", kind: i < 5 ? .checking : .savings) {
                accountIDs.append(acc.id)
                for b in 0..<20 {
                    _ = financeStore.setBalance(accountID: acc.id, day: today.adding(days: -b * 14, calendar: calendar), cents: 150_000 + b * 1000)
                }
            }
        }
        for i in 0..<25 {
            var draft = FinanceRecurringDraft()
            draft.title = "Posten \(i)"
            draft.direction = i < 3 ? .income : .expense
            draft.amountCents = i < 3 ? 250_000 : 12_000
            draft.anchorDayKey = today.dayKey
            _ = financeStore.addRecurring(draft)
        }
        for i in 0..<5 {
            var g = FinanceGoalDraft()
            g.title = "Ziel \(i)"
            g.targetCents = 1_000_000
            g.targetDayKey = today.adding(days: 365, calendar: calendar).dayKey
            g.savedCents = 250_000
            g.accountID = accountIDs.first
            _ = financeStore.addGoal(g)
        }
        try ctx.save()

        let persistedFriends = friendsStore.friends()
        let persistedContacts = persistedFriends.reduce(0) { $0 + friendsStore.contacts(of: $1.id).count }
        let persistedAccounts = financeStore.accounts()
        let persistedBalances = persistedAccounts.reduce(0) { $0 + financeStore.balances(of: $1.id).count }
        let persistedRecurring = financeStore.recurring().count
        let persistedGoals = financeStore.goals().count
        #expect(persistedFriends.count == 100)
        #expect(persistedContacts == 600)
        #expect(persistedAccounts.count == 10)
        #expect(persistedBalances == 200)
        #expect(persistedRecurring == 25)
        #expect(persistedGoals == 5)

        let lock = FinanceLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let financeModel = FinanceModel(store: financeStore, lock: lock, settings: settings, calendar: calendar)

        // Simulate 1 render of TasksEntrySection (PluginHome)
        let pluginRenderMs = Self.measure {
            _ = friendsModel.entrySubtitle
            _ = friendsModel.redCount
            _ = friendsModel.entryValue
            _ = financeModel.entrySubtitle
        }
        // Simulate 1 render of FriendsListPage (3x sections + 20 rowData)
        let friendsPageMs = Self.measure {
            let sec = friendsModel.sections
            let vis = friendsModel.visibleNow
            _ = friendsModel.hiddenNowCount
            for entry in (vis + sec.soon.prefix(17)) { _ = friendsModel.rowData(for: entry) }
        }
        // Simulate 1 render of FinanceOverviewPage
        let financePageMs = Self.measure {
            _ = financeModel.accountLines
            _ = financeModel.accountLines
            _ = financeModel.forecastSnapshot
            _ = financeModel.balancesDay
            _ = financeStore.calculations().count
        }

        return "M8_UNCACHED_STORES | pluginHomeRender=\(Self.fmt(pluginRenderMs))ms | friendsListRender=\(Self.fmt(friendsPageMs))ms | financeOverviewRender=\(Self.fmt(financePageMs))ms [verified: friends=\(persistedFriends.count), contacts=\(persistedContacts), accounts=\(persistedAccounts.count), balances=\(persistedBalances), recurring=\(persistedRecurring), goals=\(persistedGoals)]"
        }
    }

    // MARK: M9 - NotificationScheduler & RoutineNotificationScheduler (EventKit + No-Diff Re-Add)

    private func benchM9NotificationReschedule() async throws -> String {
        try await Self.withTempSQLiteContainerAsync { container, _ in
        let ctx = container.mainContext
        let settings = try AppSettings.current(in: ctx)
        settings.deadlineCalendarIDs = ["deadlines"]
        settings.reminderDefaults = ReminderDefaults(
            timed: [
                .localTask: [.before(amount: 15, unit: .minutes)],
                .event: [.before(amount: 15, unit: .minutes)],
                .timeBlock: [.before(amount: 5, unit: .minutes)],
            ],
            allDay: [
                .localTask: [.at(daysBefore: 0, hour: 9, minute: 0)],
                .event: [.at(daysBefore: 0, hour: 9, minute: 0)],
            ]
        )
        let calendar = testCalendar()
        let now = testNow()
        let today = PlanDay(date: now, calendar: calendar)

        let calStore = FakeCalendarStore()
        for i in 0..<500 {
            let start = now.addingTimeInterval(TimeInterval((i + 1) * 3600 * 3))
            var ev = CalendarEvent(id: "ne-\(i)", externalID: nil, calendarID: i < 15 ? "deadlines" : "work",
                                   title: "Notify Event \(i)", start: start, end: start.addingTimeInterval(3600),
                                   isAllDay: false, url: nil, isBusy: true, version: "1")
            ev.isEditable = i >= 40 // 40 read-only events trigger Tagwerk notifications
            calStore.storedEvents.append(ev)
        }
        let tasks: [TaskItem] = (0..<60).map { i in
            let d = today.adding(days: 1 + (i % 30), calendar: calendar)
            return makeTask("Due Task \(i)", source: .local,
                            due: DueDate(year: d.year, month: d.month, day: d.day, hour: 14, minute: 0))
        }
        let taskList = TaskListModel(providers: [FakeTaskProvider(source: .local, tasks: tasks)], now: { now }, calendar: calendar)
        await taskList.reload()

        let center = FakeNotificationCenter()
        let scheduler = NotificationScheduler(
            center: center, taskList: taskList,
            deadlineEvents: { interval, ids in calStore.events(in: interval, calendarIDs: ids) },
            settings: settings, now: { now }, calendar: calendar,
            eventsWithReminders: { interval in calStore.events(in: interval, calendarIDs: nil) }
        )

        let r0 = calStore.readCount
        let firstMs = await Self.measureAsync { await scheduler.reschedule() }
        let firstReads = calStore.readCount - r0
        let firstAdded = center.added.count

        center.clearAdded()
        let r1 = calStore.readCount
        let secondMs = await Self.measureAsync { await scheduler.reschedule() }
        let secondReads = calStore.readCount - r1
        let secondAdded = center.added.count

        // RoutineNotificationScheduler
        let routineCenter = FakeNotificationCenter()
        let routineStore = RoutineStore(context: ctx)
        routineStore.adoptSuggestion()
        settings.eveningRemindersEnabled = true
        settings.morningReminderEnabled = true
        let routineScheduler = RoutineNotificationScheduler(center: routineCenter, store: routineStore, settings: settings, now: { now })
        await routineScheduler.reschedule()
        let rFirst = routineCenter.addedDated.count + routineCenter.addedRepeating.count
        await routineScheduler.reschedule()
        let rTotalAfterIdenticalSecond = routineCenter.addedDated.count + routineCenter.addedRepeating.count

        return "M9_NOTIFICATIONS | first(ms=\(Self.fmt(firstMs)), ekReads=\(firstReads), added=\(firstAdded)) | identicalSecond(ms=\(Self.fmt(secondMs)), ekReads=\(secondReads), reAdded=\(secondAdded)) | routine(first=\(rFirst), after2nd=\(rTotalAfterIdenticalSecond))"
        }
    }

    // MARK: M10 - CaptureModel Day Switch, DayPlanner N+1, DayPlanSolver & EventProbe

    private func benchM10CaptureDayPlannerEventProbe() async throws -> String {
        try await Self.withTempSQLiteContainerAsync { container, _ in
        let ctx = container.mainContext
        let settings = try AppSettings.current(in: ctx)
        settings.countsForeignNutrition = true
        let calendar = testCalendar()
        let now = testNow()
        let today = PlanDay(date: now, calendar: calendar)

        // 1. CaptureModel reload + navigate to already-prefetched yesterday
        let health = FakeHealthStore()
        health.setGroupAccess(.asked, for: .activeEnergy)
        health.setGroupAccess(.asked, for: .foreignNutrition)
        health.setGroupAccess(.asked, for: .body)
        let intake = IntakeStore(context: ctx)
        let budgets = DayBudgets(intake: intake, goals: GoalStore(context: ctx, settings: settings, calendar: calendar),
                                 dayHealth: DayHealthStore(context: ctx, now: { now }),
                                 health: health, settings: settings, calendar: calendar, now: { now })
        let capture = CaptureModel(store: intake, mirror: HealthMirror(store: intake, health: health, now: { now }),
                                   health: health, settings: settings, budgets: budgets, calendar: calendar,
                                   now: { now }, waitsForHealth: true, waitsForPrefetch: true)
        await capture.reload()
        let readsAfterInit = (foreign: health.foreignReads.count, steps: health.stepsReads.count,
                              energy: health.activeEnergyReads.count, nutrition: health.nutritionReads.count)
        await capture.go(to: today.adding(days: -1, calendar: calendar))
        let readsAfterSwipe = (
            foreign: health.foreignReads.count - readsAfterInit.foreign,
            steps: health.stepsReads.count - readsAfterInit.steps,
            energy: health.activeEnergyReads.count - readsAfterInit.energy,
            nutrition: health.nutritionReads.count - readsAfterInit.nutrition
        )

        // 2. TaskLoadStore N+1 (150 tasks) vs bulk all()
        let taskLoads = TaskLoadStore(context: ctx)
        let ids = (0..<150).map { TaskID(source: .local, rawValue: "load-\($0)") }
        for (idx, id) in ids.enumerated() {
            taskLoads.setManual(idx % 3 == 0 ? .high : .medium, for: id, at: now)
        }
        let loadN1Ms = Self.measure {
            var count = 0
            for id in ids { if taskLoads.stored(for: id) != nil { count += 1 } }
            _ = count
        }
        let loadBulkMs = Self.measure {
            let map = taskLoads.all()
            var count = 0
            for id in ids { if map[id] != nil { count += 1 } }
            _ = count
        }

        // 3. DayPlanSolver with k=7 (exhaustive 7!) and k=12 (improvement search)
        func runSolver(k: Int) -> Double {
            let planTasks: [PlanInputTask] = (0..<k).map { i in
                let d = today.adding(days: i % 4, calendar: calendar)
                return PlanInputTask(
                    id: "local:s-\(i)", source: .local, title: "Solver \(i)",
                    due: DueDate(year: d.year, month: d.month, day: d.day),
                    priority: i < 2 ? .p1 : .p2, minutes: 30 + (i % 3) * 15,
                    important: i < 2, plannedDay: today, anchor: nil
                )
            }
            let dayInput = PlanInputDay(
                day: today, hours: WorkHours(startMinutes: 540, endMinutes: 1080),
                lunch: 720..<780, events: [], linkedEventIDs: [], deadlineCalendarIDs: [],
                blocks: [], untimedPlannedMinutes: 0, bufferMinutes: 10, calendar: calendar,
                countedTaskMinutes: [:], deadlineEventIDs: [], travel: []
            )
            let loads = Dictionary(uniqueKeysWithValues: planTasks.enumerated().map { idx, t in
                (t.id, idx % 2 == 0 ? CognitiveLoad.high : CognitiveLoad.medium)
            })
            let request = DayPlanRequest(
                input: PlanInput(scope: .day, days: [dayInput], tasks: planTasks, today: today,
                                 nowMinutes: 540, timeZoneID: calendar.timeZone.identifier, defaultTaskMinutes: 30),
                loads: LoadContext(taskLoads: loads),
                rules: .standard
            )
            return Self.measure { _ = planDay(request) }
        }
        let solver7Ms = runSolver(k: 7)
        let solver12Ms = runSolver(k: 12)

        // 4. EventProbe recompute + alternative search
        let harness = try ProbeHarness(tasks: (0..<40).map { i in
            ProbeHarness.task("Probe Task \(i)", due: DueDate(year: 2026, month: 11, day: 19 + (i % 5)), priority: .p2, estimate: 60)
        })
        for d in 18...25 {
            harness.store("busy-\(d)-1", from: harness.at(d, 9), minutes: 120)
            harness.store("busy-\(d)-2", from: harness.at(d, 14), minutes: 120)
        }
        let probePlanning = await harness.makeModel()
        let probeReads0 = harness.calendarStore.readCount
        let probeModel = EventProbeModel(planning: probePlanning, draft: harness.draft("Zahnarzt", from: harness.at(19, 10)),
                                         calendarAccess: { .fullAccess }, pause: { _ in })
        let probeMs = await Self.measureAsync {
            await probeModel.recompute()
            await probeModel.settle()
        }
        let probeReads = harness.calendarStore.readCount - probeReads0

        return "M10_MISC | captureInit(f=\(readsAfterInit.foreign),s=\(readsAfterInit.steps),e=\(readsAfterInit.energy),n=\(readsAfterInit.nutrition)) captureSwipe(f=\(readsAfterSwipe.foreign),s=\(readsAfterSwipe.steps),e=\(readsAfterSwipe.energy),n=\(readsAfterSwipe.nutrition)) | taskLoad150(N+1=\(Self.fmt(loadN1Ms))ms vs bulk=\(Self.fmt(loadBulkMs))ms) | solver(k7=\(Self.fmt(solver7Ms))ms, k12=\(Self.fmt(solver12Ms))ms) | eventProbe(ms=\(Self.fmt(probeMs)), ekReads=\(probeReads))"
        }
    }
}
