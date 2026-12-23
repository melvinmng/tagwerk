import AIKit
import SwiftUI
import TagwerkCore

/// "Änderung ansehen" of a note card (mockup NC2b): for a revision the text before, after and the changed lines, for a new
/// note or a deletion the text. It hangs on the chat, not on the card row. "Verwerfen" and the confirm button close it and
/// answer the card like the buttons on the card do; "Schließen" leaves the card open.
struct NoteChangeSheet: View {
    let card: AssistantModel.ActionCard
    let detail: AssistantModel.NoteCardDetail
    let onDecline: () -> Void
    let onConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var expandedRuns = Set<Int>()
    @State private var view: Perspective = .changes

    private enum Perspective: String, CaseIterable, Identifiable {
        case before, after, changes
        var id: String { rawValue }

        var label: LocalizedStringKey {
            switch self {
            case .before: "Vorher"
            case .after: "Nachher"
            case .changes: "Änderungen"
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if case .update = detail {
                    Picker("Ansicht", selection: $view) {
                        ForEach(Perspective.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding([.horizontal, .top])
                }
                ScrollView {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                buttons
            }
            .navigationTitle(card.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var content: some View {
        switch detail {
        case .update(_, let before, let after):
            switch view {
            case .before: Text(before).textSelection(.enabled)
            case .after: Text(after).textSelection(.enabled)
            case .changes: changeLines(old: before, new: after)
            }
        case .create(let text), .delete(let text):
            Text(text).textSelection(.enabled)
        }
    }

    /// The lines with "+" and "−", colour and an accessibility label; nothing is struck through.
    private func changeLines(old: String, new: String) -> some View {
        let lines = NoteDiff.lines(old: old, new: new)
        let runs = Self.foldedLines(lines)
        return LazyVStack(alignment: .leading, spacing: 4) {
            if lines.allSatisfy({ $0.kind == .same }) {
                Text("Keine Änderung").foregroundStyle(.secondaryText)
            }
            ForEach(runs, id: \.lowerBound) { run in
                if run.count > 1 {
                    Button {
                        if !expandedRuns.insert(run.lowerBound).inserted { expandedRuns.remove(run.lowerBound) }
                    } label: {
                        Label("\(run.count) unveränderte Zeilen", systemImage: expandedRuns.contains(run.lowerBound) ? "chevron.up" : "chevron.down")
                            .frame(minHeight: 44)
                    }
                }
                if run.count == 1 || expandedRuns.contains(run.lowerBound) {
                    ForEach(run, id: \.self) { index in
                        let line = lines[index]
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(symbol(line.kind)).font(.body.monospaced()).frame(minWidth: 16)
                            Text(line.text.isEmpty ? " " : line.text)
                        }
                        .foregroundStyle(color(line.kind))
                        .padding(.vertical, 2)
                        .background(background(line.kind), in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(label(line))
                    }
                }
            }
        }
    }

    /// Keep a line of context on each side of an edit.
    static func foldedLines(_ lines: [NoteDiff.Line]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var index = 0
        while index < lines.count {
            let start = index
            while index < lines.count && lines[index].kind == .same { index += 1 }
            let lower = start == 0 ? start : start + 1
            let upper = index == lines.count ? index : index - 1
            if upper - lower > 1 {
                if start < lower { result.append(start..<lower) }
                result.append(lower..<upper)
                if upper < index { result.append(upper..<index) }
            } else {
                for n in start..<index { result.append(n..<(n + 1)) }
            }
            if index < lines.count {
                result.append(index..<(index + 1))
                index += 1
            }
        }
        return result
    }

    private func symbol(_ kind: NoteDiff.Line.Kind) -> String {
        switch kind {
        case .same: " "
        case .added: "+"
        case .removed: "−"
        }
    }

    private func color(_ kind: NoteDiff.Line.Kind) -> Color {
        switch kind {
        case .same: .primary
        case .added: .greenText
        case .removed: .redText
        }
    }

    private func background(_ kind: NoteDiff.Line.Kind) -> Color {
        switch kind {
        case .same: .clear
        case .added: .green.opacity(0.12)
        case .removed: .red.opacity(0.12)
        }
    }

    private func label(_ line: NoteDiff.Line) -> String {
        switch line.kind {
        case .same: line.text
        case .added: String(localized: "neu: \(line.text)")
        case .removed: String(localized: "entfernt: \(line.text)")
        }
    }

    private var buttons: some View {
        PairedActionLayout {
            Button {
                dismiss()
                onDecline()
            } label: {
                Text("Verwerfen").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button(role: card.isDestructive ? .destructive : nil) {
                dismiss()
                onConfirm()
            } label: {
                Text(card.confirmTitle ?? String(localized: "Bestätigen")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(card.isDestructive ? .red : nil)
        }
        .padding()
        .background(.bar)
    }
}

/// The note card whose proposal the sheet shows.
struct NoteDetailRequest: Identifiable {
    let call: ToolCall
    let card: AssistantModel.ActionCard
    var id: String { call.id }
}
