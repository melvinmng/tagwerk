import SwiftUI
import TagwerkCore

/// The section "Alternativen" of the probe sheet (mockups TP1, TP3b): the one or two better places with the reason and "Diese
/// Zeit probieren", "Vergleichen", the footnote of the checked and rejected places, or "Keine Alternative gefunden". Shown below
/// the consequences; empty while nothing was searched. Choosing only moves the draft: nothing is written.
struct ProbeAlternativesSection: View {
    let model: EventProbeModel
    let result: ProbeResult
    /// "Dauer oder Fahrzeit ändern": brings the person to the input of the sheet.
    var changeInput: (() -> Void)?
    @Binding var comparing: Bool

    private var text: EventProbeAlternativesText { EventProbeAlternativesText(calendar: model.planning.calendar) }

    var body: some View {
        switch result.alternatives {
        case .notSearched:
            EmptyView()
        case .searching:
            Section {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(text.searching).foregroundStyle(.secondaryText)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AccessibilityID.EventProbe.Alternatives.searching)
            } header: {
                Text("Alternativen").foregroundStyle(.secondaryText)
            }
        case .found(let places, let rejected, let canExtend):
            Section {
                ForEach(places) { place in
                    ProbeAlternativeRow(text: text, place: place, original: result.impact) {
                        Task { await model.choose(place) }
                    }
                }
                if places.count == 1, let summary = model.searchSummary {
                    Text(text.onlyOne(neededMinutes: summary.neededMinutes, days: summary.days, isExtended: summary.isExtended))
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
                alternativeAction(text.compareButton, icon: "rectangle.split.2x1",
                                  identifier: AccessibilityID.EventProbe.Alternatives.compare) { comparing = true }
                if canExtend, let days = model.searchSummary?.extensionDays {
                    extendButton(toDays: days)
                }
                if let footnote = text.rejectedFootnote(rejected) {
                    WrappingTextLabel(text: footnote, style: .footnote,
                                      identifier: AccessibilityID.EventProbe.Alternatives.rejected)
                }
            } header: {
                WrappingTextLabel(text: text.sectionTitle(count: places.count), style: .headline)
                    .accessibilityAddTraits(.isHeader)
            } footer: {
                WrappingTextLabel(text: text.footnoteNothingIsWritten, style: .footnote)
            }
        case .none(let rejected, let canExtend):
            Section {
                ProbeNoAlternativeView(text: text, summary: model.searchSummary, rejected: rejected, canExtend: canExtend,
                                       extend: { Task { await model.extendSearch() } }, changeInput: changeInput)
            } header: {
                Text("Alternativen").foregroundStyle(.secondaryText)
            }
        }
    }

    private func extendButton(toDays days: Int) -> some View {
        alternativeAction(text.extend(toDays: days), icon: "calendar.badge.plus",
                          identifier: AccessibilityID.EventProbe.Alternatives.extend) { Task { await model.extendSearch() } }
    }

    private func alternativeAction(_ title: String, icon: String, identifier: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(Color.accentColor).accessibilityHidden(true)
            WrappingActionButton(title: title, identifier: identifier, titleColor: .label, action: action)
        }
    }
}

/// One alternative of the short form: the day and time, the reason line and the button that sets the draft to this time.
struct ProbeAlternativeRow: View {
    let text: EventProbeAlternativesText
    let place: ProbeAlternative
    let original: ProbeImpact
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WrappingTextLabel(text: text.when(place), style: .headline)
            WrappingTextLabel(text: text.reason(place, original: original), style: .subheadline)
            WrappingActionButton(title: text.chooseButton, identifier: AccessibilityID.EventProbe.Alternatives.choose,
                                 titleColor: .label, action: choose)
                .accessibilityHint(text.chooseHint)
                .padding(.horizontal, 12)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.accessibilityLabel(place, original: original))
        .accessibilityIdentifier(AccessibilityID.EventProbe.Alternatives.row)
    }
}

