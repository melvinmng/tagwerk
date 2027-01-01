import SwiftUI

struct ChatGPTPlanNotice: View {
    var body: some View {
        WrappingTextLabel(
            text: String(localized: "Für KI-Anfragen über ChatGPT brauchst du einen berechtigten Plus- oder Pro-Tarif. ChatGPT Free unterstützt diese Funktion nicht. Tagwerk und den Kalender kannst du ohne ChatGPT nutzen."),
            style: .subheadline,
            identifier: "chatGPT.planNotice"
        )
    }
}

/// A status line in a list: ⚠︎ for warnings, plain grey otherwise.
struct AIStatusRow: View {
    let message: AIStatusMessage

    var body: some View {
        if message.isWarning {
            Label(message.text, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.orangeText)
        } else {
            Text(message.text)
                .font(.footnote)
                .foregroundStyle(.secondaryText)
        }
    }
}
