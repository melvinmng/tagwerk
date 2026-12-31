import Foundation
import TagwerkCore

/// What the App Intents may do (phase 4 design §8). Registered once per process with `AppDependencyManager`;
/// uses the app's single model container. Never calls an AI feature and never fetches anything from the network.
@MainActor
final class IntentServices {
    static let defaultWaterMilliliters = 250
    static let waterRange = 50...2000

    private let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    /// Records water now (not on the day the tab shows), mirrors it to Health and updates the widget.
    /// The reply names no daily total: Siri may speak it on a locked device.
    func logWater(milliliters: Int?) async -> LocalizedStringResource {
        await logWater(milliliters: milliliters, entryID: UUID(), at: nil)
    }

    /// Watch actions keep their original time and entry ID across delayed delivery. Siri uses the time after reload.
    func logWater(milliliters: Int?, entryID: UUID, at date: Date?) async -> LocalizedStringResource {
        let amount = min(max(milliliters ?? Self.defaultWaterMilliliters, Self.waterRange.lowerBound), Self.waterRange.upperBound)
        let capture = environment.capture
        await capture.reload()
        await capture.addWater(amount, at: date ?? .now, offersUndo: false, entryID: entryID)
        await capture.waitForHealth()
        environment.writeSnapshot()
        markTipDone(\.siriTipWaterDone)
        // Plain digits (no grouping), as before: "2000 ml".
        let amountText = String(amount)
        return "\(amountText) ml Wasser erfasst."
    }

    /// "Fokus starten / beenden": a free session without task or block, also from the background. The reply names no
    /// task, so it may be spoken on a locked device.
    func setFocus(_ on: Bool) async -> LocalizedStringResource {
        let changed = await environment.focus.setRunning(on)
        switch (on, changed) {
        case (true, true): return "Fokus gestartet."
        case (true, false): return "Der Fokus läuft schon."
        case (false, true): return "Fokus beendet."
        case (false, false): return "Es läuft gerade kein Fokus."
        }
    }

    /// "Notiz diktieren": only navigates, like the `tagwerk://notes/dictate` link; the recording starts in the app.
    func openDictation() {
        environment.router.open(.notesDictate)
    }

    /// iOS supplies independent notification and profile choices, and their defaults when the Focus ends.
    func applyFocusFilter(silence: Bool, profileID: UUID?) async throws {
        // Commit before suspending. A storage error must not prevent the notification filter from ending.
        let result = Result { try environment.focus.profiles.select(.focusFilter(profileID)) }
        if silence || environment.settings.focusQuietSince != nil { await setFocusQuiet(active: silence) }
        try result.get()
    }

    func setFocusQuiet(active: Bool, now: Date = .now) async {
        let settings = environment.settings
        settings.focusQuietState = FocusQuiet.applying(active: active, now: now, to: settings.focusQuietState,
                                                       quietHours: settings.quietHours, calendar: environment.planning.calendar)
        try? environment.modelContainer.mainContext.save()
        // A cold start in the background has loaded nothing; sources that are not loaded keep their old requests.
        if settings.setupCompleted { await environment.loadTasksInBackground() }
        await environment.notifications.reschedule()
    }

    /// The habits active today, for the shortcut's choice of habit.
    func activeHabits() -> [Habit] {
        let habits = environment.habits
        habits.refreshLocal()
        return habits.habits.filter { HabitRules.isActive($0, on: habits.today, today: habits.today) }
    }

    /// "Gewohnheit abhaken": today's manual check, also for a habit with an automatic source; writes the snapshot.
    /// The reply names neither streak nor rate, so it may be spoken on a locked device.
    func checkHabit(id: UUID) async -> LocalizedStringResource {
        let habits = environment.habits
        // Best effort: Health may be unreadable here; the counter then keeps its last value (see `AppEnvironment`).
        // Keeps the day the tab shows; the check below is always for today.
        await habits.reload()
        guard let habit = habits.habits.first(where: { $0.id == id }),
              HabitRules.isActive(habit, on: habits.today, today: habits.today) else {
            return "Diese Gewohnheit gibt es nicht mehr."
        }
        let changed = await habits.checkToday(id)
        environment.writeSnapshot()
        let name = habit.name
        return changed ? "\(name) ist für heute abgehakt." : "\(name) war heute schon abgehakt."
    }

