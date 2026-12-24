import SwiftUI

struct WakeSoundControls: View {
    let ringer: WakeRinger
    let preview: Bool
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var seconds: Int { Int(ringer.remaining.rounded(.up)) }
    private var status: String {
        if ringer.quiet && (preview || ringer.problem != nil) {
            return String(localized: "Pause · \(seconds) s")
        }
        if ringer.problem != nil {
            return ringer.problem == .zeroVolume ? String(localized: "Ton stumm") : String(localized: "Wecker aktiv")
        }
        if ringer.quiet { return String(localized: "Ton in \(seconds) s") }
        if preview { return String(localized: "Test ohne Ton") }
        return String(localized: "Tonstufe \(ringer.stage) von 4")
    }

    var body: some View {
        VStack(spacing: 8) {
            if !preview, let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Daylight.gold)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(warning))
                    .accessibilityIdentifier("wake.volume.warning")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    level.fixedSize()
                    Spacer(minLength: 0)
                    pause.fixedSize()
                }
                VStack(spacing: 8) {
                    level
                    pause
                }
            }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Daylight.ink)
    }

    private var warning: String? {
        if WakeStore.shared.recoveryFailed { return String(localized: "iOS konnte den Ersatzalarm nicht bestätigen.") }
        switch ringer.problem {
        case .zeroVolume: return String(localized: "Medienlautstärke auf null. Bitte lauter stellen.")
        case .interrupted: return String(localized: "Audio unterbrochen. Der Wecker bleibt aktiv.")
        case .unavailable: return String(localized: "Ton nicht verfügbar. Erneuter Versuch läuft.")
        case .ready, nil: return nil
        }
    }

    private var level: some View {
        HStack(spacing: 10) {
            ZStack {
                if ringer.quiet {
                    Circle().stroke(Daylight.nightHint.opacity(0.25), lineWidth: 3)
                    Circle().trim(from: 0, to: ringer.remaining / WakeSignal.quietDuration)
                        .stroke(Daylight.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .linear(duration: 0.125), value: ringer.remaining)
                    Image(systemName: "speaker.slash.fill").font(.system(size: 14))
                } else if ringer.problem != nil {
                    Image(systemName: "speaker.slash.fill").font(.title3)
                } else {
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(1...4, id: \.self) { step in
                            Capsule().fill(step <= ringer.stage ? Daylight.gold : Daylight.nightHint.opacity(0.35))
                                .frame(width: 4, height: CGFloat(step * 6 + 4))
                        }
                    }
                }
            }
            .foregroundStyle(Daylight.gold)
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)
            Text(status).font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("wake.sound.status")
        }
    }

    private var pauseLabel: String {
        if !ringer.quiet { return String(localized: "5 s Ruhe") }
        return !preview && ringer.problem == nil ? String(localized: "Ton an") : String(localized: "Fortsetzen")
    }

    private var pause: some View {
        Button {
            if ringer.quiet { ringer.resume() } else { ringer.silenceBriefly() }
        } label: {
            HStack(spacing: 7) {
                if !textSize.isAccessibilitySize && ringer.problem == nil {
                    Image(systemName: ringer.quiet ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .accessibilityHidden(true)
                }
                Text(pauseLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.bold()).multilineTextAlignment(.center)
            .foregroundStyle(Daylight.ink)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(minHeight: 48)
            .background(Daylight.gold, in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wake.sound.pause")
    }
}
