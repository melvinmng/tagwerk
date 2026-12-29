import SwiftUI
import TagwerkCore

/// The list behind the row "Geteilt (n)": items that were offered several times without a decision. Each can be taken over
/// (it is offered again) or discarded with its files.
struct ParkedShareSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let model = environment.shareInbox
        ParkedShareList(items: model.parked, onAccept: { id in
            model.accept(id)
            dismiss()
        }, onDiscard: { id in
            model.discard(id, undo: environment.undo)
        })
    }
}

struct ParkedShareList: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    let items: [ShareInboxItem]
    let onAccept: (UUID) -> Void
    let onDiscard: (UUID) -> Void

    private func targetName(_ target: ShareTarget) -> String {
        switch target {
        case .task: String(localized: "Aufgabe")
        case .note: String(localized: "Notiz")
        case .shopping: String(localized: "Einkauf")
        case .recipe: String(localized: "Rezept")
        case .mailTask: String(localized: "Mail zu Aufgabe")
        }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { _ in
                let now = UITestMode.now()
                List {
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { item in row(item, now: now) }
                        } footer: {
                            Text(ParkedShareExpiry.retentionText(locale: locale))
                                .foregroundStyle(.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .undoCapsuleHost(.sheet)
            .overlay {
                if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "tray").font(.largeTitle).foregroundStyle(.secondaryText).accessibilityHidden(true)
                        WrappingTextLabel(text: String(localized: "Nichts geteilt"), style: .title3,
                                          bold: true, alignment: .center)
                    }
                    .padding()
                }
            }
            .navigationTitle("Geteilt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) { dismiss() }
                }
            }
        }
        .formSheetPresentation()
    }

    private func row(_ item: ShareInboxItem, now: Date) -> some View {
        let expiry = ParkedShareExpiry(createdAt: item.createdAt, now: now)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
            : AnyLayout(HStackLayout())
        return layout {
            Button { onAccept(item.id) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(targetName(item.target)).font(.caption.bold()).foregroundStyle(Color.accentColor)
                    Text(item.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    if let host = item.url?.host() { Text(host).font(.footnote) }
                    if !item.files.isEmpty { Text("Anhänge: \(item.files.count)").font(.footnote) }
                    Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote).foregroundStyle(.secondaryText)
                    Text(expiry.label(locale: locale, timeZone: timeZone))
                        .font(expiry.status == .scheduled ? .footnote : .footnote.bold())
                        .foregroundStyle(expiry.status == .scheduled ? Color.secondaryText : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .multilineTextAlignment(.leading)
            .accessibilityIdentifier("parkedShare.accept")
            Button(role: .destructive) { onDiscard(item.id) } label: {
                Label("Verwerfen", systemImage: "trash").labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("parkedShare.discard")
        }
    }
}

struct ParkedShareExpiry {
    enum Status: Equatable {
        case scheduled, endingSoon, ended
    }

    private static let secondsPerDay: TimeInterval = 24 * 60 * 60
    private static let warningWindow = 2 * secondsPerDay

    let date: Date
    let status: Status

    init(createdAt: Date, now: Date) {
        let date = createdAt.addingTimeInterval(ShareInbox.maximumAge)
        self.date = date
        // The inbox retains entries at the exact age cutoff and purges them on a later read.
        if now > date {
            status = .ended
        } else if date.timeIntervalSince(now) <= Self.warningWindow {
            status = .endingSoon
        } else {
            status = .scheduled
        }
    }

    func label(locale: Locale, timeZone: TimeZone) -> String {
        let formatted = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
        let resource: LocalizedStringResource
        switch status {
        case .scheduled:
            resource = LocalizedStringResource("Aufbewahrungsfrist: \(formatted)", locale: locale)
        case .endingSoon:
            resource = LocalizedStringResource("Aufbewahrungsfrist endet bald: \(formatted)", locale: locale)
        case .ended:
            resource = LocalizedStringResource("Aufbewahrungsfrist abgelaufen: \(formatted)", locale: locale)
        }
        return String(localized: resource)
    }

    static func retentionText(locale: Locale) -> String {
        let days = Int(ShareInbox.maximumAge / secondsPerDay)
        return String(localized: LocalizedStringResource("Geteilte Inhalte werden höchstens \(days) Tage aufbewahrt.", locale: locale))
    }
}
