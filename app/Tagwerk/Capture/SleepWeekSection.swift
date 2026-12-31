import SwiftUI

struct SleepWeekSection: View {
    let review: SleepWeekReview
    let retry: @MainActor () async -> Void

    var body: some View {
        Section {
            if let sleep = review.figures?.asleep {
                row("Geschlafen", series: sleep, id: "week.sleep.asleep")
            }
            if let bed = review.figures?.inBed {
                row("Im Bett", series: bed, id: "week.sleep.inBed")
            }
            if review.historyFailed {
                WrappingTextLabel.footnote("Der lokale Schlafverlauf ist unvollständig. Prüfe ihn unter Wecker.")
            }
            if review.healthStatus == .empty {
                WrappingTextLabel.footnote("Keine Schlafdaten aus Health sichtbar. Möglicherweise fehlt die Lesefreigabe.")
            } else if review.healthStatus == .failed {
                WrappingTextLabel.footnote("Schlafdaten aus Health konnten nicht geladen werden.")
                Button("Erneut versuchen") { Task { await retry() } }
            }
        } header: {
            Text("Schlaf")
        } footer: {
            if review.figures?.isEmpty == false {
                WrappingTextLabel.footnote("Der Timer zählt als Bettzeit. Die Regelmäßigkeit vergleicht die Endzeiten der längsten Phasen an aufeinanderfolgenden Tagen.")
            }
        }
    }

    private func row(_ title: LocalizedStringResource, series: SleepWeek.Series, id: String) -> some View {
        let units: Set<Duration.UnitsFormatStyle.Unit> = series.meanDuration < 60 ? [.seconds] : [.hours, .minutes]
        let duration = Duration.seconds(series.meanDuration).formatted(.units(allowed: units, width: .wide))
        return VStack(alignment: .leading, spacing: 4) {
            WrappingTextLabel(text: String(localized: title), style: .subheadline, bold: true)
            WrappingTextLabel(text: String(localized: "Tagesmittel \(duration) · Erfasste Tage: \(series.days)"))
            if let change = series.meanWakeChangeMinutes {
                WrappingTextLabel.footnote("Mittlere Abweichung der Endzeit: \(change) Min.")
            } else {
                WrappingTextLabel.footnote("Für die Regelmäßigkeit fehlen zwei aufeinanderfolgende Tage.")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}
