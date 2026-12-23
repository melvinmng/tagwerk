import SwiftUI

/// The two numbers need visible labels in both the start and end forms. Keep each wheel
/// inside its own half, including the gesture region of the underlying UIKit control.
struct BibleReferenceWheels: View {
    let chapter: Int
    let verse: Int
    let chapters: ClosedRange<Int>
    let verses: (Int) -> ClosedRange<Int>
    let set: (Int, Int) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            wheel("Kapitel", range: chapters, selection: Binding(get: { chapter }, set: { set($0, verse) }))
            wheel("Vers", range: verses(chapter), selection: Binding(get: { verse }, set: { set(chapter, $0) }))
        }
    }

    private func wheel(_ title: LocalizedStringKey, range: ClosedRange<Int>, selection: Binding<Int>) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondaryText).accessibilityHidden(true)
            Picker(title, selection: selection) {
                ForEach(range, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .frame(height: 120)
            .clipped()
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity)
    }
}