/// "Keine Alternative gefunden" (mockup TP3b): what was searched, the offer to search further and the way back to the input.
struct ProbeNoAlternativeView: View {
    let text: EventProbeAlternativesText
    let summary: EventProbeModel.SearchSummary?
    let rejected: [ProbeAlternative]
    let canExtend: Bool
    let extend: () -> Void
    let changeInput: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WrappingTextLabel(text: text.noneTitle, style: .headline)
            if let summary {
                WrappingTextLabel(text: text.noneDetail(neededMinutes: summary.neededMinutes, days: summary.days,
                                                        isExtended: summary.isExtended), style: .subheadline)
            }
            if canExtend, let days = summary?.extensionDays {
                WrappingActionButton(title: text.extend(toDays: days), identifier: AccessibilityID.EventProbe.Alternatives.extend,
                                     titleColor: .label, action: extend)
                    .padding(.horizontal, 12)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            if let changeInput {
                WrappingActionButton(title: text.changeInput, identifier: AccessibilityID.EventProbe.Alternatives.changeInput,
                                     titleColor: .label, action: changeInput)
                    .padding(.horizontal, 12)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            if let footnote = text.rejectedFootnote(rejected) {
                Text(footnote).font(.footnote).foregroundStyle(.secondaryText)
                    .accessibilityIdentifier(AccessibilityID.EventProbe.Alternatives.rejected)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.EventProbe.Alternatives.none)
    }
}

/// The compare sheet (mockup TP2a): the draft and the alternatives side by side, in accessibility sizes one below the other.
struct ProbeCompareSheet: View {
    let model: EventProbeModel
    let result: ProbeResult
    let places: [ProbeAlternative]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private var text: EventProbeAlternativesText { EventProbeAlternativesText(calendar: model.planning.calendar) }
    private var draftDay: PlanDay { PlanDay(date: model.draft.start, calendar: model.planning.calendar) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    draftCard
                    Text(text.compareHeadline(count: places.count)).font(.headline)
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 12) { cards }
                    } else {
                        HStack(alignment: .top, spacing: 12) { cards }
                    }
                    if let footnote = text.rejectedFootnote(rejectedPlaces) {
                        Text(footnote).font(.footnote).foregroundStyle(.secondaryText)
                    }
                    WrappingTextLabel(text: text.footnoteNothingIsWritten, style: .footnote)
                }
                .padding()
            }
            .navigationTitle(text.compareTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Label(text.closeButton, systemImage: "checkmark").labelStyle(.iconOnly)
                    }
                    .tint(Color.primary)
                }
            }
        }
    }

    private var rejectedPlaces: [ProbeAlternative] {
        if case .found(_, let rejected, _) = result.alternatives { return rejected }
        return []
    }

    private var draftCard: some View {
        let when = text.when(start: model.draft.start, end: model.draft.end)
        return ProbeCompareCard(title: text.draftTitle, subtitle: when,
                                lines: text.consequenceLines(result.impact), isClean: false,
                                freeChange: text.freeTimeChange(result.impact, on: draftDay), travel: nil, action: nil)
    }

    @ViewBuilder private var cards: some View {
        let summary = model.searchSummary
        ForEach(places) { place in
            ProbeCompareCard(title: text.when(place), subtitle: text.rule(place),
                             lines: text.consequenceLines(place.impact), isClean: !place.impact.hasConsequences,
                             freeChange: text.freeTimeChange(place.impact, on: place.candidate.day),
                             travel: travelLine(place, summary: summary),
                             action: (text.chooseButton, text.chooseHint, {
                                 dismiss()
                                 Task { await model.choose(place) }
                             }))
        }
    }

    private func travelLine(_ place: ProbeAlternative, summary: EventProbeModel.SearchSummary?) -> String? {
        guard let summary, summary.travelBefore > 0 || summary.travelAfter > 0 else { return nil }
        return text.travelLine(leave: place.start.addingTimeInterval(-Double(summary.travelBefore) * 60),
                               back: place.end.addingTimeInterval(Double(summary.travelAfter) * 60))
    }
}

/// One column of the compare sheet.
private struct ProbeCompareCard: View {
    let title: String
    let subtitle: String
    let lines: [String]
    let isClean: Bool
    let freeChange: String?
    let travel: String?
    let action: (label: String, hint: String, run: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            WrappingTextLabel(text: subtitle, style: .subheadline)
            ForEach(lines, id: \.self) { line in
                Text(line).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
            }
            if let freeChange { WrappingTextLabel(text: freeChange, style: .footnote) }
            if let travel { WrappingTextLabel(text: travel, style: .footnote) }
            if let action {
                WrappingActionButton(title: action.label, identifier: AccessibilityID.EventProbe.Alternatives.comparisonChoice,
                                     titleColor: .systemBackground, action: action.run)
                    .accessibilityHint(action.hint)
                    .padding(.horizontal, 10)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(isClean ? Color.greenText : Color.redText, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}
