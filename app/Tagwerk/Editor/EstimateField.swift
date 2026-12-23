import SwiftUI

/// Effort control (mockup 3A): typeable hours between − and +, quick values below.
struct EstimateField: View {
    @Binding var minutes: Int?
    @Environment(\.dynamicTypeSize) private var size
    @FocusState private var isTyping: Bool
    @State private var input = EstimateInput(minutes: nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = size >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                WrappingTextLabel(text: String(localized: "Geschätzt")).fixedSize(horizontal: false, vertical: true)
                if size < .xxLarge { Spacer(minLength: 0) }
                HStack(spacing: 2) {
                    stepButton("minus", direction: -1, label: String(localized: "Weniger"))
                        .disabled(input.minutes == nil)
                    TextField("–", text: Binding(get: { input.text }, set: { input.typed($0) }))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .focused($isTyping)
                        .keyboardDoneButton(focus: $isTyping)
                        .frame(minWidth: 44, maxWidth: size >= .xxLarge ? .infinity : 88, minHeight: 44)
                        .accessibilityLabel("Geschätzter Aufwand in Stunden")
                    WrappingTextLabel(text: String(localized: "h"), color: UIColor(Color.secondaryText))
                        .fixedSize(horizontal: true, vertical: true)
                    stepButton("plus", direction: 1, label: String(localized: "Mehr"))
                }
                .padding(.horizontal, 4)
                .background(.quaternary, in: Capsule())
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 150 : 84), spacing: 8)], spacing: 6) {
                quickButton(title: String(localized: "Kein"), spoken: String(localized: "Kein Aufwand"), value: nil)
                ForEach(EstimateHours.quickValues, id: \.self) { hours in
                    quickButton(title: EstimateHours.text(minutes: Int(hours * 60)),
                                spoken: spokenHours(hours),
                                value: Int(hours * 60))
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
    }

    private func stepButton(_ symbol: String, direction: Int, label: String) -> some View {
        Button {
            input.step(direction)
        } label: {
            Image(systemName: symbol)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)  // inside a Form row, default buttons all fire together
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    /// "1 Stunde", "0,5 Stunden": the plural variants of the count are in the catalog.
    private func spokenHours(_ hours: Double) -> String {
        hours == 1 ? String(localized: "1 Stunde") : String(localized: "\(EstimateHours.number(Int(hours * 60))) Stunden")
    }

    private func quickButton(title: String, spoken: String, value: Int?) -> some View {
        Button { input.choose(value) } label: {
            Text(title).font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 32)
                .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(input.minutes == value ? .accentColor : .secondary)
        .overlay {
            if input.minutes == value {
                Capsule().strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(input.minutes == value ? .isSelected : [])
    }
}
