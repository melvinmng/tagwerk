import Foundation
import SwiftData
import TagwerkCore

/// A manual link between a calendar event (occurrence) and a task.
/// Schema rule: later attributes must be optional or have a default value.
@Model
final class EventTaskLink {
    @Attribute(.unique) var eventKey: String
    var taskKey: String
    var createdAt: Date

    init(eventKey: String, taskKey: String, createdAt: Date = .now) {
        self.eventKey = eventKey
        self.taskKey = taskKey
        self.createdAt = createdAt
    }
}

@MainActor
final class EventLinkStore {
    static let didUnlink = Notification.Name("Tagwerk.EventLinkStore.didUnlink")
    private let context: ModelContext
    private let fetchLinks: (ModelContext) throws -> [EventTaskLink]
    private let saveContext: (ModelContext) throws -> Void
    private var lastKnownLinks: [String: TaskID] = [:]

    init(context: ModelContext,
         fetchLinks: @escaping (ModelContext) throws -> [EventTaskLink] = { try $0.fetch(FetchDescriptor<EventTaskLink>()) },
         saveContext: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.context = context
        self.fetchLinks = fetchLinks
        self.saveContext = saveContext
    }

    /// A transient read failure must not replace a manual match with a title match.
    func manualLinks() -> [String: TaskID] {
        _ = try? readLinks()
        return lastKnownLinks
    }

    private func readLinks() throws -> [EventTaskLink] {
        let records = try fetchLinks(context)
        lastKnownLinks = Dictionary(records.compactMap { record in
            TaskID(key: record.taskKey).map { (record.eventKey, $0) }
        }, uniquingKeysWith: { first, _ in first })
        return records
    }

    @discardableResult
    func link(eventID: String, to taskID: TaskID) -> Bool {
        change(eventID: eventID, to: taskID)
    }

    @discardableResult
    func unlink(eventID: String) -> Bool {
        change(eventID: eventID, to: nil)
    }

    private func change(eventID: String, to taskID: TaskID?) -> Bool {
        // Only a successful read can establish absence. Never write from the display cache.
        let records: [EventTaskLink]
        do {
            records = try readLinks()
        } catch {
            return false
        }
        let existing = records.first { $0.eventKey == eventID }
        let restore: () -> Void
        switch (existing, taskID) {
        case let (record?, id?):
            let previous = record.taskKey
            record.taskKey = id.key
            restore = { record.taskKey = previous }
        case let (nil, id?):
            let record = EventTaskLink(eventKey: eventID, taskKey: id.key)
            context.insert(record)
            restore = { self.context.delete(record) }
        case let (record?, nil):
            // Reinserting a deleted model does not reliably restore it to pending fetches.
            // A failed delete must leave the shared context and its other edits untouched.
            let writer = ModelContext(context.container)
            writer.autosaveEnabled = false
            do {
                guard let stored = try fetchLinks(writer).first(where: { $0.eventKey == eventID }),
                      stored.persistentModelID == record.persistentModelID,
                      stored.taskKey == record.taskKey else { return false }
                writer.delete(stored)
                try saveContext(writer)
            } catch {
                writer.rollback()
                return false
            }
            lastKnownLinks[eventID] = nil
            NotificationCenter.default.post(name: Self.didUnlink, object: context)
            return true
        case (nil, nil):
            return true
        }

        do {
            try saveContext(context)
            lastKnownLinks[eventID] = taskID
            return true
        } catch {
            // The context also holds unrelated edits and is observed by cloud sync.
            restore()
            return false
        }
    }
}
