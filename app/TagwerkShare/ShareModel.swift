import Foundation
import ImageIO
import Observation
import os
import TagwerkCore
import UIKit

/// The state of the share sheet: reads the shared content, lets the user choose the target and check the title, and writes
/// the item into the inbox of the App Group. The text goes along unchanged. It makes no network call and reads neither the keychain nor the store.
@MainActor
@Observable
final class ShareModel: SharePresentation {
    private(set) var state: SharePresentationState = .loading
    private(set) var payload: SharePayload?
    private(set) var thumbnail: UIImage?
    var target: ShareTarget = .task
    var title = ""

    private var extracted: ExtractedShare?
    private var shortened = false
    private var textBudget: Int { SharePayload.textBudget(availableBytes: os_proc_available_memory()) }
    private var isFinished = false
    private let extensionContext: NSExtensionContext?
    private let inboxDirectory: () -> URL?

    init(extensionContext: NSExtensionContext?, inboxDirectory: @escaping () -> URL? = ShareModel.appGroupInbox) {
        self.extensionContext = extensionContext
        self.inboxDirectory = inboxDirectory
    }

    /// `<App Group>/Library/Application Support/ShareInbox`; the identifier comes from Info.plist, never from code.
    nonisolated static func appGroupInbox() -> URL? {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: WidgetSnapshot.appGroupInfoKey) as? String,
              identifier.hasPrefix("group."), !identifier.contains("$("),
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else { return nil }
        return ShareInbox.defaultDirectory(in: container)
    }

    var fileNames: [String] { extracted?.files.map(\.name) ?? [] }

    // MARK: Loading

    func load() async {
        guard state == .loading else { return }
        guard inboxDirectory() != nil else {
            state = .failed(String(localized: "Tagwerk kann gerade nichts übernehmen."))
            return
        }
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        do {
            var result = try await ShareExtractor.extract(from: items)
            let prepared = SharePayload.classifyForInbox(result.parts, budget: textBudget)
            result.parts.removeAll()
            shortened = prepared.shortened
            guard var classified = prepared.payload else {
                try? FileManager.default.removeItem(at: result.directory)
                throw ShareExtractionError.nothingShared
            }
            classified.mail = result.mail
            if let mail = result.mail, !mail.subject.isEmpty { classified.title = mail.subject }
            extracted = result
            payload = classified
            target = classified.suggestedTarget
            title = classified.title
            thumbnail = result.files.first.flatMap { Self.thumbnail(of: $0.url) }
            state = .ready
        } catch ShareExtractionError.tooLarge {
            state = .failed(String(localized: "Zu groß für Tagwerk (höchstens 25 MB)"))
        } catch {
            state = .failed(String(localized: "Es gab nichts zum Sichern."))
        }
    }

    // MARK: Saving

    func save(confirmationDuration: Duration) async {
        guard canSave, let payload, let extracted else { return }
        guard let directory = inboxDirectory() else {
            state = .failed(String(localized: "Tagwerk kann gerade nichts übernehmen."))
            return
        }
        state = .saving
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText: String?
        do {
            cleanText = try payload.inboxText(for: target, shortened: shortened, budget: textBudget)
        } catch {
            try? FileManager.default.removeItem(at: extracted.directory)
            state = .failed(String(localized: "Dieser Text ist zum Teilen zu lang. Füge ihn direkt in die Einkaufsliste ein."))
            return
        }
        var mail = payload.mail
        if mail != nil, target == .mailTask { mail?.subject = cleanTitle }
        let item = ShareInboxItem(
            createdAt: Date(), target: target, title: cleanTitle, text: cleanText,
            url: payload.url, pageTitle: payload.pageTitle, mail: mail)
        let sources = (target == .note || target == .recipe) ? extracted.files : []
        let inbox = ShareInbox(directory: directory)
        do {
            try inbox.write(item, copying: sources)
            try? FileManager.default.removeItem(at: extracted.directory)
            state = .saved(target)
            // Allow time for reading the result with VoiceOver or larger text. A tap still closes it immediately.
            try? await Task.sleep(for: confirmationDuration)
            finish()
        } catch {
            // Nothing can be saved from this state again (`canSave` needs `.ready`), so the copied files must not stay behind.
            try? FileManager.default.removeItem(at: extracted.directory)
            state = .failed(String(localized: "Tagwerk kann gerade nichts übernehmen."))
        }
    }

    /// Closes the sheet after saving; safe to call twice (tap and timer).
    func finish() {
        guard !isFinished else { return }
        isFinished = true
        extensionContext?.completeRequest(returningItems: [])
    }

    func cancel() {
        if let directory = extracted?.directory { try? FileManager.default.removeItem(at: directory) }
        extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
    }

    // MARK: Thumbnail

    /// A small picture read through ImageIO, so the full image is never decoded (memory limit of the extension).
    private static func thumbnail(of url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 240]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
