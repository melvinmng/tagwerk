import SwiftUI
import TagwerkCore

/// The list behind the row "Geteilt (n)": items that were offered several times without a decision. Each can be taken over
/// (it is offered again) or discarded with its files.
struct ParkedShareSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss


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
        let model = environment.shareInbox
        NavigationStack {
            List {
                ForEach(model.parked) { item in
                    HStack {
                        Button {
                            model.accept(item.id)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(targetName(item.target)).font(.caption.bold()).foregroundStyle(Color.accentColor)
                                Text(item.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                                if let host = item.url?.host() { Text(host).font(.footnote) }
                                if !item.files.isEmpty { Text("Anhänge: \(item.files.count)").font(.footnote) }
                                Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.footnote).foregroundStyle(.secondaryText)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .multilineTextAlignment(.leading)
                        Button(role: .destructive) { model.discard(item.id, undo: environment.undo) } label: {
                            Label("Verwerfen", systemImage: "trash").labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }.buttonStyle(.borderless)
                    }
                }
            }
            .undoCapsuleHost(.sheet)
            .overlay {
                if model.parked.isEmpty {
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
                    Button("Fertig", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
