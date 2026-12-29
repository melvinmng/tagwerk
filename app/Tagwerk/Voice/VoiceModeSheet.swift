import AIKit
import SwiftUI
import TagwerkCore

/// The voice mode inside the chat sheet (mockup SP5a): state line, the last exchange, an open action card,
/// and "Pause"/"Unterbrechen", "Tippen", "Verlauf". The sheet sits at half height over the calendar.
struct VoiceModePanel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    let assistant: AssistantModel
    let contextText: String
    /// At full height the chat above shows the history; the panel then only shows state and controls.
    var showsExchange = true
    /// "Verlauf": pull the sheet to full height.
    let onShowHistory: () -> Void
    @State private var confirmingGoal: ToolCall?

    private var mode: VoiceModeController { environment.voiceMode }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        statusLine
                        controls
                        if showsExchange { exchange }
                    }
                    .padding()
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    statusLine
                    if showsExchange {
                        ScrollView { exchange }
                            .id(assistant.conversation?.pendingActions.first?.id)
                    }
                    controls
                }
                .padding()
            }
        }
        .accessibilityElement(children: .contain)
        .confirmationDialog("Trotzdem übernehmen?", isPresented: Binding(get: { confirmingGoal != nil }, set: { if !$0 { confirmingGoal = nil } }),
                            titleVisibility: .visible, presenting: confirmingGoal) { call in
            Button("Trotzdem übernehmen", role: .destructive) { Task { await assistant.confirm(call, acknowledgedWarning: true) } }
        } message: { call in
            Text(assistant.goalCardContent(for: call)?.warning ?? "")
        }
    }

    private var exchange: some View {
        VStack(alignment: .leading, spacing: 10) {
            pendingCards
            lastExchange
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Label("Sprechmodus", systemImage: "sparkles").font(.headline)
                Text(contextText).font(.caption).foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button("Beenden") { mode.end() }
                .buttonStyle(.bordered).frame(minHeight: 44).layoutPriority(1)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch mode.phase {
        case .starting:
            status(String(localized: "Startet …"), symbol: "mic", tint: .secondaryText)
        case .listening:
            VStack(alignment: .leading, spacing: 6) {
                status(mode.machine.openCards.isEmpty ? String(localized: "Hört zu … · auf dem iPhone")
                                                       : String(localized: "Hört zu … · sag ja, nein oder was anders sein soll"),
                       symbol: "waveform", tint: .redText)
                heardText
                LevelMeter(level: mode.level)
            }
        case .countdown:
            VStack(alignment: .leading, spacing: 6) {
                heardText
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    WrappingRowLayout(spacing: 6) {
                        Label("Sendet in \(mode.remaining()) s", systemImage: "timer").font(.subheadline).foregroundStyle(.secondaryText)
                        reviewButton
                    }
                }
            }
        case .finalizing:
            VStack(alignment: .leading, spacing: 6) {
                heardText
                WrappingRowLayout(spacing: 6) {
                    Label("Sendet …", systemImage: "arrow.up.circle").font(.subheadline).foregroundStyle(.secondaryText)
                    reviewButton
                }
            }
        case .sending:
            status(String(localized: "Sendet an ChatGPT …"), symbol: "arrow.up.circle", tint: .secondaryText)
        case .speaking:
            status(String(localized: "ChatGPT spricht … · Mikrofon aus"), symbol: "speaker.wave.2", tint: .accentColor)
        case .tone:
            status(String(localized: "Gleich hört Tagwerk wieder zu"), symbol: "bell", tint: .secondaryText)
        case .confirming:
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                WrappingRowLayout(spacing: 6) {
                    Label("Wird in \(mode.remaining()) s ausgeführt", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.assistantAccent)
                    Button("Abbrechen") { mode.cancelConfirmation() }.buttonStyle(.borderedProminent)
                }
            }
        case .paused(let reason):
            status(Self.text(reason), symbol: "pause.circle", tint: .orangeText)
        case .idle, .ended:
            EmptyView()
        }
    }

    private var heardText: some View {
        let text = mode.machine.text
        return Text(text.isEmpty ? String(localized: "Sprich jetzt.") : text)
            .font(.title3)
            .foregroundStyle(text.isEmpty ? Color.secondaryText : Color.primary)
            .lineLimit(4)
            .truncationMode(.head)
    }

    private func status(_ text: String, symbol: String, tint: Color) -> some View {
        Label(text, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
    }

    /// The last user message and answer, like the mockup's "Du" and "ChatGPT" rows.
    @ViewBuilder
    private var lastExchange: some View {
        let messages = assistant.conversation?.messages ?? []
        if let user = messages.last(where: { if case .user = $0.content { true } else { false } }),
           case .user(let text) = user.content {
            VStack(alignment: .leading, spacing: 2) {
                Text("Du").font(.caption).foregroundStyle(.secondaryText)
                Text(text)
            }
            let answers = messages.filter { $0.id > user.id }
            ForEach(answers) { message in
                if case .assistant(let answer) = message.content {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ChatGPT").font(.caption).foregroundStyle(.secondaryText)
                        SpokenAnswerText(id: "message-\(message.id)", text: answer)
                    }
                }
            }
        }
        if let streaming = assistant.conversation?.streamingText, !streaming.isEmpty {
            ChatMarkdownView(text: streaming, isStreaming: true).equatable().foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder
    private var pendingCards: some View {
        let busy = assistant.conversation?.isBusy == true
        ForEach(assistant.conversation?.pendingActions ?? [], id: \.id) { call in
            let card = assistant.describe(call, isOpen: true)
            ActionCardView(card: card, status: .pending, time: nil,
                           onConfirm: { if card.asksTwice { confirmingGoal = call } else { Task { await assistant.confirm(call) } } },
                           onDecline: { Task { await assistant.decline(call) } },
                           canConfirm: !card.blocksConfirmation && !busy,
                           isBusy: busy)
        }
    }

    private var reviewButton: some View {
        Button("Pausieren und prüfen") { mode.doNotSend() }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("Nicht senden. Text im Chatentwurf prüfen.")
    }

    private var reviewingSpeech: Bool {
        switch mode.phase {
        case .countdown, .finalizing: true
        default: false
        }
    }

    private var canSwitchLanguage: Bool {
        switch mode.phase {
        case .idle, .ended, .finalizing, .confirming: false
        case .starting, .listening, .countdown, .sending, .speaking, .tone, .paused: true
        }
    }

    private var controls: some View {
        WrappingRowLayout(spacing: 8) {
            primaryControl
            if canSwitchLanguage {
                LanguageChip(language: mode.machine.language, style: typeSize >= .xLarge ? .short : .named) {
                    mode.switchLanguage()
                }
                .accessibilityIdentifier("voiceMode.language")
            }
            if !reviewingSpeech {
                Button { mode.typeInstead() } label: { Label("Tippen", systemImage: "keyboard") }
                    .buttonStyle(.bordered)
            }
            Button(action: onShowHistory) { Label("Verlauf", systemImage: "text.bubble") }
                .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var primaryControl: some View {
        switch mode.phase {
        case .speaking:
            Button { mode.interrupt() } label: { Label("Unterbrechen", systemImage: "stop.fill") }
                .buttonStyle(.borderedProminent)
        case .paused:
            Button { mode.resume() } label: { Label("Weiter", systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
        case .starting, .listening:
            Button { mode.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                .buttonStyle(.bordered)
        default:
            EmptyView()
        }
    }

    static func text(_ reason: VoiceModeMachine.PauseReason) -> String {
        switch reason {
        case .user: String(localized: "Pausiert")
        case .silence: String(localized: "Pausiert, nichts gehört")
        case .offline: String(localized: "Keine Verbindung · pausiert")
        case .failed: String(localized: "Das hat nicht geklappt · pausiert")
        }
    }
}

/// The one-time explanation before the first voice mode (SP5, "Der erste Start zeigt einmal, was der Modus tut").
struct VoiceModeExplanation: View {
    let onStart: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Sprechmodus", systemImage: "waveform")
                .font(.headline).foregroundStyle(.assistantAccent)
            Text("Tagwerk hört zu und sendet, was du sagst, nach einer kurzen Pause an ChatGPT. Mit „Pausieren und prüfen“ stoppst du den Versand und öffnest den Entwurf. Die Antwort wird vorgelesen, danach hört Tagwerk wieder zu.")
                .font(.footnote).foregroundStyle(.secondaryText)
            Text("Der Ton wird auf dem iPhone in Text umgewandelt. Änderungen führt Tagwerk erst aus, wenn du sie bestätigst.")
                .font(.footnote).foregroundStyle(.secondaryText)
            ActionGridLayout {
                Button(action: onCancel) {
                    Text("Abbrechen").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
                Button(action: onStart) {
                    Text("Starten").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
