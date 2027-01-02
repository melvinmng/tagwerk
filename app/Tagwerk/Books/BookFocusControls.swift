import SwiftUI
import TagwerkCore

struct BookFocusControls: View {
    @Environment(AppEnvironment.self) private var environment
    let book: ReadingBook
    let day: PlanDay
    @Binding var failure: BookLibrary.UpdateFailure?

    private var focus: FocusTimerModel { environment.focus }

    var body: some View {
        let id = environment.books.readingFocusID(for: book.id)
        let previous = id.flatMap { try? focus.readingSeconds(for: $0) }
        if id != nil, previous == nil {
            Text("Lesezeit konnte nicht geladen werden. Versuche es erneut.").foregroundStyle(.redText)
        }
        if let id, let session = focus.session, session.readingID == id {
            activeTimer(session, previous: previous)
            Button("Fokus-Timer öffnen") { focus.isPresented = true }
                .bookAction("timer", for: book)
            Button("Lesefokus stoppen") {
                Task {
                    guard focus.session?.id == session.id else { return }
                    await focus.stop()
                }
            }
            .bookAction("stopFocus", for: book)
        } else {
            if let previous, previous > 0 { duration(previous) }
            if focus.isRunning || focus.pendingStart != nil {
                Text("Ein anderer Fokus läuft.").foregroundStyle(.secondaryText)
            } else if let minutes = book.readingTimerMinutes {
                Button("Lesefokus starten · \(minutes) Min.") { Task { await start() } }
                    .bookAction("focus", for: book)
            }
            if id != nil {
                Button("Lesezeit verwerfen", role: .destructive) { discard() }
                    .bookAction("discardTime", for: book)
            }
        }
        if id != nil {
            Text("Beim Speichern der gelesenen Seiten zählt nur die Lesezeit ohne Pausen.")
                .font(.footnote).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func activeTimer(_ session: FocusTimerModel.Session, previous: Int?) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let snapshot = FocusTimerRules.snapshot(of: session.state, at: context.date)
            VStack(alignment: .leading, spacing: 6) {
                if snapshot.phase == .finished {
                    Text("Fokuszeit vorbei")
                } else if snapshot.isPaused {
                    Text("Pausiert")
                } else {
                    Text("Lesefokus · noch \(FocusTimerText.spoken(snapshot.remainingSeconds))")
                }
                if let previous {
                    let (total, overflow) = previous.addingReportingOverflow(snapshot.focusedSeconds)
                    if !overflow { duration(total) }
                }
                FocusShieldStatus(shield: focus.shield, date: context.date)
                if snapshot.phase != .finished {
                    Button {
                        Task {
                            guard focus.session?.id == session.id else { return }
                            if snapshot.isPaused { await focus.resume() } else { await focus.pause() }
                        }
                    } label: {
                        Group {
                            if snapshot.isPaused { Text("Lesefokus fortsetzen") } else { Text("Lesefokus pausieren") }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .bookAction(snapshot.isPaused ? "resumeFocus" : "pauseFocus", for: book)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func duration(_ seconds: Int) -> some View {
        Text("Lesezeit · \(FocusTimerText.spoken(seconds))")
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityValue(Text(verbatim: book.title))
            .accessibilityIdentifier("books.time.\(book.id)")
    }

    private func discard() {
        do { try environment.books.setReadingFocusID(nil, for: book) }
        catch { failure = error }
    }

    private func start() async {
        do { try await environment.books.startReading(book, on: day) }
        catch { failure = error }
    }
}
