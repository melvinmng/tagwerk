import SwiftUI
import TagwerkCore

/// Replaces `Stepper` where a number can also be typed (#218): tapping the value opens a field, − and + keep working.
///
/// The range and the step apply to − and + and to the typed value alike. A typed value outside the range is set to the
/// limit, one between two steps is rounded to the nearest step, and a note under the row says so. Pass an accessibility
/// identifier from outside with `.accessibilityIdentifier(_:)` as for any other view.
struct ValueStepper: View {
    private let title: LocalizedStringResource
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let unit: LocalizedStringKey?
    private let appliesWhileTyping: Bool
    private let display: (Double) -> String
    /// Whether the value is not set yet (an optional binding holding `nil`). `value` then reads as `startValue`.
    private let isUnset: Bool
    private let startValue: Double
    private var buttonStep: Double?
    private var onStep: ((Int) -> Void)?

    @State private var model: ValueEntryModel
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Whole-number value stored as `Int`.
    /// - Parameters:
    ///   - kind: `.integer` for counts, `.durationMinutes` for minutes (also reads "1,5 h" and "1:30").
    ///   - scale: Typed unit times `scale` is the stored unit (`1000` when liters are typed and milliliters are stored).
    ///   - unit: Shown next to the field while typing.
    ///   - appliesWhileTyping: Whether each readable keystroke already sets the value (so saving a sheet with the keyboard
    ///     open keeps it). Turn it off when setting the value is costly, for example when it triggers planning.
    ///   - buttonStep: Optional larger increment for the buttons, independent of typed precision.
    ///   - onStep: Custom adjustment for nonuniform presets.
    ///   - display: The value as the row shows it, for example "1 h 30 min".
    init(_ title: LocalizedStringResource, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1,
         kind: NumberEntryKind = .integer, scale: Double = 1, unit: LocalizedStringKey? = nil,
         appliesWhileTyping: Bool = true, buttonStep: Int? = nil, onStep: ((Int) -> Void)? = nil, display: @escaping (Int) -> String) {
        // Double(Int.max) rounds up beyond Int.max. Preserve the integer endpoint on conversion.
        let integer: @Sendable (Double) -> Int = { Int(exactly: $0.rounded()) ?? range.upperBound }
        let adapter = Binding<Double>(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = integer($0) })
        self.init(title: title, value: adapter, range: Double(range.lowerBound)...Double(range.upperBound), step: Double(step),
                  kind: kind, scale: scale, unit: unit, appliesWhileTyping: appliesWhileTyping,
                  display: { display(integer($0)) })
        self.buttonStep = buttonStep.map { Double($0) }
        self.onStep = onStep
    }

    /// Whole number that may not be set yet (servings a recipe does not name). While it is `nil` the row shows a dash,
    /// the first tap on − or + sets `start`, and the field opens blank; an entry that cannot be read leaves it `nil`.
    init(_ title: LocalizedStringResource, value: Binding<Int?>, start: Int, in range: ClosedRange<Int>, step: Int = 1,
         kind: NumberEntryKind = .integer, unit: LocalizedStringKey? = nil, appliesWhileTyping: Bool = true,
         display: @escaping (Int) -> String = { String($0) }) {
        let adapter = Binding<Double>(get: { Double(value.wrappedValue ?? start) },
                                      set: { value.wrappedValue = Int($0.rounded()) })
        self.init(title: title, value: adapter, range: Double(range.lowerBound)...Double(range.upperBound), step: Double(step),
                  kind: kind, scale: 1, unit: unit, appliesWhileTyping: appliesWhileTyping,
                  display: { value.wrappedValue == nil ? "–" : display(Int($0.rounded())) },
                  isUnset: value.wrappedValue == nil, startValue: Double(start))
    }

    /// Decimal value stored as `Double`, for example the quantity factor of a meal item.
    init(_ title: LocalizedStringResource, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
         kind: NumberEntryKind, scale: Double = 1, unit: LocalizedStringKey? = nil, appliesWhileTyping: Bool = true,
         display: @escaping (Double) -> String) {
        self.init(title: title, value: value, range: range, step: step, kind: kind, scale: scale, unit: unit,
                  appliesWhileTyping: appliesWhileTyping, display: display)
    }

    private init(title: LocalizedStringResource, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                 kind: NumberEntryKind, scale: Double, unit: LocalizedStringKey?, appliesWhileTyping: Bool,
                 display: @escaping (Double) -> String, isUnset: Bool = false, startValue: Double = 0) {
        self.isUnset = isUnset
        self.startValue = startValue
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.appliesWhileTyping = appliesWhileTyping
        self.display = display
        self._model = State(initialValue: ValueEntryModel(kind: kind, range: range, step: step, scale: scale))
    }

    private var prominent = false
    private var showsTitle = true

    /// A switch immediately above this value already names the setting. Keep its name for VoiceOver.
    func belowNamedSwitch() -> Self {
        var copy = self
        copy.showsTitle = false
        return copy
    }

    func prominentValue() -> Self {
        var copy = self
        copy.prominent = true
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            rowLayout {
                if showsTitle { WrappingTextLabel(text: String(localized: title), compact: true) }
                if !stacksControls { Spacer(minLength: 4) }
                controlsLayout {
                    valueView.frame(maxWidth: stacksControls ? .infinity : nil, alignment: .leading)
                    HStack(spacing: 4) {
                        stepButton("minus", direction: -1, label: "Weniger").disabled(value <= range.lowerBound)
                        stepButton("plus", direction: 1, label: "Mehr").disabled(value >= range.upperBound)
                    }
                    .fixedSize()
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                }
                .layoutPriority(1)
            }
            if let hint = model.hint {
                WrappingTextLabel(text: hint, style: .footnote, color: UIColor(Color.secondaryText))
            }
        }
        .modifier(StepperAccessibility(isEditing: model.isEditing, title: title, valueText: display(value),
                                       adjust: step(_:), enterValue: beginEditing))
        .onChange(of: isFocused) { _, focused in if !focused { finishEditing() } }
        .onChange(of: model.hint) { _, hint in
            if let hint { AccessibilityNotification.Announcement(hint).post() }
        }
        .task(id: model.hint) {
            // The note is short-lived: it goes away after a few seconds.
            guard model.hint != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { model.clearHint() }
        }
    }

    /// Keep a number with its unit and let the title use the full row at larger text sizes.
    private var stacksControls: Bool { !showsTitle || prominent || dynamicTypeSize >= .xxLarge }

    /// A short value can sit beside the stepper at AX5. Give a longer value
    /// the full width before wrapping its unit onto a line of its own.
    private var controlsLayout: AnyLayout {
        stacksControls
            ? AnyLayout(AdaptiveValueLayout(typeSize: dynamicTypeSize, stackAtLargeType: false))
            : AnyLayout(HStackLayout(spacing: 4))
    }

    private var rowLayout: AnyLayout {
        stacksControls ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 4))
    }

    @ViewBuilder private var valueView: some View {
        if model.isEditing {
            HStack(spacing: 4) {
                TextField("", text: Binding(get: { model.text }, set: typed(_:)))
                    .keyboardType(keyboard)
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .keyboardDoneButton(focus: $isFocused)
                    .submitLabel(.done)
                    .onSubmit { isFocused = false }
                    .frame(minWidth: 56, maxWidth: 120)
                    .onAppear { isFocused = true }
                if let unit { Text(unit).foregroundStyle(.secondaryText) }
            }
        } else {
            Button(action: beginEditing) {
                Group {
                    if prominent {
                        Text(display(value)).font(.title.bold()).monospacedDigit()
                    } else {
                        WrappingTextLabel(text: display(value), compact: true)
                    }
                }
                    .allowsHitTesting(false)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)  // inside a Form row, default buttons all fire together
        }
    }

    private func stepButton(_ symbol: String, direction: Int, label: LocalizedStringKey) -> some View {
        Button {
            step(direction)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    /// Number pad for whole numbers; decimal pad for decimals. Durations get the punctuation keyboard
    /// so "1:30" and "1 h 30" can be typed (the decimal pad has neither a colon nor letters).
    private var keyboard: UIKeyboardType {
        switch model.kind {
        case .integer: .numberPad
        case .decimal: .decimalPad
        case .durationMinutes: .numbersAndPunctuation
        }
    }

    private func beginEditing() {
        model.update(range: range, step: step)
        model.begin(value: value, startsEmpty: isUnset)
    }

    private func typed(_ text: String) {
        model.update(range: range, step: step)
        let live = model.typed(text)
        if appliesWhileTyping, let live, live != value || isUnset { value = live }
    }

    private func finishEditing() {
        guard model.isEditing else { return }
        model.update(range: range, step: step)
        let readable = model.hasReadableText
        let committed = model.commit(current: value, display: display)
        if isUnset {
            if readable { value = committed }  // an unreadable entry leaves the value unset
        } else if committed != value {
            value = committed
        }
    }

    /// One step up (`direction` 1) or down (-1), limited to the range.
    private func step(_ direction: Int) {
        finishEditing()
        if isUnset {
            value = min(max(startValue, range.lowerBound), range.upperBound)
            return
        }
        if let onStep { onStep(direction); return }
        let next = min(max(value + Double(direction) * (buttonStep ?? step), range.lowerBound), range.upperBound)
        if next != value { value = next }
    }
}

/// While the field is open it is an ordinary accessible field. Otherwise the row is one adjustable element
/// (swipe up and down change the value by one step) with the extra action "Wert eingeben".
private struct StepperAccessibility: ViewModifier {
    let isEditing: Bool
    let title: LocalizedStringResource
    let valueText: String
    let adjust: (Int) -> Void
    let enterValue: () -> Void

    func body(content: Content) -> some View {
        if isEditing {
            content.accessibilityElement(children: .contain)
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(title))
                .accessibilityValue(valueText)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: adjust(1)
                    case .decrement: adjust(-1)
                    @unknown default: break
                    }
                }
                .accessibilityAction(.default, enterValue)
                .accessibilityAction(named: Text("Wert eingeben"), enterValue)
        }
    }
}

extension ValueStepper {
    /// "45 min": the row text of a plain minute value.
    static func minutesText(_ minutes: Int) -> String { String(localized: "\(minutes) min") }
}
