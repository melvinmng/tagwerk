import AIKit
import Foundation
import Observation
import HealthBridge
import RemindersKit
import SwiftData
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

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

    @Test func measureSyntheticWorkloads() async throws {
        print("TWPERF \(try benchM4ColdStartComponents())")
        print("TWPERF \(try await benchM1PlanningReload())")
        print("TWPERF \(try await benchM2SearchCorpus())")
        print("TWPERF \(benchM3ChatStreamingMarkdown())")
        await benchFakeStream()
        print("TWPERF \(try benchM8FriendsAndFinanceBodyReads())")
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
        model.text = "P"
        await model.settle()

        let queries = ["Pr", "Pro", "Proj", "Proje", "Projek", "Projekt", "Projekt ", "Projekt 1"]
        var timesOpen: [Double] = []
        for q in queries {
            let elapsed = await Self.measureAsync { model.text = q; await model.settle() }
            timesOpen.append(elapsed)
        }
        model.includeCompleted = true
        await model.settle()
        var timesWithCompleted: [Double] = []
        for q in queries {
            let elapsed = await Self.measureAsync { model.text = q; await model.settle() }
            timesWithCompleted.append(elapsed)
        }
        timesOpen.sort()
        timesWithCompleted.sort()

        var burstCallbacks = 0.0
        let burstToLatest = await Self.measureAsync {
            burstCallbacks = Self.measure { for q in queries { model.text = q } }
            await model.settle()
        }
        #expect(!model.results.sections.isEmpty)
        print("TWPERF M2_BURST callbacks8=\(Self.fmt(burstCallbacks))ms settled=\(Self.fmt(burstToLatest))ms sections=\(model.results.sections.count)")
        model.close()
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

        let records = (0..<300).map { offset in
            ReminderRecord(id: "rem-\(offset)", title: "Test", notes: nil, due: nil, ekPriority: 0,
                           isCompleted: offset % 2 == 0, listID: "test", lastModified: now,
                           completedAt: offset % 2 == 0 ? now : nil)
        }
        let reminders = InMemoryReminderStore(lists: [ListInfo(id: "test", title: "Test", colorHex: nil, kind: .local)],
                                               records: records, defaultList: "test", now: { now })
        let provider = RemindersTaskProvider(store: reminders, estimates: estimateStore, selectedListIDs: { nil })
        let interval = DateInterval(start: now.addingTimeInterval(-15), duration: 30)
        var estimated: [Int] = []
        let actualMs = try await Self.measureAsync {
            let open = try await provider.openTasks()
            let done = await provider.completedTasks(in: interval)
            estimated = (open + done.map(\.item)).compactMap(\.estimateMinutes)
        }
        #expect(estimated.count == 300 && estimated.reduce(0, +) == 13_500)
        print("TWPERF M2_PROVIDER openAndCompleted300Ms=\(Self.fmt(actualMs)) estimates=\(estimated.count)")

        return "M2_SEARCH | notePlainText300=\(Self.fmt(plainTextMs))ms | prepEvents1000=\(Self.fmt(prepEventsMs))ms | keystrokeOpen(p50=\(Self.fmt(Self.percentile(timesOpen, 0.5)))ms, p95=\(Self.fmt(Self.percentile(timesOpen, 0.95)))ms, sum8=\(Self.fmt(timesOpen.reduce(0, +)))ms) | keystrokeWithComp(p50=\(Self.fmt(Self.percentile(timesWithCompleted, 0.5)))ms, p95=\(Self.fmt(Self.percentile(timesWithCompleted, 0.95)))ms) | estimates300(N+1=\(Self.fmt(nPlus1Ms))ms vs bulk=\(Self.fmt(bulkMs))ms)"
        }
    }

    private struct SampleResponder: ResponseStreaming {
        let chunks: [String]
        func respond(model: String, instructions: String, input: [InputItem], tools: [ToolDefinition],
                     jsonSchema: (name: String, schema: Data)?) -> AsyncThrowingStream<StreamEvent, Error> {
            AsyncThrowingStream { stream in
                Task {
                    for chunk in chunks {
                        stream.yield(.textDelta(chunk))
                        try? await Task.sleep(for: .milliseconds(3))
                    }
                    stream.yield(.completed(usage: nil))
                    stream.finish()
                }
            }
        }
    }

    @MainActor private final class NoTools: ToolHandler {
        var definitions: [ToolDefinition] { [] }
        func kind(of name: String) -> ToolKind { .read }
        func run(_ call: ToolCall) async -> String { "" }
    }

    @MainActor private final class StreamProbe {
        let conversation: Conversation
        var previews = 0
        var lastSize = 0
        var parsedBlocks = 0
        var prefixParseMs = 0.0
        init(_ value: Conversation) { conversation = value }
        func observe() {
            withObservationTracking {
                let preview = conversation.streamingText
                let size = preview.utf8.count
                if size > 0 && size != lastSize {
                    previews += 1
                    prefixParseMs += PerformanceAuditBenchmarks.measure {
                        parsedBlocks += ChatMarkdown.blocks(preview).count
                    }
                }
                lastSize = size
            } onChange: { [weak self] in
                Task { @MainActor in self?.observe() }
            }
        }
    }

    private func benchFakeStream() async {
        let full = Self.syntheticMarkdownDocument(sections: 6)
        let characters = Array(full)
        let step = max(1, characters.count / 400)
        let chunks = stride(from: 0, to: characters.count, by: step).map {
            String(characters[$0..<min($0 + step, characters.count)])
        }
        let chat = Conversation(responder: SampleResponder(chunks: chunks), tools: NoTools(),
                                model: { "test" }, instructions: { "" })
        let observer = StreamProbe(chat)
        observer.observe()
        let elapsed = await Self.measureAsync { await chat.send("Synthetic input") }
        #expect(chat.history == [.user("Synthetic input"), .assistant(full)])
        #expect(chat.streamingText.isEmpty && chat.state == .idle)
        #expect(observer.previews > 0 && observer.parsedBlocks > 0)
        print("TWPERF M3_FAKE chunks=\(chunks.count) visiblePrefixes=\(observer.previews) prefixParseMs=\(Self.fmt(observer.prefixParseMs)) durationMs=\(Self.fmt(elapsed)) finalBytes=\(full.utf8.count) exact=true")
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
                    intake.addWorkout(WorkoutValue(id: UUID().uuidString, activity: .running, start: dayDate, minutes: 40, kilocalories: 350, sourceName: "Tagwerk", isOwn: true))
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
    // MARK: M8 - FriendsModel, FinanceModel & TasksEntrySection uncached body reads

    private func benchM8FriendsAndFinanceBodyReads() throws -> String {
        try Self.withTempSQLiteContainer { container, _ in
        let ctx = container.mainContext
        let settings = try AppSettings.current(in: ctx)
        settings.financeEnabled = true
        settings.financeLockEnabled = false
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

        @MainActor func exercise() -> String {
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

        return "M8_STORES | pluginHomeRender=\(Self.fmt(pluginRenderMs))ms | friendsListRender=\(Self.fmt(friendsPageMs))ms | financeOverviewRender=\(Self.fmt(financePageMs))ms [verified: friends=\(persistedFriends.count), contacts=\(persistedContacts), accounts=\(persistedAccounts.count), balances=\(persistedBalances), recurring=\(persistedRecurring), goals=\(persistedGoals)]"
        }
        print("TWPERF cold \(exercise())")
        print("TWPERF warm1 \(exercise())")
        print("TWPERF warm2 \(exercise())")
        let last = "warm3 \(exercise())"
        settings.financeLockEnabled = true
        try ctx.save()
        #expect(lock.isConcealed)
        let concealed = Self.measure { _ = financeModel.entrySubtitle }
        print("TWPERF M8_CONCEALED pluginMs=\(Self.fmt(concealed))")
        return last
        }
    }
}
