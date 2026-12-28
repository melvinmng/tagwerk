import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct ValueEntryModelTests {
    let german = Locale(identifier: "de_DE")

    private func buffer() -> ValueEntryModel {
        ValueEntryModel(kind: .durationMinutes, range: 0...60, step: 5, locale: german)
    }

    @Test func commit_validValue_isNormalized() {
        var model = buffer()
        model.begin(value: 10)
        #expect(model.typed("30") == 30)
        #expect(model.commit(current: 30, display: { "\(Int($0)) min" }) == 30)
        #expect(model.hint == nil)
        #expect(!model.isEditing)
        // A typed value between two steps is rounded: 8 becomes 10.
        model.begin(value: 30)
        #expect(model.typed("8") == 10)
        #expect(model.commit(current: 10, display: { "\(Int($0)) min" }) == 10)
    }

    @Test func commit_unreadable_keepsOldValueAndShowsHint() {
        var model = buffer()
        model.begin(value: 25)
        #expect(model.typed("abc") == nil)
        #expect(model.commit(current: 25, display: { "\(Int($0)) min" }) == 25)
        #expect(model.hint?.contains("Zahl") == true)
        // Cleared text counts as unreadable, even after a readable keystroke changed the value on the way.
        model.begin(value: 25)
        _ = model.typed("7")
        _ = model.typed("")
        #expect(model.commit(current: 5, display: { "\(Int($0)) min" }) == 25)
        #expect(model.hint != nil)
    }

    @Test func commit_outOfRange_clampsAndShowsAdjustedHint() {
        var model = buffer()
        model.begin(value: 10)
        #expect(model.typed("99") == 60)
        #expect(model.commit(current: 60, display: { "\(Int($0)) min" }) == 60)
        #expect(model.hint?.contains("60 min") == true)
        model.begin(value: 10)
        _ = model.typed("7")
        #expect(model.commit(current: 5, display: { "\(Int($0)) min" }) == 5)
        #expect(model.hint?.contains("5 min") == true)
    }

    @Test func commit_liters_scaledToMilliliters() {
        var model = ValueEntryModel(kind: .decimal(fractionDigits: 2), range: 500...6000, step: 250, scale: 1000, locale: german)
        model.begin(value: 2000)
        #expect(model.text == "2")
        _ = model.typed("2,25")
        #expect(model.commit(current: 2250, display: { "\($0)" }) == 2250)
        #expect(model.hint == nil)
        model.begin(value: 2250)
        _ = model.typed("2,1")
        #expect(model.commit(current: 2000, display: { "\($0)" }) == 2000)
        #expect(model.hint != nil)
    }

    @Test(arguments: ["de_DE", "en_GB"])
    func drinkAmounts_keepMilliliterPrecisionAndRespectBounds(localeIdentifier: String) {
        let bounds = DrinkPresets.range
        let range = Double(bounds.lowerBound)...Double(bounds.upperBound)
        var model = ValueEntryModel(kind: .integer, range: range, step: 1, locale: Locale(identifier: localeIdentifier))
        for (text, expected) in [("330", 330.0), ("375", 375.0), ("49", 50.0), ("2001", 2000.0)] {
            model.begin(value: 250)
            #expect(model.typed(text) == expected)
            #expect(model.commit(current: expected, display: { "\(Int($0)) ml" }) == expected)
        }
    }

    @Test func update_changedRange_appliesToTypedValue() {
        var model = ValueEntryModel(kind: .integer, range: 1...52, step: 1, locale: german)
        model.begin(value: 2)
        model.update(range: 1...24, step: 1)
        #expect(model.typed("40") == 24)
    }

    @Test func begin_showsEditingTextWithoutUnit() {
        var kilocalories = ValueEntryModel(kind: .integer, range: 1000...6000, step: 50, locale: german)
        kilocalories.begin(value: 2300)
        #expect(kilocalories.text == "2300")
        #expect(kilocalories.isEditing)
        var duration = ValueEntryModel(kind: .durationMinutes, range: 15...240, step: 15, locale: german)
        duration.begin(value: 90)
        #expect(duration.text == "90")
    }

    @Test func mealFactor_acceptsLocalizedQuartersAndLimitsEntry() {
        #expect(MealItem.factorRange == 0.25...5)
        #expect(MealItem.factorStep == 0.25)
        for locale in [german, Locale(identifier: "en_US")] {
            var model = ValueEntryModel(kind: .decimal(fractionDigits: 2), range: MealItem.factorRange,
                                        step: MealItem.factorStep, locale: locale)
            let separator = locale.decimalSeparator ?? "."
            model.begin(value: 1.25)
            #expect(model.text == "1\(separator)25")
            for (input, expected) in [
                ("0", 0.25), ("0\(separator)25", 0.25), ("0\(separator)75", 0.75),
                ("1\(separator)25", 1.25), ("1\(separator)2", 1.25), ("5", 5), ("6", 5),
            ] {
                #expect(model.typed(input) == expected)
            }
        }
    }

    @Test func commit_withoutBegin_returnsCurrentValue() {
        var model = buffer()
        #expect(model.commit(current: 15, display: { "\(Int($0)) min" }) == 15)
        #expect(model.hint == nil)
    }

    @Test func begin_startsEmpty_forAValueThatIsNotSetYet() {
        var model = ValueEntryModel(kind: .integer, range: 1...50, step: 1, locale: german)
        model.begin(value: 4, startsEmpty: true)
        #expect(model.text.isEmpty)
        #expect(!model.hasReadableText)
        // Nothing typed: the entry is unreadable, so the view leaves the value unset and the hint appears.
        _ = model.commit(current: 4, display: { "\(Int($0))" })
        #expect(model.hint?.contains("Zahl") == true)
        model.begin(value: 4, startsEmpty: true)
        #expect(model.typed("6") == 6)
        #expect(model.hasReadableText)
    }
}
