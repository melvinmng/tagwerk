import SwiftUI
import TagwerkCore

/// The pair filter never changes the completion counts, observations or per-day history.
struct ExperimentResults: View {
    let experiment: PersonalExperiment
    let results: ExperimentComparison
    @Binding var omitMarked: Bool
    @Environment(AppEnvironment.self) private var environment
    private var today: PlanDay { environment.planning.experiments.today }

    var body: some View {
        Section {
            Text(experiment.coverage).font(.headline)
                .accessibilityIdentifier("experiment.coverage")
            LabeledContent("Vollständige Paare", value: String(localized: "\(results.compared + results.excluded) von \(results.pairs.count)"))
            if missing > 0 { count(String(localized: "Ohne Bewertung"), missing) }
            count(String(localized: "Ausgelassen"), experiment.days.filter { $0.omission == .skipped }.count)
            count(experiment.plan.kind.cancelled, experiment.days.filter { $0.omission == .cancelled }.count)
            count(String(localized: "Nach Abbruch"), experiment.days.filter { experiment.afterStop($0.day) }.count)
            count(String(localized: "Noch offen"), experiment.days.filter {
                $0.day >= today && $0.rating == nil && $0.omission == nil && !experiment.afterStop($0.day)
            }.count)
        } header: {
            Text("Bisherige Einträge").foregroundStyle(.secondaryText)
        }
        Section {
            if results.compared + results.excluded > 0 {
                Toggle(isOn: $omitMarked) {
                    Label {
                        Text("Ohne Besonderheiten").fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "flag.fill").foregroundStyle(.orangeText).accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("experiment.filter")
                if omitMarked {
                    LabeledContent("Ausgeblendete Paare", value: String(results.excluded))
                }
            }
            if results.compared > 0 {
                chart
            } else if results.excluded > 0 {
                Text("Alle vollständigen Paare haben eine Markierung.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("experiment.allMarked")
            } else {
                Text("Sobald beide Tage eines Paars bewertet sind, siehst du hier den Vergleich.")
                    .foregroundStyle(.secondaryText)
            }
            DisclosureGroup("Wie wird gezählt?") {
                Text("Jedes vollständige Paar zählt einmal. Verglichen werden die beiden Bewertungen nach der geplanten Variante. Eine fehlende Antwort zählt nie als null.")
                Text("Auch bei einer spontanen Pause oder einem freigegebenen Puffer bleibt die Zuordnung erhalten. Der Filter entfernt jeweils das ganze Paar, wenn mindestens ein Tag eine Besonderheit hat.")
                Text("Die Markierungen sind freiwillig. Wenn du sie vor allem an schlechten Tagen setzt, kann auch der gefilterte Vergleich verzerrt sein.")
            }
            .font(.subheadline)
        } header: {
            Text("Welche Variante hatte den höheren Wert?").foregroundStyle(.secondaryText)
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                if results.compared > 0 && results.compared < 4 {
                    Text("Wenige Paare. Schau dir besonders die Einzelwerte an.")
                }
                Text("Persönliche Beobachtung. Erwartungen, fehlende Einträge und andere Belastungen können das Ergebnis beeinflussen. Daraus lässt sich keine Ursache ableiten.")
                if experiment.plan.kind == .studyTime {
                    Text("Am Abend liegt die Morgensitzung länger zurück. Das kann die Erinnerung beeinflussen.")
                }
                if experiment.plan.kind == .focusLength {
                    Text("Verglichen wird je ein Block. Die gesamte Lernzeit ist unterschiedlich.")
                }
            }
            .foregroundStyle(.secondaryText)
        }
        if experiment.plan.kind == .buffer && experiment.rated > 0 {
            Section {
                ForEach(ExperimentArm.allCases, id: \.self) { arm in
                    let observed = results.observedA(whenPlanned: arm)
                    HStack(spacing: 10) {
                        ExperimentBadge(arm: arm)
                        Text(experiment.plan.label(arm))
                        Spacer()
                        if observed.known == 0 {
                            Text("Keine Angaben").foregroundStyle(.secondaryText)
                        } else {
                            Text("\(observed.count) von \(observed.known)").bold().monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Tatsächlich 30 Minuten frei").foregroundStyle(.secondaryText)
            } footer: {
                Text("Alle bewerteten Tage mit Ja oder Nein, unabhängig vom Filter. Unklare und fehlende Antworten bleiben außen vor.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private var missing: Int {
        experiment.days.filter {
            $0.day < today && $0.rating == nil && $0.omission == nil && !experiment.afterStop($0.day)
        }.count
    }

    @ViewBuilder
    private func count(_ title: String, _ amount: Int) -> some View {
        if amount > 0 { LabeledContent(title, value: String(amount)) }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(experiment.plan.metric).font(.headline).fixedSize(horizontal: false, vertical: true)
            WrappingRowLayout(spacing: 8) {
                Text(verbatim: "1 · \(experiment.plan.low)")
                Text(verbatim: "5 · \(experiment.plan.high)")
            }
            .font(.footnote).foregroundStyle(.secondaryText)
            resultLine(String(localized: "A höher") + " · " + experiment.plan.a,
                       pairs: results.higherAPairs, color: .blue, symbol: "circle.fill")
            resultLine(String(localized: "Gleich"), pairs: results.equalPairs, color: .gray, symbol: "equal")
            resultLine(String(localized: "B höher") + " · " + experiment.plan.b,
                       pairs: results.higherBPairs, color: .purple, symbol: "square.fill")
        }
        .lineLimit(nil)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func resultLine(_ label: String, pairs: [ExperimentPair], color: Color, symbol: String) -> some View {
        let count = String(localized: "\(pairs.count) von \(results.compared)")
        let title = Text(verbatim: label).fixedSize(horizontal: false, vertical: true)
        let total = Text(count).monospacedDigit().bold().fixedSize(horizontal: false, vertical: true)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack {
                        title
                        Spacer(minLength: 8)
                        total
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        total
                    }
                }
            }
            .font(.subheadline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(count))
            .accessibilityAddTraits(.isHeader)
            if !pairs.isEmpty {
                WrappingRowLayout {
                    ForEach(pairs) { pair in
                        if let a = pair.a.rating, let b = pair.b.rating {
                            ratingPair(a: a, b: b, marked: pair.marked)
                                .accessibilityIdentifier("experiment.ratings.\(pair.id.dayKey)")
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // Keep the planned order even when B came first. The scale gives ranks, not equal distances.
    private func ratingPair(a: Int, b: Int, marked: Bool) -> some View {
        let flag = marked ? " " + String(localized: "Besonderheit") : ""
        return HStack(spacing: 4) {
            Text(verbatim: "A \(a) · B \(b)").monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            if marked {
                Image(systemName: "flag.fill").foregroundStyle(.orangeText)
            }
        }
        .font(.footnote)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "A, \(experiment.plan.a), \(a). B, \(experiment.plan.b), \(b).\(flag)"))
    }
}
