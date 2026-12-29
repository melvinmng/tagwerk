import Foundation
import Observation
import TagwerkCore

/// The state of the sheet "Übersetzung" for "Artikel übersetzen" (plan ki-vorschlaege-anpassen, task D5): the changes with their
/// marks, the names the user typed over, the checkmarks, the follow-up and "Rückgängig". The plan of the request stays with the
/// model, so a follow-up sends the same names again (AN7b) and every answer is checked against them like the first one.
@MainActor
@Observable
final class ShoppingTranslationDraft {
    typealias Change = ShoppingTranslationPlan.Change
    typealias Reviser = @MainActor (_ plan: ShoppingTranslationPlan, _ language: VoiceLanguage, _ current: [Change], _ pinned: Set<String>,
                                    _ focus: String?, _ comment: String) async throws -> [Change]

    let plan: ShoppingTranslationPlan
    let language: VoiceLanguage
    let followUp: PreviewFollowUpModel<Change>
    /// Rows the user unchecked.
    private(set) var deselected: Set<String> = []
    /// The name keys of every open item; a name that lands on one of them is blocked, like in the first answer.
    @ObservationIgnored private let openKeys: Set<String>
    @ObservationIgnored private let initiallyBlocked: [String: Change]
    @ObservationIgnored private let reviser: Reviser?

    init(changes: [Change], plan: ShoppingTranslationPlan, language: VoiceLanguage, openKeys: Set<String>, reviser: Reviser?) {
        self.plan = plan
        self.language = language
        self.openKeys = openKeys
        initiallyBlocked = Dictionary(uniqueKeysWithValues: changes.filter { $0.blocked != nil }.map { ($0.id, $0) })
        self.reviser = reviser
        followUp = PreviewFollowUpModel(items: changes)
    }

    var hasFollowUp: Bool { reviser != nil }
    var changes: [Change] { followUp.items }

    /// What "Übernehmen" writes: the checked rows that are not blocked, with the names as they are now.
    var selected: [Change] { ShoppingTranslationModel.selection(changes, deselected: deselected) }

    func toggle(_ id: String) {
        if deselected.contains(id) { deselected.remove(id) } else { deselected.insert(id) }
    }

    // MARK: Changing by hand

    /// A conflict caused by a manual edit can be corrected in place.
    func canRename(_ change: Change) -> Bool {
        initiallyBlocked[change.id] == nil && (change.blocked == nil || followUp.mark(of: change.id) == .byUser)
    }

    /// Accepts a single-line name within the shared shopping limit. Stores conflicting edits for correction.
    @discardableResult
    func rename(_ id: String, to text: String) -> Bool {
        guard var change = changes.first(where: { $0.id == id }), canRename(change) else { return false }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(where: \.isNewline), name.count <= ShoppingInputParser.maxNameLength else { return false }
        let key = ShoppingName.key(name)
        guard !key.isEmpty, key != ShoppingName.key(change.oldName) else { return false }
        if name == change.newName && change.blocked == nil { return true }
        change.newName = name
        change.blocked = conflict(for: change, key: key, allowingGroupedItems: false)
        followUp.edit(change)
        return true
    }

    private func conflict(for change: Change, key: String, allowingGroupedItems: Bool) -> ShoppingTranslationPlan.Blocked? {
        if openKeys.contains(key) { return .alreadyOnList }
        let oldKey = ShoppingName.key(change.oldName)
        let duplicate = changes.contains { other in
            other.id != change.id && other.blocked == nil && ShoppingName.key(other.newName) == key
                && (!allowingGroupedItems || ShoppingName.key(other.oldName) != oldKey)
        }
        return duplicate ? .sameTranslationTwice : nil
    }

    // MARK: Follow-up

    func send(_ comment: String) async {
        guard let reviser else { return }
        await followUp.send(comment, using: { [weak self] request in
            guard let self else { throw CancellationError() }
            var focus: String?
            if case .one(let id) = request.scope { focus = id }
            let revised = try await reviser(self.plan, self.language, request.items, Set(request.pinned), focus, request.comment)
            let answer = self.checkedReply(revised, focus: focus)
            return .init(items: answer, message: answer == request.items ? String(localized: "Keine Änderung.") : String(localized: "Übersetzung überarbeitet."))
        }, failure: { ($0 as? ShoppingTranslator.Failure ?? .failed).message })
    }

    private func checkedReply(_ revised: [Change], focus: String?) -> [Change] {
        if let focus {
            guard initiallyBlocked[focus] == nil, var change = revised.first(where: { $0.id == focus }) else { return changes }
            // A scoped reply replaces only one row, so check against the proposals that remain in the sheet.
            if change.blocked == nil {
                change.blocked = conflict(for: change, key: ShoppingName.key(change.newName), allowingGroupedItems: true)
            }
            return changes.map { $0.id == focus ? change : $0 }
        }

        let answeredIDs = Set(revised.map(\.id))
        let omittedBlocked = changes.filter { initiallyBlocked[$0.id] != nil && !answeredIDs.contains($0.id) }
        return revised.map { initiallyBlocked[$0.id] ?? $0 } + omittedBlocked
    }
}
