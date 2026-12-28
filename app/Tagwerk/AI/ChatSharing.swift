import Foundation
import Observation
import SwiftUI

enum ChatArea: String, CaseIterable, Identifiable {
    case nutrition, training, weight, habits, routines, focus, tasks, calendar, shopping, notes, repository, jira, goalPackage
    case nutritionReview, mealDetails, projectSummary
    var id: String { rawValue }

    var title: String {
        switch self {
        case .nutrition: String(localized: "Ernährung und Trinkmenge")
        case .nutritionReview: String(localized: "Ernährungsbilanz")
        case .mealDetails: String(localized: "Mahlzeitendetails")
        case .projectSummary: String(localized: "Projektstand")
        case .training: String(localized: "Training und Aktivitätsziele")
        case .weight: String(localized: "Lokale Gewichtseinträge")
        case .habits: String(localized: "Manuelle Gewohnheiten")
        case .routines: String(localized: "Tagesstart und Tagesabschluss")
        case .focus: String(localized: "Fokuszeiten")
        case .tasks: String(localized: "Aufgaben und verknüpfte Issues")
        case .calendar: String(localized: "Kalender")
        case .shopping: String(localized: "Einkaufsliste")
        case .notes: String(localized: "Notizen")
        case .repository: String(localized: "GitHub-Repositories")
        case .jira: String(localized: "Jira Cloud")
        case .goalPackage: String(localized: "Ausgewählte Daten zur Zielplanung")
        }
    }

    var isSummary: Bool {
        switch self {
        case .nutritionReview, .mealDetails, .projectSummary: true
        default: false
        }
    }

    var futureScope: String? {
        switch self {
        case .nutritionReview:
            String(localized: "Auch bei künftigen Fragen höchstens 31 Tage und ein Nährwert oder die Trinkmenge, als Summe, Tagesverlauf oder Vergleich mit dem Proteinziel.")
        case .mealDetails:
            String(localized: "Auch bei künftigen Fragen höchstens fünf Mahlzeiten aus sieben Tagen und ein Nährwert. Keine Namen, Zutaten, Uhrzeiten oder Fotos.")
        case .projectSummary:
            String(localized: "Auch bei künftigen Fragen nur Zahlen zu einem genannten Projekt. Keine Aufgabentitel, Personen, Notizen oder Links.")
        default: nil
        }
    }

    /// A refusal applies to other ways of retrieving the same data, even with an older permanent grant.
    var overlappingAreas: Set<ChatArea> {
        switch self {
        case .nutritionReview, .mealDetails:
            [.nutritionReview, .mealDetails, .nutrition, .goalPackage]
        case .nutrition, .goalPackage: [self, .nutritionReview, .mealDetails]
        case .projectSummary:
            [.projectSummary, .tasks, .repository, .jira]
        case .tasks, .repository, .jira: [self, .projectSummary]
        default: [self]
        }
    }
}

@Observable @MainActor
final class ChatSharing {
    enum Choice { case deny, once, always }
    struct Request: Identifiable {
        let id = UUID()
        let area: ChatArea
        let detail: String
        let question: String
    }

    private let defaults: UserDefaults
    private let key = "chat.allowedAreas.v1"
    private(set) var allowed: Set<ChatArea>
    private(set) var pending: Request?
    private(set) var generation = 0
    private var denied = Set<ChatArea>()
    private var requestedSummaries = Set<ChatArea>()
    private var question = ""
    private(set) var active = false
    @ObservationIgnored private var continuation: CheckedContinuation<Bool, Never>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        allowed = Set((defaults.stringArray(forKey: key) ?? []).compactMap(ChatArea.init))
    }

    func begin(_ text: String) {
        cancel()
        question = text
        denied.removeAll()
        requestedSummaries.removeAll()
        active = true
    }

    func cancel() {
        active = false
        generation += 1
        question = ""
        if let pending { answer(.deny, id: pending.id) }
    }

    func denyForCurrentQuestion(_ area: ChatArea) { denied.insert(area) }

    func permitsRead(_ area: ChatArea) -> Bool {
        active && area.overlappingAreas.isDisjoint(with: denied)
    }

    func mentionsProject(_ name: String) -> Bool {
        // A substring of a longer project or repository name is not an explicit selection.
        guard !name.isEmpty else { return false }
        let literal = NSRegularExpression.escapedPattern(for: name)
        let expression = #"(?<![\p{L}\p{N}\p{M}_/-])"# + literal + #"(?![\p{L}\p{N}\p{M}_/-])"#
        return question.range(of: expression, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func revoke(_ area: ChatArea) {
        allowed.remove(area)
        defaults.set(allowed.map(\.rawValue), forKey: key)
        cancel()
    }

    func reset() {
        allowed.removeAll()
        defaults.removeObject(forKey: key)
        cancel()
    }

    func authorize(_ area: ChatArea, detail: String) async -> Bool {
        guard permitsRead(area), !Task.isCancelled, pending == nil else { return false }
        // A series of smaller calls must not silently expand the scope shown for one question.
        if area.isSummary, !requestedSummaries.insert(area).inserted { return false }
        if allowed.contains(area) { return true }
        let request = Request(area: area, detail: detail, question: question)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in
                continuation = reply
                pending = request
            }
        } onCancel: {
            Task { @MainActor in self.answer(.deny, id: request.id) }
        }
    }

    func answer(_ choice: Choice, id: UUID) {
        guard let request = pending, request.id == id else { return }
        switch choice {
        case .deny: denied.insert(request.area)
        case .once: break
        case .always:
            allowed.insert(request.area)
            defaults.set(allowed.map(\.rawValue), forKey: key)
        }
        let reply = continuation
        pending = nil
        continuation = nil
        reply?.resume(returning: choice != .deny)
    }
}

struct ChatSharingPrompt: View {
    let sharing: ChatSharing
    let request: ChatSharing.Request

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Label(request.area.title, systemImage: "lock.shield").font(.headline)
                    Text("Diese Daten mit ChatGPT teilen?").font(.title2.bold())
                    Text(request.detail)
                    if let limits = request.area.futureScope {
                        Text(limits).font(.footnote).foregroundStyle(.secondaryText)
                    }
                    Text("Für deine Frage").font(.subheadline.bold()).foregroundStyle(.secondaryText)
                    Text(verbatim: request.question).italic()
                    Text("„Immer erlauben“ gilt nur für diesen Bereich bei deinen Chat-Anfragen. Unter Einstellungen › KI kannst du die Freigabe widerrufen.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { sharing.answer(.once, id: request.id) } label: {
                Text("Einmal erlauben").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("Immer erlauben") { sharing.answer(.always, id: request.id) }
            Button("Ablehnen", role: .cancel) { sharing.answer(.deny, id: request.id) }
        }.padding().presentationDetents([.fraction(0.7), .large]).interactiveDismissDisabled()
    }
}

struct ChatSharingSettings: View {
    let sharing: ChatSharing
    var body: some View {
        List {
            Section {
                ForEach(ChatArea.allCases) { area in
                    HStack {
                        Text(area.title)
                        Spacer()
                        if sharing.allowed.contains(area) {
                            Button("Widerrufen", role: .destructive) { sharing.revoke(area) }
                        } else {
                            Text("Nachfragen").foregroundStyle(.secondaryText)
                        }
                    }
                }
            } footer: {
                Text("Dauerhafte Freigaben erteilst du im Chat. Gerätesperren und weitere Einwilligungen gelten weiterhin.")
            }
        }.navigationTitle("Chat-Freigaben")
    }
}
