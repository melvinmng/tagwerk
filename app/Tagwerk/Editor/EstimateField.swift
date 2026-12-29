import SwiftUI

/// Effort control (mockup 3A): typeable hours between − and +, quick values below.
struct EstimateField: View {
    @Binding var minutes: Int?
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .subheadline) private var quickWidth: CGFloat = 82
    @ScaledMetric(relativeTo: .subheadline) private var quickHeight: CGFloat = 22
    @FocusState private var isTyping: Bool
    @State private var input = EstimateInput(minutes: nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveValueRow {
                WrappingTextLabel(text: String(localized: "Geschätzt")).fixedSize(horizontal: false, vertical: true)
            } value: {
                HStack(spacing: 6) {
                    stepButton("minus", direction: -1, label: String(localized: "Weniger"))
                        .disabled(input.minutes == nil)
                    HStack(spacing: 3) {
                        TextField(form: "–", text: Binding(get: { input.text }, set: { input.typed($0) }))
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                            .focused($isTyping)
                            .keyboardDoneButton(focus: $isTyping)
                            .frame(minWidth: 44, maxWidth: size >= .xxLarge ? .infinity : 88, minHeight: 44)
                            .accessibilityLabel("Geschätzter Aufwand in Stunden")
                        WrappingTextLabel(text: String(localized: "h"), color: UIColor(Color.secondaryText),
                                          compact: true, lineLimit: 1)
                            .fixedSize()
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 8)
                    .background(Color.accentColor.opacity(0.10), in: .rect(cornerRadius: 12))
                    stepButton("plus", direction: 1, label: String(localized: "Mehr"))
                }
            }

            if let validationHint {
                WrappingTextLabel(text: validationHint, style: .footnote, color: UIColor(Color.secondaryText))
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(quickWidth, 142)), spacing: 8)], spacing: 6) {
                quickButton(title: String(localized: "Kein"), spoken: String(localized: "Kein Aufwand"), value: nil)
                ForEach(EstimateHours.quickMinutes, id: \.self) { minutes in
                    quickButton(title: EstimateHours.text(minutes: minutes), spoken: spokenEstimate(minutes), value: minutes)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear { input = EstimateInput(minutes: minutes) }
        .onChange(of: input.minutes) { _, value in if minutes != value { minutes = value } }
        .onChange(of: minutes) { _, value in
            // External changes (reload after a conflict) replace the field content.
            if input.minutes != value { input = EstimateInput(minutes: value) }
        }
        .onChange(of: isTyping) { _, typing in if !typing { input.endEditing() } }
        .onChange(of: validationHint) { _, hint in
            if let hint { AccessibilityNotification.Announcement(hint).post() }
        }
    }

    private var validationHint: String? {
        guard input.hasInvalidEntry else { return nil }
        return String(localized: "Ungültiger oder zu großer Aufwand. Der bisherige Wert bleibt erhalten.")
    }

    private func stepButton(_ symbol: String, direction: Int, label: String) -> some View {
        Button {
            input.step(direction)
        } label: {
            Image(systemName: symbol)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)  // inside a Form row, default buttons all fire together
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    private func spokenEstimate(_ minutes: Int) -> String {
        switch minutes {
        case 45, 90: String(localized: "\(minutes) Minuten")
        case 60: String(localized: "1 Stunde")
        default: String(localized: "\(EstimateHours.number(minutes)) Stunden")
        }
    }

    private func quickButton(title: String, spoken: String, value: Int?) -> some View {
        let selected = input.minutes == value
        return Button { input.choose(value) } label: {
            Text(title)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: max(44, quickHeight))
                .fixedSize(horizontal: false, vertical: true)
                .background(selected ? Color.accentColor.opacity(0.17) : Color.primary.opacity(0.055), in: .rect(cornerRadius: 12))
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.TaskLoad.estimate(value))
        .accessibilityLabel(spoken)
        .accessibilityShowsLargeContentViewer()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
