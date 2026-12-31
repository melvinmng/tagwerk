import TagwerkCore

/// The editable fields survive a failed attempt. Scope is undecided until the first confirmation.
struct TravelOverrideDraft {
    enum Mode: Hashable { case automatic, none, fixed }

    var mode: Mode
    var minutes: Int
    var transport: TravelTransport?
    var start: TravelStart?
    var series: Bool?
    private(set) var isSaving = false

    init(current: TravelChoice, suggestedMinutes: Int) {
        switch current.mode {
        case .automatic: mode = .automatic
        case .none: mode = .none
        case .fixed: mode = .fixed
        }
        transport = current.transport
        start = current.start
        let initial = current.mode.storedMinutes
        minutes = TravelOverrideRules.clampedFixedMinutes(initial > 0 ? initial : suggestedMinutes)
    }

    var choice: TravelChoice {
        switch mode {
        case .automatic: TravelChoice(transport: transport, start: start)
        case .none: TravelChoice(mode: .none)
        case .fixed: TravelChoice(mode: .fixed(minutes: minutes))
        }
    }

    /// Lock synchronously before scheduling the write. Success keeps the lock until dismissal.
    mutating func beginSave(series: Bool) -> TravelChoice? {
        guard !isSaving else { return nil }
        self.series = series
        isSaving = true
        return choice
    }

    mutating func saveFailed() {
        isSaving = false
    }
}
