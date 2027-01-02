import SwiftUI
import TagwerkCore

/// Water balance and own entries of the displayed day.
struct DrinkSheet: View {
    let model: CaptureModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var amount = 250
    @State private var time = Date()
    @State private var editing: DrinkValue?
    @State private var detent: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        balanceSummary
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: "drop.fill").font(.title2)
                                .foregroundStyle(.tint).frame(width: 44, height: 44)
                                .background(Color.blue.opacity(0.12), in: Circle()).accessibilityHidden(true)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.blue.opacity(0.09))
                    ValueStepper("Andere Menge", value: $amount, in: DrinkPresets.range, unit: "ml", buttonStep: 50) { "\($0) ml" }
                    DatePicker("Zeit", selection: $time, displayedComponents: .hourAndMinute)
                    Button {
                        let amount = amount
                        let date = dateOnDay(time)
                        Task { await model.addWater(amount, at: date) }
                        dismiss()
                    } label: {
                        Text("\(amount) ml hinzufügen")
                            .fontWeight(.semibold)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .primaryFormAction()
                } footer: {
                    Text("Die Knöpfe im Tab erfassen sofort. Getränke mit Kalorien trägst du unter „Essen“ ein.")
                        .foregroundStyle(.secondaryText)
                }
                if !model.drinks.isEmpty {
                    Section {
                        ForEach(model.drinks) { drink in
                            drinkRow(drink)
                                .groupedListRow()
                        }
                    } header: {
                        Text("Eigene Einträge · \(IntakeFormat.liters(model.intake.waterMilliliters))")
                            .foregroundStyle(.secondaryText)
                    } footer: {
                        Text("Wische einen Eintrag nach links, um ihn zu löschen.").foregroundStyle(.secondaryText)
                    }
                }
            }
            .navigationTitle("Trinken")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.done) { dismiss() } }
            }
            .onAppear { time = model.entryDate }
            .sheet(item: $editing) { drink in
                DrinkEditSheet(drink: drink, calendar: model.calendar, now: model.currentDate,
                               onSave: model.updateDrink)
            }
        }
        // The tab's undo capsule is hidden behind this sheet.
        .undoCapsuleHost(.sheet)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large], selection: $detent)
        .presentationBackground(Color(.systemGroupedBackground))
    }

    private var balanceSummary: some View {
        let balance = DrinkBalance(figures: model.figures, adding: amount)
        let current = IntakeFormat.liters(balance.currentMilliliters)
        let goal = IntakeFormat.liters(balance.goalMilliliters)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Bisher \(current) von \(goal)")
                .font(.subheadline).foregroundStyle(.secondaryText)
            if let health = balance.countedHealthMilliliters {
                Text("Davon \(IntakeFormat.grouped(health)) ml aus Health")
                    .font(.footnote).foregroundStyle(.secondaryText)
            }
            Text("\(IntakeFormat.liters(balance.projectedMilliliters)) danach")
                .font(.title2.bold())
            Group {
                switch balance.goalStatus {
                case .remaining(let milliliters):
                    Text("Noch \(IntakeFormat.grouped(milliliters)) ml bis zum Tagesziel")
                case .reached:
                    Text("Trinkziel erreicht")
                case .exceeded:
                    Text("Trinkziel übertroffen")
                }
            }
            .font(.subheadline).foregroundStyle(.secondaryText)
        }
        .monospacedDigit()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.Capture.drinkBalance)
    }

    private func drinkRow(_ drink: DrinkValue) -> some View {
        let time = CaptureText.time(drink.date, calendar: model.calendar)
        return AdaptiveValueRow {
            Button { editing = drink } label: {
                AdaptiveValueRow {
                    Text(time)
                } value: {
                    Text("\(drink.milliliters) ml").monospacedDigit().foregroundStyle(.secondaryText)
                }
                .minimumTapTarget()
            }
            .buttonStyle(.borderless)
            .tint(.primary)
        } value: {
            Button {
                Task { await model.repeatDrink(drink) }
            } label: {
                Text("Noch einmal")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .minimumTapTarget()
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Noch einmal \(drink.milliliters) ml von \(time) erfassen")
        }
        .swipeActions {
            Button(role: .destructive) { Task { await model.delete(drink.id) } } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
    }

    /// The chosen clock time on the shown day.
    private func dateOnDay(_ time: Date) -> Date {
        let calendar = model.calendar
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: model.day.startDate(in: calendar))
            ?? model.day.date(wallMinutes: hour * 60 + minute, calendar: calendar)
    }
}

struct DrinkBalance {
    enum GoalStatus: Equatable {
        case remaining(Int)
        case reached
        case exceeded
    }

    let currentMilliliters: Int
    let goalMilliliters: Int
    let projectedMilliliters: Int
    let countedHealthMilliliters: Int?

    init(figures: DayFigures, adding milliliters: Int) {
        currentMilliliters = figures.totals.waterMilliliters
        goalMilliliters = figures.plan.waterMilliliters
        projectedMilliliters = currentMilliliters + milliliters
        let fromHealth = currentMilliliters - figures.totals.own.waterMilliliters
        countedHealthMilliliters = fromHealth > 0 ? fromHealth : nil
    }

    var goalStatus: GoalStatus {
        if projectedMilliliters < goalMilliliters { return .remaining(goalMilliliters - projectedMilliliters) }
        return projectedMilliliters == goalMilliliters ? .reached : .exceeded
    }
}

struct DrinkEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var original: DrinkValue
    @State private var draft: DrinkValue
    @State private var saving = false
    @State private var showsConflict = false
    @State private var showsFailure = false
    private let calendar: Calendar
    private let latest: Date
    private let onSave: @MainActor (DrinkValue, DrinkValue) async -> IntakeStore.DrinkEditResult

    init(drink: DrinkValue, calendar: Calendar, now: Date,
         onSave: @escaping @MainActor (DrinkValue, DrinkValue) async -> IntakeStore.DrinkEditResult) {
        _original = State(initialValue: drink)
        _draft = State(initialValue: drink)
        self.calendar = calendar
        self.onSave = onSave
        // Keep the entire last selectable day available for time edits, even for an existing future entry.
        let lastDay = max(now, drink.date)
        let lastSecond = calendar.dateInterval(of: .day, for: lastDay)?.end.addingTimeInterval(-1) ?? lastDay
        latest = max(lastDay, lastSecond)
    }

    var body: some View {
        NavigationStack {
            Form {
                ValueStepper("Menge", value: $draft.milliliters, in: DrinkPresets.range, unit: "ml", buttonStep: 50) { "\($0) ml" }
                FormDateTimePicker(title: "Datum und Uhrzeit", selection: $draft.date, latest: latest,
                                   identifier: AccessibilityID.Capture.drinkDate)
                    .datePickerStyle(.compact)
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
            }
            .navigationTitle("Wasser")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        guard !saving else { return }
                        saving = true
                        Task {
                            switch await onSave(draft, original) {
                            case .saved, .unchanged: dismiss()
                            case .conflict:
                                saving = false
                                showsConflict = true
                            case .failed:
                                saving = false
                                showsFailure = true
                            }
                        }
                    }
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .alert("Getränk nicht gesichert", isPresented: $showsConflict) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Das Getränk wurde inzwischen geändert oder gelöscht. Dein Entwurf bleibt offen. Öffne das Getränk erneut, falls es noch vorhanden ist.")
            }
            .alert("Getränk nicht gesichert", isPresented: $showsFailure) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Speichern fehlgeschlagen. Bitte erneut versuchen.")
            }
        }
        .formSheetPresentation()
    }
}
