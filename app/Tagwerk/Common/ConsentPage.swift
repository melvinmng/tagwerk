import SwiftUI

/// Declining stays available from the top of a long disclosure. Agreement follows the complete explanation.
struct ConsentPage<Details: View>: View {
    let title: LocalizedStringResource
    let agreeTitle: LocalizedStringResource
    let onAgree: () -> Void
    let onDecline: () -> Void
    var canAgree = true
    var agreeID: String?
    @ViewBuilder let details: () -> Details

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    details()
                    VStack(spacing: 10) {
                        if let agreeID {
                            agreement.accessibilityIdentifier(agreeID)
                        } else {
                            agreement
                        }
                        Button("Nicht jetzt", action: onDecline)
                            .frame(minHeight: 44)
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.close, action: onDecline)
                        .accessibilityIdentifier("consent.close")
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled()
        .modifier(UITestAppearance())
    }

    private var agreement: some View {
        Button(action: onAgree) {
            Text(agreeTitle)
                .fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .primaryFormAction()
        .controlSize(.large)
        .disabled(!canAgree)
    }
}
