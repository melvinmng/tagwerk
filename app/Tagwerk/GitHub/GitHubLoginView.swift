import GitHubKit
import SwiftUI

/// Device-flow login: shows the user code and opens github.com/login/device.
struct GitHubLoginView: View {
    @State private var model: GitHubLoginModel
    @State private var copied = false
    @State private var openFailed = false
    let onSignedIn: () -> Void
    @Environment(\.openURL) private var openURL

    init(model: GitHubLoginModel, onSignedIn: @escaping () -> Void = {}) {
        _model = State(initialValue: model)
        self.onSignedIn = onSignedIn
    }

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                loginButton
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
                loginButton
            case .requestingCode:
                ProgressView("Code wird angefordert …")
            case .showingCode(let code):
                codeView(code)
            case .signedIn(let name):
                Label("Angemeldet als \(name)", systemImage: "checkmark.circle.fill").foregroundStyle(.greenText)
            }
        }
        .onChange(of: model.phase) { _, phase in
            copied = false
            openFailed = false
            if case .signedIn = phase { onSignedIn() }
        }
    }

    private var loginButton: some View {
        Button {
            Task { await model.start() }
        } label: {
            Text("Mit GitHub anmelden").fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 13))
    }

    private func open(_ code: DeviceCode) {
        UIPasteboard.general.string = code.userCode
        copied = true
        openURL(code.verificationURL) { accepted in
            if model.phase == .showingCode(code) { openFailed = !accepted }
        }
    }

    @ViewBuilder
    private func codeView(_ code: DeviceCode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Gib diesen Code auf GitHub ein:").font(.subheadline)
            Text(code.userCode)
                .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                .textSelection(.enabled)
            if copied {
                Label("Code kopiert", systemImage: "checkmark.circle")
                Text("Auf GitHub einfügen und bestätigen.")
                if openFailed {
                    Text("Link konnte nicht geöffnet werden. Öffne diese Adresse im Browser.")
                    Text(verbatim: code.verificationURL.absoluteString).textSelection(.enabled)
                }
                Button("GitHub erneut öffnen") { open(code) }.buttonStyle(.bordered)
                HStack {
                    ProgressView()
                    Text("Warte auf Bestätigung …").foregroundStyle(.secondaryText)
                }
            } else {
                Button("Code kopieren und GitHub öffnen") { open(code) }.buttonStyle(.borderedProminent)
            }
            Button("Abbrechen", role: .cancel) { model.cancel() }
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }
}
