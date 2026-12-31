import SwiftUI
import TagwerkCore

/// The capsule above the tab bar while a Bible Study session is open (2B of the device round, #307): "Sitzung läuft · Römer ab
/// 3,21 · seit 09:41". A tap leads from every tab back into the note, "Abschließen" asks "Bis wohin gelesen?". It sits in the
/// accessory of the tab bar like the focus bar and gives way to it while a focus session runs (the tab bar has one accessory). In the
/// small placement of the tab bar (the bar is minimised) only the symbol and the title remain.
struct BibleSessionAccessoryBar: View {
    let session: BibleStudySessionRecord
    let store: NoteStore
    let onOpen: () -> Void
    let onComplete: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale

    var body: some View {
        let title = BibleSessionEndModel(session: session, store: store, locale: locale)?.runningTitle
            ?? String(localized: "Sitzung läuft · \(NotesListView.sessionTitle(session, locale: locale))")
        let since = session.startedAt.formatted(.dateTime.hour().minute().locale(locale))
        let isCompact = placement == .inline
        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    Image(systemName: "book.pages").font(.body.weight(.semibold)).foregroundStyle(.tint).frame(minWidth: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !isCompact && !typeSize.isAccessibilitySize {
                            Text("seit \(since)").font(.caption).foregroundStyle(.secondaryText).lineLimit(1)
                        }
                    }
                    if !isCompact { Spacer(minLength: 0) }
                }
                .frame(minHeight: isCompact ? nil : 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("bibleSession.capsule")
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text("seit \(since)"))
            .accessibilityHint("Sitzung fortsetzen")
            .accessibilityActions {
                // In the minimized bar the visible completion button has no room.
                if isCompact { Button("Abschließen", action: onComplete) }
            }
            if !isCompact {
                Button(action: onComplete) {
                    if typeSize >= .xxLarge {
                        Image(systemName: "checkmark.circle.fill").minimumTapTarget()
                    } else {
                        Text("Abschließen").font(.subheadline.weight(.semibold))
                            .fixedSize().padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .minimumTapTarget()
                    }
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Abschließen")
                .accessibilityShowsLargeContentViewer()
                .accessibilityIdentifier("bibleSession.capsule.complete")
            }
        }
        .padding(.horizontal, 14)
    }
}