    /// The friends for the action "Freund gesehen", by name. The picker suggests the people who are not paused; a saved shortcut
    /// resolves its person among everybody, so it keeps working after the person was paused.
    func friendEntities(includePaused: Bool) -> [FriendEntity] {
        environment.friendsStore.friends()
            .filter { includePaused || !$0.isPaused }
            .sorted { $0.sortName.localizedStandardCompare($1.sortName) == .orderedAscending }
            .map { FriendEntity(id: $0.id, name: $0.displayName) }
    }

    /// "Freund gesehen": writes an entry for today (source Siri) and answers with the name. The answer never names a date or a
    /// lamp, and a person who is gone is told so politely. A second action of the same kind on the same day writes nothing.
    func logFriendContact(id: UUID, kind: FriendContactKind) -> LocalizedStringResource {
        let store = environment.friendsStore
        guard let friend = store.friend(id) else { return "Diese Person gibt es nicht mehr." }
        let name = friend.displayName
        guard store.logContact(friendID: id, day: store.today, kind: kind, source: .siri) != nil else {
            return "Bei \(name) steht heute schon ein solcher Eintrag."
        }
        switch kind {
        case .met: return "Treffen mit \(name) für heute festgehalten."
        case .called: return "Telefonat mit \(name) für heute festgehalten."
        case .wrote: return "Nachricht an \(name) für heute festgehalten."
        }
    }

    struct Overview {
        var text: String
        var entries: [SnapshotEntry]
    }

    /// "Was steht heute an?" from the snapshot: counts and the next entries, never nutrition.
    func todayOverview(now: Date = .now) -> Overview {
        if environment.settings.setupCompleted, environment.taskList.allSourcesSettled {
            environment.writeSnapshot(now: now)
        }
        let calendar = environment.planning.calendar
        guard let snapshot = environment.snapshotWriter.current(), !snapshot.isStale(at: now, calendar: calendar) else {
            return Overview(text: String(localized: "Öffne Tagwerk, um den Plan zu laden."), entries: [])
        }
        let upcoming = snapshot.upcoming(at: now, calendar: calendar, limit: 3)
        return Overview(text: snapshot.overviewText(at: now, calendar: calendar), entries: upcoming.isTomorrow ? [] : upcoming.entries)
    }

    /// "Auf die Einkaufsliste": splits the spoken text into items and adds them without duplicates.
    /// Needs only reminders, the settings and the categories: no loaded task list, no network, no AI feature.
    /// The reply names only what was just said, so it may be spoken on a locked device.
    func addToShopping(text: String) async -> LocalizedStringResource {
        let shopping = environment.shopping
        await shopping.reload()
        switch shopping.state {
        case .accessDenied: return "Tagwerk hat keinen Zugriff auf Erinnerungen."
        case .noList, .listMissing: return "Wähle zuerst in Tagwerk unter Einstellungen › Einkaufsliste eine Liste."
        case .ready: break
        }
        let items = ShoppingInputParser.parse(text)
        guard !items.isEmpty else { return "Ich habe keinen Artikel verstanden." }
        // The list was just loaded above.
        let report = await shopping.add(items, reloadFirst: false)
        return LocalizedStringResource(stringLiteral: Self.shoppingReply(report))
    }

    /// "Füge Milch zur Einkaufsliste hinzu": adds the chosen article through the same path as the text shortcut.
    /// A free-typed name may still hold a quantity or several items; it is split like spoken text.
    func addToShopping(article: ShoppingArticleEntity) async -> LocalizedStringResource {
        markTipDone(\.siriTipShoppingDone)
        return await addToShopping(text: article.name)
    }

