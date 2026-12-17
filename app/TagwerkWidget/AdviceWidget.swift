import SwiftUI
import TagwerkCore
import WidgetKit

/// "Rat des Tages" (mockup WR5b): the motto of today's advice card. Small and medium on the home screen, rectangular on the
/// lock screen. The whole widget opens the card (WR7b, `advice/today`); it has no buttons (WR8a). The card is computed from
/// the date, so the widget never goes stale.
struct AdviceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AdviceWidgetKind.identifier, provider: AdviceTimelineProvider()) { entry in
            AdviceWidgetView(entry: entry)
                .widgetURL(AppRoute.adviceToday.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Rat des Tages")
        .description("Jeden Tag eine Karte von Carnegie, Clear oder Greene.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct AdviceWidgetView: View {
    let entry: AdviceTimelineEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var textSize: WidgetTextSize { WidgetTextSize(dynamicTypeSize) }

    var body: some View {
        if let card = entry.shownCard {
            content(card)
                // One element for VoiceOver: "Rat des Tages, Karte 7: Motto. Titel."
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(card))
        } else {
            disabled
        }
    }

    @ViewBuilder
    private func content(_ card: AdviceCard) -> some View {
        switch family {
        case .accessoryRectangular: rectangular(card)
        case .systemMedium: medium(card)
        default: small(card)
        }
    }

    // MARK: Small

    private func small(_ card: AdviceCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if AdviceWidgetLayout.usesShortHeader(for: textSize) {
                    Text("RAT · \(card.number)")
                } else {
                    Text("RAT DES TAGES · \(card.number)")
                }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            motto(card, lines: 4)
            if AdviceWidgetLayout.showsTitle(for: textSize) {
                Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Medium

    private func medium(_ card: AdviceCard) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("RAT DES TAGES · KARTE \(card.number) VON \(entry.count)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            motto(card, lines: 3)
            Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if AdviceWidgetLayout.showsPractice(for: textSize) {
                if card.isCarnegie, let practice = card.back.last {
                    Text("Heute: \(practice.text)").font(.caption).lineLimit(3).padding(.top, 2)
                } else {
                    Text(card.front.text).font(.caption).lineLimit(3).padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Lock screen

    private func rectangular(_ card: AdviceCard) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Rat des Tages").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).widgetAccentable()
            Text(card.headline).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Text(card.subtitle).font(.caption).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Shared parts

    /// The motto in the primary colour: text only, so the widget stays readable in tinted and in StandBy night mode. At the
    /// accessibility sizes it shrinks instead of being cut off.
    private func motto(_ card: AdviceCard, lines: Int) -> some View {
        let isStandard = textSize == .standard
        return Text(card.headline)
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
            .lineLimit(isStandard ? lines : nil)
            .minimumScaleFactor(isStandard ? 0.8 : 0.5)
    }

    // MARK: Switched off

    /// The advice is switched off in the app's settings (or the deck could not be read): the tap leads to the settings (A6).
    private var disabled: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "lightbulb.slash").foregroundStyle(.secondary)
            Text("In Tagwerk einschalten").font(family == .accessoryRectangular ? .footnote : .subheadline.weight(.semibold))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Rat des Tages ist ausgeschaltet. In Tagwerk einschalten."))
    }

    private func label(_ card: AdviceCard) -> String {
        let number = card.number
        let motto = card.headline
        let title = card.subtitle
        return String(localized: "Rat des Tages, Karte \(number): \(motto). \(title).")
    }
}
