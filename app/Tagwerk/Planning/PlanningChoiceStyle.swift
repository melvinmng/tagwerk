import SwiftUI

struct PlanningChoiceStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var assistant = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = assistant ? Color.assistantAccent : Color.primary
        return configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background((assistant ? ink : Color.secondary).opacity(assistant ? 0.12 : 0.13),
                        in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
    }
}
