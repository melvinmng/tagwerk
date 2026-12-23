import SwiftUI
import TagwerkCore

/// Water of the day (mockup E4a): single entries, another amount, time.
struct DrinkSheet: View {
    let model: CaptureModel
    @Environment(\.dismiss) private var dismiss
    @State private var amount = 250
    @State private var time = Date()
    @State private var editing: DrinkValue?
    @State private var detent: PresentationDetent = .large

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let total = model.intake.waterMilliliters + amount
                    VStack(alignment: .leading, spacing: 8) {
                        Label("\(IntakeFormat.liters(model.intake.waterMilliliters)) + \(amount) ml", systemImage: "drop.fill")
                        Text("\(IntakeFormat.liters(total)) danach").font(.largeTitle.bold()).monospacedDigit()
                        Image(systemName: "water.waves").font(.largeTitle).accessibilityHidden(true)
                    }
                    .foregroundStyle(.blue).listRowBackground(Color.blue.opacity(0.10))
                    ValueStepper("Andere Menge", value: $amount, in: 50...2000, step: 50, unit: "ml") { "\($0) ml" }
                    DatePicker("Zeit", selection: $time, displayedComponents: .hourAndMinute)
                    Button("\(amount) ml hinzufügen") {
                        let amount = amount
                        let date = dateOnDay(time)
                        Task { await model.addWater(amount, at: date) }
                        dismiss()
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                } footer: {
                    Text("Die Knöpfe im Tab erfassen sofort. Getränke mit Kalorien trägst du unter „Essen“ ein.")
                }
                if !model.drinks.isEmpty {
                    Section {
                        ForEach(model.drinks) { drink in
                            Button { editing = drink } label: {
                                HStack {
                                    Text(CaptureText.time(drink.date, calendar: model.calendar))
                                    Spacer()
                                    Text("\(drink.milliliters) ml").monospacedDigit().foregroundStyle(.secondaryText)
                                }
                            }
                            .tint(.primary)
                            .swipeActions {
                                Button(role: .destructive) { Task { await model.delete(drink.id) } } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        Text("Wasser · \(IntakeFormat.liters(model.intake.waterMilliliters))")
                    } footer: {
                        Text("Wische einen Eintrag nach links, um ihn zu löschen.")
                    }
                }
            }
            .navigationTitle("Trinken")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
            .onAppear { time = model.entryDate }
            .sheet(item: $editing) { drink in
                DrinkEditSheet(drink: drink) { updated in Task { await model.updateDrink(updated) } }
            }
        }
        // Deleting here must be undoable here: the capsule of the tab is hidden behind this sheet.
        .undoCapsuleHost(.sheet)
        .presentationDetents([.medium, .large], selection: $detent)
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

struct DrinkEditSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State var drink: DrinkValue
    let onSave: (DrinkValue) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ValueStepper("Menge", value: $drink.milliliters, in: 50...2000, step: 50, unit: "ml") { "\($0) ml" }
                DatePicker("Zeit", selection: $drink.date, displayedComponents: .hourAndMinute)
            }
            .navigationTitle("Wasser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        onSave(drink)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}
