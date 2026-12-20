import Foundation
import Testing
@testable import Tagwerk

struct WakeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    @Test func noChallengeByDefault() {
        let options = WakeOptions()
        #expect(options.sequence().isEmpty)
        #expect(options.verification == nil)
        #expect(options.ready)
    }

    @Test func orderedRepetitionsKeepTheirOwnDifficulty() {
        let first = WakeStep(kind: .math, difficulty: 4, repetitions: 2)
        let second = WakeStep(kind: .memory, difficulty: 1)
        let options = WakeOptions(steps: [first, second])
        #expect(options.sequence() == [first, first, second])
    }

    @Test func randomPicksOneWholeStep() {
        let options = WakeOptions(steps: [WakeStep(kind: .math, repetitions: 2), WakeStep(kind: .shake, repetitions: 4)], random: true)
        for _ in 0..<20 {
            let result = options.sequence()
            #expect(result.map(\.kind) == [.math,.math] || result.map(\.kind) == [.shake,.shake,.shake,.shake])
        }
    }

    @Test func independentCheckNeverRepeats() throws {
        for delay in 1...30 {
            var options = WakeOptions(verify: true, delay: delay)
            let confirmation = try #require(options.verification)
            #expect(confirmation.steps.isEmpty && confirmation.limit == 0)
            #expect(confirmation.verification == nil)
            options.verificationStep = WakeStep(kind: .typing, repetitions: 3)
            let challenge = try #require(options.verification)
            #expect(challenge.sequence().count == 3)
            #expect(challenge.verification == nil)
        }
    }

    @Test func configurationRequiresLocalReferences() {
        for kind in [WakeChallenge.code, .photo, .hunt] {
            let step = WakeStep(kind: kind)
            #expect(!WakeOptions(steps: [step]).ready)
            #expect(!WakeOptions(verify: true, verificationStep: step).ready)
            #expect(WakeOptions(verificationStep: step).ready)
        }
        #expect(WakeStep(kind: .hunt, targets: [.chair]).ready)
        #expect(WakeStep(kind: .code, barcode: "1234").ready)
    }

    @Test func onlyDurableTargets() {
        #expect(Set(HomeObject.allCases) == [.chair,.table,.bed,.sofa,.clock,.toilet,.lamp,.sink])
        #expect(HomeObject.sofa.matches("couch"))
        #expect(!HomeObject.table.matches("vegetable"))
    }

    @Test func singleOccurrenceKeepsSeriesAndOtherSteps() throws {
        let cal = Calendar.current
        let date = try #require(cal.date(byAdding: .day, value: 1, to: .now))
        let week = try #require(cal.date(byAdding: .day, value: 7, to: date))
        let base = WakePlan(time: 420, weekdays: [cal.component(.weekday, from: date)], options: WakeOptions(steps: [.init(kind: .math)]))
        var draft = base.editingOccurrence(on: date)
        draft.time = 480
        draft.options.steps = []
        let updated = base.changingOccurrence(to: draft)
        #expect(updated.id == base.id && base.exception == nil)
        #expect(updated.occurrence(on: date) == WakePlan.at(480, on: date))
        #expect(updated.occurrence(on: week) == WakePlan.at(420, on: week))
        #expect(updated.editingOccurrence(on: date).options.steps.isEmpty)
        #expect(updated.editingOccurrence(on: week).options == base.options)
        #expect(try JSONDecoder().decode(WakePlan.self, from: JSONEncoder().encode(updated)) == updated)
    }

    @Test func nextAcrossDSTAndPastOneShot() throws {
        let today = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 27, hour: 21)))
        let expected = try #require(calendar.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 7)))
        var plan = WakePlan(time: 420, weekdays: [1])
        #expect(plan.next(after: today, calendar: calendar) == expected)
        plan.enabled = false
        #expect(plan.next(after: today, calendar: calendar) == nil)
        #expect(WakePlan(date: today).next(after: today, calendar: calendar) == nil)
    }

    @Test func motionRequiresDistinctMovements() {
        var counter = MotionCounter()
        for i in 0...5 { counter.record(vertical: 0, force: 2, time: Double(i)/20, squat: false) }
        #expect(counter.count == 1)
        counter.record(vertical: -0.5, force: 1, time: 2, squat: true)
        counter.record(vertical: 0.5, force: 1, time: 2.1, squat: true)
        #expect(counter.count == 1)
        counter.record(vertical: 0.5, force: 1, time: 3, squat: true)
        #expect(counter.count == 2)
    }
}