    /// The shortcut ran once, so its tip card (#188 SI3) is not shown again.
    private func markTipDone(_ flag: ReferenceWritableKeyPath<AppSettings, Bool>) {
        let settings = environment.settings
        guard !settings[keyPath: flag] else { return }
        settings[keyPath: flag] = true
        try? environment.modelContainer.mainContext.save()
    }

    /// The article names Siri can speak, see `ShoppingSuggestions`: own names (open and completed) first,
    /// then common terms from the offline dictionary in the app language. Reads Reminders only; with no list
    /// or access only the common terms remain.
    func shoppingArticleNames(preferEnglish: Bool = IntentServices.prefersEnglish) async -> [String] {
        let history = await environment.shopping.history()
        return ShoppingSuggestions.articles(history: history, commonTerms: ShoppingSuggestions.commonTerms(preferEnglish: preferEnglish))
    }

    /// Names that match a typed or spoken text. A text that matches no suggestion but holds an article resolves
    /// to itself, so a spoken answer to "Was soll auf die Liste?" always works; blank text resolves to nothing.
    func shoppingArticleNames(matching text: String, preferEnglish: Bool = IntentServices.prefersEnglish) async -> [String] {
        let matches = ShoppingSuggestions.matching(text, in: await shoppingArticleNames(preferEnglish: preferEnglish))
        guard matches.isEmpty else { return matches }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ShoppingInputParser.parse(trimmed).isEmpty else { return [] }
        return [trimmed]
    }

    /// Whether the app currently runs in English; decides which common terms come first.
    static var prefersEnglish: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true }

    /// One sentence per group; reopened items count as added.
    static func shoppingReply(_ report: ShoppingModel.AddReport) -> String {
        var sentences: [String] = []
        let added = report.added + report.reopened
        if added.count > 5 {
            sentences.append(String(localized: "\(added.count) hinzugefügt") + ".")
        } else if !added.isEmpty {
            sentences.append(String(localized: "\(added.count) Artikel hinzugefügt:") + " " + added.joined(separator: ", ") + ".")
        }
        sentences.append(contentsOf: report.quantityChanges.map { $0.feedback + "." })
        let unchanged = report.unchanged
        if unchanged.count > 5 {
            sentences.append(String(localized: "Schon auf der Liste: \(unchanged.count)") + ".")
        } else if unchanged.count == 1 {
            sentences.append(String(localized: "\(unchanged[0]) steht schon auf der Liste."))
        } else if !unchanged.isEmpty {
            sentences.append(String(localized: "\(unchanged.joined(separator: ", ")) stehen schon auf der Liste."))
        }
        if !report.failed.isEmpty {
            let reason = report.errorMessage.map { " " + $0 } ?? ""
            let failures = report.failed.count > 5 ? String(report.failed.count) : report.failed.joined(separator: ", ")
            sentences.append(String(localized: "Das hat nicht geklappt: \(failures)") + "." + reason)
        }
        return sentences.joined(separator: " ")
    }

    /// "Einkaufsliste zeigen": only navigates, like the `tagwerk://shopping` link.
    func openShopping() {
        environment.router.open(.shopping)
    }

    /// Opens the meal sheet with the text prefilled; estimating still needs a tap in the sheet (and consent).
    func openMeal(text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        environment.router.open(.captureMeal, prefill: .meal(text: trimmed?.isEmpty == false ? trimmed : nil))
    }

    /// Opens the workout sheet prefilled; the overlap warning needs Health, so nothing is saved without the sheet.
    func openWorkout(activity: WorkoutActivity?, minutes: Int?) {
        environment.router.open(.captureWorkout, prefill: .workout(activity: activity, minutes: minutes.map { min(max($0, 1), 600) }))
    }
}
