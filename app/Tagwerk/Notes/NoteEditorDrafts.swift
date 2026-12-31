import Foundation

/// Unresolved text stays on this device. One file per note keeps unrelated drafts out of memory.
@MainActor
final class NoteEditorDrafts {
    private let directory: URL?
    private var loaded: Set<UUID> = []
    private var unsaved: Set<UUID> = []
    private var versions: [UUID: [String]] = [:]

    init(directory: URL?) {
        self.directory = directory
    }

    /// Never replace an unreadable file. Merge any edits made while file protection prevented access.
    func prepare(_ id: UUID) -> Bool {
        guard let directory else { return true }
        if !loaded.contains(id) {
            do {
                let data = try Data(contentsOf: directory.appending(path: id.uuidString))
                let saved = try JSONDecoder().decode([String].self, from: data)
                let pending = versions[id] ?? []
                versions[id] = saved + pending.filter { !saved.contains($0) }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // A note without an unresolved edit has no file.
            } catch {
                return false
            }
            loaded.insert(id)
        }
        if unsaved.contains(id) { persist(id) }
        return true
    }

    func retain(_ text: String, for id: UUID) {
        let readable = prepare(id)
        guard versions[id]?.contains(text) != true else { return }
        versions[id, default: []].append(text)
        unsaved.insert(id)
        if readable { persist(id) }
    }

    func draft(for id: UUID, preferring local: String) -> String? {
        guard let drafts = versions[id] else { return nil }
        return drafts.contains(local) ? local : drafts.first
    }

    @discardableResult
    func remove(_ text: String, for id: UUID) -> Bool {
        guard let previous = versions[id], previous.contains(text) else { return true }
        versions[id]?.removeAll { $0 == text }
        if versions[id]?.isEmpty == true { versions[id] = nil }
        persist(id)
        // Do not report a discarded version as gone if it could reappear on the next launch.
        if unsaved.contains(id) {
            versions[id] = previous
            return false
        }
        return true
    }

    func delete(_ id: UUID) {
        versions[id] = nil
        persist(id)
        loaded.remove(id)
    }

    func canPrune(_ id: UUID) -> Bool {
        prepare(id) && versions[id] == nil && !unsaved.contains(id)
    }

    func isTemporary(_ id: UUID) -> Bool {
        directory == nil || unsaved.contains(id)
    }

    private func persist(_ id: UUID) {
        guard var directory else {
            unsaved.remove(id)
            return
        }
        let url = directory.appending(path: id.uuidString)
        do {
            if let drafts = versions[id] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.protectionKey: FileProtectionType.complete])
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                try JSONEncoder().encode(drafts).write(to: url, options: [.atomic, .completeFileProtection])
            } else {
                do {
                    try FileManager.default.removeItem(at: url)
                } catch let error as CocoaError where error.code == .fileNoSuchFile {
                    // Already removed.
                }
            }
            unsaved.remove(id)
        } catch {
            unsaved.insert(id)
        }
    }
}
