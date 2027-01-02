import Combine
import SwiftUI
import UIKit
import TagwerkCore

struct DecisionHistory: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @State private var cards: [DecisionCard] = []
    @State private var loaded = false
    @State private var failed = false
    @State private var now = UITestMode.now()
    let create: () -> Void
    let open: (DecisionCard) -> Void
    let setProtection: @MainActor @Sendable (Bool) -> Void

    private var calendar: Calendar { environment.planning.calendar }
    private var due: [DecisionCard] {
        let today = PlanDay(date: now, calendar: calendar)
        return cards.filter { $0.isDue(on: today) }
            .sorted { $0.reviewDay < $1.reviewDay }
    }

    var body: some View {
        List {
            Section {
                if loaded && !failed && cards.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Wie gut schätzt du Folgen ein?").font(.headline)
                        Text("Halte fest, was du wählst und warum. Prüfe später, ob deine Erwartung eingetroffen ist.")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: create) {
                    FormActionLabel("Neue Entscheidung", systemImage: "plus")
                }
                .disabled(failed)
                .accessibilityIdentifier("decision.create")
                if loaded && !failed && cards.isEmpty {
                    DisclosureGroup {
                        example("Rad oder Bus?", "Ich nehme das Rad. Morgens steht der Bus oft im Stau.")
                        example("Meine Prognose", "Mit 70 % Wahrscheinlichkeit bin ich diese Woche an mindestens vier von fünf Tagen vor 8 Uhr da.")
                        example("Rückblick am Freitag", "Nur dreimal. Bei Regen brauche ich mehr Zeit. Dann fahre ich früher los.")
                    } label: {
                        Text("Beispiel · Arbeitsweg").fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("decision.example")
                }
                protection
            } footer: {
                Text("Bei aktiviertem iCloud-Abgleich werden auch gesperrte Entscheidungen und Prüfungen privat synchronisiert. Lokale Sicherungen enthalten sie nur mit Backup-Passwort.")
                    .accessibilityIdentifier("decision.storage")
            }
            if failed {
                Section {
                    Text("Entscheidungen konnten nicht geladen werden.")
                    Button("Erneut versuchen", action: reload)
                }
            } else if !cards.isEmpty {
                if !due.isEmpty {
                    Section("Fällige Wiedervorlagen") {
                        ForEach(due) { card in row(card, due: true).groupedListRow() }
                    }
                }
                Section("Chronik") {
                    ForEach(cards) { card in row(card, due: false).groupedListRow() }
                }
                calibration
            }
            notificationSettings
        }
        .onAppear(perform: reload)
        .onChange(of: environment.decisionLock.externalRevision) { reload() }
        .onChange(of: environment.decisions.revision) { _, _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in now = UITestMode.now() }
    }

    private func example(_ title: LocalizedStringResource, _ detail: LocalizedStringResource) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(detail)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var notificationSettings: some View {
        @Bindable var settings = environment.settings
        let notifications = environment.notifications
        return Section {
            Toggle(isOn: $settings.decisionReviewNotifications) {
                Text("An Wiedervorlagen erinnern").fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("decision.notifications")
            if settings.decisionReviewNotifications, notifications.authorization != .authorized {
                Text("Mitteilungen sind für Tagwerk nicht erlaubt.")
                let canRequest = notifications.authorization == .notDetermined
                WrappingActionButton(title: canRequest ? String(localized: "Mitteilungen erlauben")
                                                      : String(localized: "Mitteilungen in den Einstellungen")) {
                    if canRequest {
                        Task { await notifications.requestAuthorization() }
                    } else if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        openURL(url)
                    }
                }
                .frame(minHeight: 44, alignment: .leading)
            }
        } footer: {
            Text("Am Prüftag um 9 Uhr, höchstens einmal täglich. Auch bei Geräteschutz erscheint ein Hinweis ohne Karteninhalt. Ruhezeiten und Fokus gelten.")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondaryText)
        }
    }

    private var protection: some View {
        let lock = environment.decisionLock
        return Toggle(isOn: Binding(get: { lock.enabled }, set: setProtection)) {
            Text("Mit Gerätecode oder Biometrie schützen").fixedSize(horizontal: false, vertical: true)
        }
        .disabled(lock.checking)
        .accessibilityIdentifier("decision.protection")
    }

    private func row(_ card: DecisionCard, due: Bool) -> some View {
        Button { open(card) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: card.question).font(.headline).fixedSize(horizontal: false, vertical: true)
                if !due {
                    Text(card.createdAt, style: .date).font(.subheadline).foregroundStyle(.secondaryText)
                }
                if card.review != nil {
                    Label("Geprüft", systemImage: "checkmark.circle")
                } else {
                    let date = card.reviewDay.startDate(in: calendar).formatted(date: .abbreviated, time: .omitted)
                    Text("Wiedervorlage am \(date)")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(due ? "decision.due" : "decision.history")
    }

    private var calibration: some View {
        let observations = cards.compactMap(\.observation)
        let bins = DecisionCalibration.bins(for: observations)
        return Section {
            if bins.isEmpty {
                Text("Ab \(DecisionCalibration.minimumReviews) abgeschlossenen Prüfungen siehst du hier deine Kalibrierung.")
            } else {
                ForEach(bins, id: \.range.lowerBound) { bin in
                    VStack(alignment: .leading, spacing: 6) {
                        let lower = (Double(bin.range.lowerBound) / 100).formatted(.percent)
                        let upper = (Double(bin.range.upperBound) / 100).formatted(.percent)
                        Text(verbatim: lower + "–" + upper).font(.headline)
                        Text("Treffer: \(bin.hits) von \(bin.count)")
                        let expected = (bin.meanConfidence / 100).formatted(.percent.precision(.fractionLength(0...1)))
                        let observed = (bin.observedPercent / 100).formatted(.percent.precision(.fractionLength(0...1)))
                        Text("Im Mittel erwartet: \(expected)")
                        Text("Beobachtet: \(observed)")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text("Kalibrierung")
        } footer: {
            if !bins.isEmpty { Text("Bei wenigen Fällen pro Bereich schwanken die Anteile stark.") }
        }
    }

    private func reload() {
        now = UITestMode.now()
        do {
            cards = try environment.decisions.cards()
            failed = false
            loaded = true
        } catch {
            cards = []
            failed = true
        }
    }
}
