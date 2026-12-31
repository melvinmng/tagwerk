import Combine
import SwiftUI
import UIKit
import TagwerkCore

/// One protected destination, including both forms. Only the generic title survives concealment.
/// Drafts live outside the protected subtree so a background lock does not discard unsaved work.
struct DecisionsPage: View {
    private enum Screen { case history, create, detail, review }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    var initialCardID: UUID? = nil
    @State private var didOpenInitialCard = false
    @State private var screen: Screen = .history
    @State private var selected: DecisionCard?
    @State private var selectedRevision = 0
    @State private var draft = DecisionDraft(reviewDay: PlanDay(date: UITestMode.now(), calendar: .tagwerk))
    @State private var initialDraft: DecisionDraft?
    @State private var review = DecisionReviewDraft()
    @State private var discard = false
    @State private var writeFailed = false
    @State private var authenticationFailed = false

    private var lock: DecisionLock { environment.decisionLock }
    private var calendar: Calendar { environment.planning.calendar }
    private var today: PlanDay { PlanDay(date: UITestMode.now(), calendar: calendar) }

    var body: some View {
        ZStack {
            if !lock.moduleEnabled {
                Text("Dieses Modul ist deaktiviert.")
            } else if scenePhase != .active {
                Color(.systemBackground).ignoresSafeArea().accessibilityHidden(true)
            } else if !lock.canRead {
                ScrollView {
                    VStack(spacing: 16) {
                        Label("Entscheidungen gesperrt", systemImage: "lock.fill").font(.headline)
                        Button("Entsperren") { authenticate() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(lock.checking)
                            .accessibilityIdentifier("decision.unlock")
                    }
                    .padding()
                }
            } else if let selected, selectedRevision != lock.externalRevision {
                // Recheck only after unlocking. An unrelated sync must not discard a review draft.
                ProgressView()
                    .onAppear {
                        if (try? environment.decisions.isCurrent(selected)) == true {
                            selectedRevision = lock.externalRevision
                        } else {
                            showHistory()
                        }
                    }
            } else {
                content
                    .privacySensitive()
                    .autocorrectionDisabled()
                    .navigationBarBackButtonHidden(screen != .history)
                    .toolbar {
                        if screen != .history {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    if hasEdits { discard = true } else { goBack() }
                                } label: {
                                    Label("Zurück", systemImage: "chevron.backward")
                                }
                                .accessibilityIdentifier("decision.back")
                            }
                        }
                        if lock.enabled {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button { lock.lockNow() } label: { Label("Jetzt sperren", systemImage: "lock.fill") }
                                    .accessibilityIdentifier("decision.lock")
                            }
                        }
                    }
                    .alert("Entwurf verwerfen?", isPresented: $discard) {
                        Button("Entwurf verwerfen", role: .destructive) { goBack() }
                        Button("Weiterbearbeiten", role: .cancel) {}
                    }
                    .alert("Änderung nicht gespeichert", isPresented: $writeFailed) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text("Prüfe deine Eingaben oder öffne die Karte erneut.")
                    }
            }
        }
        .navigationTitle("Entscheidungen")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: lock.externalRevision) { discard = false }
        .onChange(of: lock.canRead && scenePhase == .active, initial: true) { _, visible in
            guard visible, !didOpenInitialCard, let initialCardID else { return }
            if let card = try? environment.decisions.cards().first(where: { $0.id == initialCardID }) {
                didOpenInitialCard = true
                selected = card
                selectedRevision = lock.externalRevision
                screen = .detail
            }
        }
        .onDisappear { lock.lockNow() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            lock.lockNow()
        }
        .alert("Geräteprüfung fehlgeschlagen", isPresented: $authenticationFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Prüfe den Gerätecode und versuche es erneut.")
        }
    }

    @ViewBuilder private var content: some View {
        switch screen {
        case .history:
            DecisionHistory(create: {
                draft = DecisionDraft(reviewDay: today.adding(days: 30, calendar: calendar))
                initialDraft = draft
                screen = .create
            }, open: { card in
                selected = card
                selectedRevision = lock.externalRevision
                screen = .detail
            }, setProtection: { authenticate(settingProtectionTo: $0) })
        case .create:
            DecisionEditor(draft: $draft, today: today, calendar: calendar) { card in
                perform { try environment.decisions.create(card) }
            }
        case .detail:
            if let selected {
                DecisionDetail(card: selected, calendar: calendar, startReview: {
                    review = DecisionReviewDraft()
                    screen = .review
                }, delete: {
                    perform { try environment.decisions.delete(selected) }
                })
            }
        case .review:
            if let selected {
                DecisionReviewEditor(card: selected, draft: $review) { result in
                    perform { try environment.decisions.complete(selected, with: result) }
                }
            }
        }
    }

    private var hasEdits: Bool {
        (screen == .create && draft != initialDraft) || (screen == .review && review != DecisionReviewDraft())
    }

    private func goBack() {
        review = DecisionReviewDraft()
        if screen == .review {
            screen = .detail
        } else {
            showHistory()
        }
    }

    private func showHistory() {
        if didOpenInitialCard {
            dismiss()
            return
        }
        initialDraft = nil
        draft = DecisionDraft(reviewDay: today)
        review = DecisionReviewDraft()
        selected = nil
        screen = .history
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            showHistory()
        } catch {
            writeFailed = true
        }
    }

    private func authenticate(settingProtectionTo value: Bool? = nil) {
        Task {
            if !(await lock.authenticate(settingProtectionTo: value)) && scenePhase == .active {
                authenticationFailed = true
            }
        }
    }
}
