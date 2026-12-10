import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers
import WebKit

/// The rendered Markdown of a note. It shows the HTML of `NoteHTMLRenderer` in a web view that can do almost nothing:
///
/// - JavaScript of the page is off.
/// - The page carries a Content Security Policy (`NoteHTMLRenderer.contentSecurityPolicy`).
/// - A content rule list blocks every load over http, https, ws, wss, ftp, data and blob.
/// - The page has no base URL and the web view only follows the links this view lets through: web, mail and phone
///   links open outside the app, attachments open in Quick Look, checkbox links flip the checkbox, table links open
///   the table editor.
/// - Images come from `tagwerk-attachment://<id>`, answered from `NoteAttachmentStore` and nowhere else; for a PDF the
///   answer is the picture of its first page.
struct NoteMarkdownView: UIViewRepresentable {
    let markdown: String
    let attachments: NoteAttachmentStore?
    /// The attachments of the note by ID: names links without a label and shows files as chips.
    var attachmentDisplays: [UUID: NoteAttachmentDisplay] = [:]
    let onToggleCheckbox: (Int) -> Void
    let onOpenAttachment: (UUID) -> Void
    /// A tap on text: the source line, or `nil` for "end of the note". Without it the page has no edit links.
    var onEdit: ((_ line: Int?) -> Void)?
    /// A tap the page did not answer: the fraction of the page height (stage B of the line mapping).
    var onUnansweredTap: ((_ fraction: Double) -> Void)?
    /// A tap on a table: its number among the tables of the note (`MarkdownTable.blocks`). Without it the tables have no links.
    var onEditTable: ((_ index: Int) -> Void)?
    /// Native context menu for a long press on a link of the page (attachments, checkboxes); `nil` shows none.
    var contextMenu: ((_ url: URL) -> UIMenu?)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(onToggleCheckbox: onToggleCheckbox, onOpenAttachment: onOpenAttachment)
        coordinator.onEdit = onEdit
        coordinator.onUnansweredTap = onUnansweredTap
        coordinator.onEditTable = onEditTable
        coordinator.contextMenu = contextMenu
        return coordinator
    }

    /// The configuration of the web view: no JavaScript, no stored website data, attachment images through the handler.
    /// The content rule list is added by the coordinator once it is compiled.
    static func makeConfiguration(attachments: NoteAttachmentStore?) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(AttachmentSchemeHandler(attachments: attachments), forURLScheme: HTMLSanitizer.imageScheme)
        return configuration
    }

    func makeUIView(context: Context) -> WKWebView {
        let handler = AttachmentSchemeHandler(attachments: attachments)
        context.coordinator.attachmentHandler = handler
        let configuration = Self.makeConfiguration(handler: handler)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        // Sees every tap without taking it from the page; the page answers links, the coordinator the rest.
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        webView.addGestureRecognizer(tap)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        // On, so WebKit asks the delegate for the menu of a link. Every menu of this view answers without a preview of the page
        // (see `contextMenuConfigurationFor`), and the page loads nothing.
        webView.allowsLinkPreview = true
        context.coordinator.webView = webView
        context.coordinator.linkProbe = { [weak webView] point in
            guard let webView else { return nil }
            return await Coordinator.pageLink(at: point, in: webView)
        }
        context.coordinator.installRules(on: configuration.userContentController)
        return webView
    }

    private static func makeConfiguration(handler: AttachmentSchemeHandler) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(handler, forURLScheme: HTMLSanitizer.imageScheme)
        return configuration
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onToggleCheckbox = onToggleCheckbox
        context.coordinator.onOpenAttachment = onOpenAttachment
        context.coordinator.onEdit = onEdit
        context.coordinator.onUnansweredTap = onUnansweredTap
        context.coordinator.onEditTable = onEditTable
        context.coordinator.contextMenu = contextMenu
        context.coordinator.attachmentHandler?.allowedAttachmentIDs = Set(attachmentDisplays.keys)
        let key = Coordinator.RenderKey(
            markdown: markdown,
            attachmentDisplays: attachmentDisplays,
            editLinks: onEdit != nil,
            tableLinks: onEditTable != nil,
            dynamicTypeSize: dynamicTypeSize
        )
        guard key != context.coordinator.lastRenderKey else { return }
        context.coordinator.lastRenderKey = key
        let options = NoteHTMLRenderer.RenderOptions(attachments: attachmentDisplays, editLinks: onEdit != nil, tableLinks: onEditTable != nil)
        let body = NoteHTMLRenderer.html(markdown: markdown, options: options)
        context.coordinator.show(NoteHTMLRenderer.page(body: body, textScale: Self.textScale(for: dynamicTypeSize)))
    }

    /// The scale of the page text against the standard size: 1 for "Large", the body size of the chosen text size over 17 points.
    static func textScale(for size: DynamicTypeSize) -> Double {
        let points: Double = switch size {
        case .xSmall: 14
        case .small: 15
        case .medium: 16
        case .large: 17
        case .xLarge: 19
        case .xxLarge: 21
        case .xxxLarge: 23
        case .accessibility1: 28
        case .accessibility2: 33
        case .accessibility3: 40
        case .accessibility4: 47
        case .accessibility5: 53
        @unknown default: 17
        }
        return points / 17
    }

    // MARK: Content rules

    /// Blocks every request to the network or to inline data. The page has no reason to load any of them.
    static let contentRules = """
    [
      {"trigger": {"url-filter": "^https?:"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^wss?:"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^ftp:"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^data:"}, "action": {"type": "block"}},
      {"trigger": {"url-filter": "^blob:"}, "action": {"type": "block"}}
    ]
    """

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate {
        /// How long a tap waits for the page to answer it with a link navigation.
        static let unansweredTapDelay: Duration = .milliseconds(150)

        struct RenderKey: Equatable {
            var markdown: String
            var attachmentDisplays: [UUID: NoteAttachmentDisplay]
            var editLinks: Bool
            var tableLinks: Bool
            var dynamicTypeSize: DynamicTypeSize
        }

        private static var cachedRules: WKContentRuleList?
        private static var cachedRulesTask: Task<WKContentRuleList?, Never>?

        var onToggleCheckbox: (Int) -> Void
        var onOpenAttachment: (UUID) -> Void
        var onEdit: ((Int?) -> Void)?
        var onUnansweredTap: ((Double) -> Void)?
        var onEditTable: ((Int) -> Void)?
        var contextMenu: ((URL) -> UIMenu?)?
        var attachmentHandler: AttachmentSchemeHandler?
        var lastRenderKey: RenderKey?
        weak var webView: WKWebView?
        private var rulesReady = false
        private var pendingPage: String?
        private var shownPage: String?
        private var restoredOffset: CGPoint?
        /// The wait of the last tap; a link navigation inside `unansweredTapDelay` cancels it.
        private(set) var pendingTap: Task<Void, Never>?
        private var lastLinkActivation: ContinuousClock.Instant?
        private let delay: Duration

        init(onToggleCheckbox: @escaping (Int) -> Void, onOpenAttachment: @escaping (UUID) -> Void,
             unansweredTapDelay: Duration = Coordinator.unansweredTapDelay) {
            self.onToggleCheckbox = onToggleCheckbox
            self.onOpenAttachment = onOpenAttachment
            self.delay = unansweredTapDelay
        }

        // MARK: Taps the page does not answer (stage B)

        /// The link under a point of the web view (`pageLink`); set with the web view, replaceable in tests. Without it the delay
        /// alone decides.
        var linkProbe: ((CGPoint) async -> URL?)?
        /// A link this coordinator carried out for a tap whose navigation had not come yet; the navigation is dropped when it
        /// still comes, so the tap acts once.
        private var lateLink: (url: URL, at: ContinuousClock.Instant)?
        /// How long a late navigation of a link that was already carried out is recognised as such.
        static let lateNavigationWindow: Duration = .seconds(10)

        /// Remembers a tap at `fraction` of the page height. When no link navigation follows within the delay, the page is asked
        /// for the link under `point`: on a loaded device the navigation of a link can come long after the delay or not at all.
        /// A tap on a link then is carried out here (before, the tap on a table opened the grid sheet and started writing as
        /// well, nightly run 48330882058; the tap on a line did nothing at all, run 48463756900). Only a tap with no link under it
        /// is a gap between the text, and `onUnansweredTap` gets it.
        func registerTap(fraction: Double, at point: CGPoint? = nil) {
            pendingTap?.cancel()
            // A new tap ends the wait for the navigation of the previous one.
            lateLink = nil
            // The navigation may come first: a tap that was answered a moment ago is not a gap.
            if let last = lastLinkActivation, ContinuousClock.now - last < delay { return }
            pendingTap = Task { [delay] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                var link: URL?
                if let point, let linkProbe { link = await linkProbe(point) }
                // The navigation came while the page was asked.
                guard !Task.isCancelled else { return }
                if let link {
                    lateLink = (link, ContinuousClock.now)
                    await activate(link)
                } else {
                    onUnansweredTap?(fraction)
                }
            }
        }

        /// Whether a navigation to `url` is the late one of a link that a tap already carried out. Recognised once.
        func isLateNavigation(to url: URL) -> Bool {
            guard let lateLink, lateLink.url == url, ContinuousClock.now - lateLink.at < Self.lateNavigationWindow else { return false }
            self.lateLink = nil
            return true
        }

        /// The link (`href`) of the element under `point` (in the coordinates of the web view), `nil` when there is none or the page
        /// cannot answer. The script runs in the app's own content world, so it works with the JavaScript of the page turned off.
        static func pageLink(at point: CGPoint, in webView: WKWebView) async -> URL? {
            let scrollView = webView.scrollView
            let zoom = max(scrollView.zoomScale, 0.01)
            let documentX = Double((scrollView.contentOffset.x + point.x) / zoom)
            let documentY = Double((scrollView.contentOffset.y + point.y) / zoom)
            let script = """
            const element = document.elementFromPoint(x - window.scrollX, y - window.scrollY);
            const link = element === null ? null : element.closest("a[href]");
            return link === null ? null : link.getAttribute("href");
            """
            let answer = try? await webView.callAsyncJavaScript(script, arguments: ["x": documentX, "y": documentY], in: nil,
                                                                contentWorld: .defaultClient)
            return (answer as? String).flatMap { URL(string: $0) }
        }

        /// A link of the page was activated: the page answered the tap.
        private func registerLinkActivation() {
            lastLinkActivation = ContinuousClock.now
            pendingTap?.cancel()
        }

        /// A touch that lasts longer than this is a long press (the menu of a link), not a tap on the text.
        static let longPressThreshold: TimeInterval = 0.4
        /// When the touch of the running tap began (`UITouch.timestamp`, in the time base of `ProcessInfo.systemUptime`).
        private var touchBegan: TimeInterval?

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, onUnansweredTap != nil, let webView else { return }
            // A tap recognizer has no time limit: without this check the long press on a checkbox ended in "start writing" at once and
            // took the menu of the link away again (#307).
            if let began = touchBegan, ProcessInfo.processInfo.systemUptime - began > Self.longPressThreshold { return }
            let scrollView = webView.scrollView
            // A tap that stops a scrolling page is not meant for the text.
            guard !scrollView.isDragging, !scrollView.isDecelerating, scrollView.contentSize.height > 0 else { return }
            let location = recognizer.location(in: webView)
            registerTap(fraction: Double((scrollView.contentOffset.y + location.y) / scrollView.contentSize.height), at: location)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        /// A touch that lands while the page still scrolls (a tap that stops a fling) is not a tap on the text. Decided at
        /// touch-down: by the end of the tap the page has already stopped.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchBegan = touch.timestamp
            guard let scrollView = webView?.scrollView else { return true }
            return !scrollView.isDragging && !scrollView.isDecelerating
        }

        // MARK: Context menu

        /// The menu of a link of the page. Every answer is a menu without a preview of the page behind the link: the page must not
        /// load anything, and the links of this page (checkbox, edit target, attachment) have no page to preview. Links that have
        /// no menu of the note get "Öffnen" and "Link kopieren" for web, mail and phone links and no menu for everything else.
        ///
        /// The `async` form is the one the SDK of iOS 27 declares (the completion handler of the older form is `@MainActor`). The
        /// older spelling of this method with a plain `@escaping` handler matched no requirement of `WKUIDelegate`, so it was never
        /// exposed to Objective-C and WebKit never asked: no menu on a long press (#307).
        func webView(_ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? {
            guard let url = elementInfo.linkURL else { return nil }
            if let menu = contextMenu?(url) {
                return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
            }
            guard Self.externalSchemes.contains(url.scheme?.lowercased() ?? "") else { return nil }
            let open = UIAction(title: String(localized: "Öffnen"), image: UIImage(systemName: "safari")) { _ in
                Task { @MainActor in await UIApplication.shared.open(url) }
            }
            let copy = UIAction(title: String(localized: "Link kopieren"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.url = url
            }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: [open, copy]) }
        }

        /// The links a tap hands to the system (`activate`).
        private static let externalSchemes: Set<String> = ["http", "https", "mailto", "tel"]

        /// The page is loaded only after the rule list is in place, so there is no moment without it.
        func installRules(on controller: WKUserContentController) {
            if let cached = Self.cachedRules {
                controller.add(cached)
                rulesReady = true
                if let page = pendingPage { pendingPage = nil; show(page) }
                return
            }
            let task = Self.cachedRulesTask ?? Task { @MainActor in
                guard let store = WKContentRuleListStore.default() else { return nil }
                let compiled = try? await store.compileContentRuleList(forIdentifier: "TagwerkNoteRules", encodedContentRuleList: NoteMarkdownView.contentRules)
                Self.cachedRules = compiled
                return compiled
            }
            Self.cachedRulesTask = task
            Task { @MainActor in
                let list = await task.value
                if Self.cachedRules == nil { Self.cachedRulesTask = nil }
                if let list { controller.add(list) }
                // Without rules the page stays empty: the CSP alone is not what we want to rely on.
                rulesReady = list != nil
                if let page = pendingPage { pendingPage = nil; show(page) }
            }
        }

        func show(_ page: String) {
            guard page != shownPage else { return }
            guard rulesReady, let webView else {
                pendingPage = page
                return
            }
            shownPage = page
            // A reload (a flipped checkbox) keeps the scroll position.
            if webView.url != nil { restoredOffset = webView.scrollView.contentOffset }
            webView.loadHTMLString(page, baseURL: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let offset = restoredOffset else { return }
            restoredOffset = nil
            webView.scrollView.setContentOffset(offset, animated: false)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url else { return .cancel }
            let scheme = url.scheme?.lowercased() ?? ""
            // The page itself.
            if scheme == "about", navigationAction.targetFrame?.isMainFrame ?? false { return .allow }
            guard navigationAction.navigationType == .linkActivated else { return .cancel }
            if isLateNavigation(to: url) { return .cancel }
            await activate(url)
            return .cancel
        }

        /// Carries out a link of the page.
        func activate(_ url: URL) async {
            registerLinkActivation()
            switch url.scheme?.lowercased() ?? "" {
            case NoteHTMLRenderer.toggleScheme:
                if let index = Int(url.absoluteString.dropFirst(NoteHTMLRenderer.toggleScheme.count + 1)) { onToggleCheckbox(index) }
            case NoteEditTarget.scheme:
                if let target = NoteEditTarget.parse(url.absoluteString) { onEdit?(target.isEnd ? nil : target.line) }
            case MarkdownTable.scheme:
                if let index = MarkdownTable.index(inLink: url.absoluteString) { onEditTable?(index) }
            case MarkdownText.attachmentScheme:
                if let id = HTMLSanitizer.attachmentID(inReference: url.absoluteString) { onOpenAttachment(id) }
            case "http", "https", "mailto", "tel":
                await UIApplication.shared.open(url)
            default:
                break
            }
        }
    }

    // MARK: Attachment images

    /// Answers `tagwerk-attachment://<id>` with the picture of that attachment, or the first page of a PDF. Everything else is
    /// a 404: unknown IDs and files that are neither.
    @MainActor
    final class AttachmentSchemeHandler: NSObject, WKURLSchemeHandler {
        private let attachments: NoteAttachmentStore?
        var allowedAttachmentIDs: Set<UUID>?

        init(attachments: NoteAttachmentStore?) {
            self.attachments = attachments
            super.init()
            self.previews.totalCostLimit = 20 * 1024 * 1024
        }

        /// The first page of a PDF as it is shown in the page (the longer side in pixels).
        static let pdfPreviewEdge: CGFloat = 1024
        private let previews = NSCache<NSString, NSData>()

        func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
            let url = urlSchemeTask.request.url
            guard let url, let host = url.host(), let id = UUID(uuidString: host),
                  allowedAttachmentIDs?.contains(id) ?? true,
                  let record = attachments?.record(id: id),
                  let type = UTType(record.typeIdentifier), let served = served(id: id, record: record, type: type) else {
                fail(urlSchemeTask, url: url)
                return
            }
            let headers = ["Content-Type": served.mimeType, "Content-Length": String(served.data.count)]
            if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) {
                urlSchemeTask.didReceive(response)
                urlSchemeTask.didReceive(served.data)
                urlSchemeTask.didFinish()
            } else {
                fail(urlSchemeTask, url: url)
            }
        }

        /// What the page may show for an attachment: a picture as it is, a PDF as the picture of its first page, nothing else.
        private func served(id: UUID, record: NoteAttachmentRecord, type: UTType) -> (data: Data, mimeType: String)? {
            if type.conforms(to: .image) {
                return attachments?.data(for: id).map { ($0, type.preferredMIMEType ?? "image/jpeg") }
            }
            guard type.conforms(to: .pdf) else { return nil }
            // The record's size changes when the file does, so a replaced file is not served from the cache.
            let key = "\(id.uuidString)-\(record.byteCount)" as NSString
            if let cached = previews.object(forKey: key) { return (cached as Data, "image/jpeg") }
            guard let page = attachments?.thumbnail(for: id, edge: Self.pdfPreviewEdge), let jpeg = page.jpegData(compressionQuality: 0.8) else { return nil }
            previews.setObject(jpeg as NSData, forKey: key, cost: jpeg.count)
            return (jpeg, "image/jpeg")
        }

        func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}

        private func fail(_ task: any WKURLSchemeTask, url: URL?) {
            if let url, let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil) {
                task.didReceive(response)
                task.didFinish()
            } else {
                task.didFailWithError(URLError(.fileDoesNotExist))
            }
        }
    }
}
