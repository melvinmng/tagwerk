import Observation
import SwiftUI
import TagwerkCore

enum SharePresentationState: Equatable {
    case loading, ready, saving
    case saved(ShareTarget)
    case failed(String)
}

/// Only the extension handles providers and the inbox. The same view can display an in-memory share.
@MainActor
protocol SharePresentation: AnyObject, Observable {
    var state: SharePresentationState { get }
    var payload: SharePayload? { get }
    var thumbnail: UIImage? { get }
    var fileNames: [String] { get }
    var target: ShareTarget { get set }
    var title: String { get set }
    func load() async
    func save(confirmationDuration: Duration) async
    func cancel()
    func finish()
}

extension SharePresentation {
    var hasFiles: Bool { !fileNames.isEmpty }
    var hasText: Bool { !(payload?.text ?? "").isEmpty }
    var hasURL: Bool { payload?.url != nil }
    var hostText: String? { payload?.url?.host(percentEncoded: false) }
    var canSave: Bool { state == .ready && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// The sheet of the share extension: choose where the item goes, check its title, then save it for the app.
struct ShareView<Model: SharePresentation>: View {
    @Bindable var model: Model
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .loading:
                    ProgressView("Wird gelesen …")
                case .failed(let message):
                    ContentUnavailableView {
                        Label(message, systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button("Abbrechen") { model.cancel() }
                    }
                case .saved(let target):
                    confirmation(for: target)
                case .ready, .saving:
                    form
                }
            }
            .navigationTitle("In Tagwerk sichern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.state == .ready {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { model.cancel() } label: {
                            Label("Abbrechen", systemImage: "xmark").labelStyle(.iconOnly)
                        }
                        .accessibilityShowsLargeContentViewer()
                    }
                }
            }
        }
        .submitLabel(.done)
        .task { await model.load() }
    }

    // MARK: Form

    private var form: some View {
        Form {
            Section {
                if model.thumbnail != nil || model.hostText != nil || model.hasFiles || model.payload?.mail != nil { preview }
                TextField(form: "Titel", text: $model.title, axis: .vertical)
                    .font(.headline)
                    .lineLimit(1...4)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Titel")
                    .accessibilityIdentifier("share.title")
                    .disabled(model.state == .saving)
            }
            Section {
                tiles
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    .listRowBackground(Color.clear)
            } footer: {
                hints
            }
            .disabled(model.state == .saving)
            if scrollsActions {
                Section {
                    saveActions
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 8, for: .scrollContent)
        .safeAreaInset(edge: .bottom) {
            if !scrollsActions {
                saveActions
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
    }

    /// Keep the file warning and both choices together, even with the keyboard up in a short sheet.
    private var scrollsActions: Bool {
        verticalSizeClass == .compact || (dynamicTypeSize.isAccessibilitySize && dropsFiles)
    }

    private var saveActions: some View {
        VStack(spacing: 6) {
            if dropsFiles {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.orangeText)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: String(localized: "Nicht übernommene Dateien: \(model.fileNames.count)"),
                                      style: .footnote, color: UIColor(Color.orangeText), compact: true, bold: true)
                }
                if targets.contains(.note) {
                    Button { model.target = .note } label: {
                        Text("Als Notiz mit Dateien").frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                }
            }
            Button {
                let extraTime = dynamicTypeSize.isAccessibilitySize || voiceOver
                Task { await model.save(confirmationDuration: .seconds(extraTime ? 8 : 2)) }
            } label: {
                Group {
                    if model.state == .saving { ProgressView() }
                    else if dropsFiles { Text("Ohne Dateien sichern") }
                    else { Text("Sichern") }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canSave)
            .accessibilityIdentifier("share.save")
        }
        .disabled(model.state == .saving)
    }

    // MARK: Tiles

    private var targets: [ShareTarget] { model.payload?.availableTargets ?? [] }

    private var dropsFiles: Bool {
        model.hasFiles && model.target != .note && model.target != .recipe
    }

    private var tiles: some View {
        let columns = dynamicTypeSize >= .xxLarge
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 104), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(targets, id: \.self) { target in
                tile(for: target)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func tile(for target: ShareTarget) -> some View {
        let isSelected = model.target == target
        return Button {
            model.target = target
        } label: {
            let wide = dynamicTypeSize >= .xxLarge
            let layout = wide ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 4))
            layout {
                Image(systemName: ShareSheetText.symbol(for: target))
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                Text(Self.name(of: target))
                    .font(wide ? .body.weight(.medium) : .caption.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(wide ? .leading : .center)
                if wide {
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(.horizontal, wide ? 12 : 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 8)
            .background(isSelected ? Color.accentColor.opacity(0.15) : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? Color.accentColor : .clear, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .overlay(alignment: .topTrailing) {
            if isSelected && dynamicTypeSize < .xxLarge {
                Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accentColor)
                    .padding(5).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.name(of: target))
        .accessibilityIdentifier("share.target." + target.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Hints

    @ViewBuilder
    private var hints: some View {
        let lines = ShareSheetText.hints(target: model.target, hasFiles: model.hasFiles, hasText: model.hasText, hasURL: model.hasURL)
        if lines.contains(where: { $0 != .filesDropped }) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines.filter { $0 != .filesDropped }, id: \.self) { hint in
                    Text(Self.text(of: hint)).foregroundStyle(.secondaryText)
                }
            }
        }
    }

    // MARK: Confirmation

    private func confirmation(for target: ShareTarget) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(.greenText)
                        .accessibilityHidden(true)
                    VStack(spacing: 6) {
                        WrappingTextLabel(text: String(localized: "In Tagwerk vorgemerkt"),
                                          style: .title2, bold: true, alignment: .center)
                            .accessibilityAddTraits(.isHeader)
                        WrappingTextLabel(text: Self.name(of: target), bold: true, alignment: .center)
                        WrappingTextLabel(text: String(localized: "Beim nächsten Öffnen in Tagwerk prüfen und speichern."),
                                          style: .subheadline, color: UIColor(Color.secondaryText), alignment: .center)
                    }
                    Button("Fertig") { model.finish() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                .frame(maxWidth: 420)
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: Preview

    private var preview: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            if let thumbnail = model.thumbnail {
                Image(uiImage: thumbnail)
                    .resizable().scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 2) {
                if let host = model.hostText {
                    Text(host).font(.subheadline).foregroundStyle(.secondaryText)
                } else if !model.fileNames.isEmpty {
                    Text(model.fileNames.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondaryText)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                } else if model.payload?.mail != nil {
                    Text("Mail").font(.subheadline).foregroundStyle(.secondaryText)
                }
            }
        }
    }

    // MARK: Texts

    static func name(of target: ShareTarget) -> String {
        switch target {
        case .task: String(localized: "Aufgabe")
        case .note: String(localized: "Notiz")
        case .shopping: String(localized: "Einkauf")
        case .recipe: String(localized: "Rezept")
        case .mailTask: String(localized: "Mail zu Aufgabe")
        }
    }

    static func text(of hint: ShareHint) -> String {
        switch hint {
        case .recipeChoiceLater:
            String(localized: "Text und Link gehen mit. In Tagwerk wählst du, ob die Zutaten auf die Einkaufsliste kommen.")
        case .textAndLink: String(localized: "Text und Link gehen mit.")
        case .linesBecomeItems: String(localized: "Jede Zeile wird ein Artikel.")
        case .mailContinuesInApp: String(localized: "Tagwerk zeigt dir die Mail und schlägt eine Aufgabe vor.")
        case .filesDropped: String(localized: "Dateien werden nur bei Notizen und Rezepten übernommen.")
        }
    }
}
