import SwiftUI

extension View {
    /// At accessibility sizes the navigation drawer reserves most of its width for the cancel and clear controls.
    func adaptiveListSearch(text: Binding<String>, prompt: Text, shortPrompt: Bool = false, isPresented: Binding<Bool>? = nil) -> some View {
        modifier(AdaptiveListSearch(query: text, prompt: prompt, shortPrompt: shortPrompt, isPresented: isPresented))
    }
}

private struct AdaptiveListSearch: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var query: String
    let prompt: Text
    let shortPrompt: Bool
    let isPresented: Binding<Bool>?
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.safeAreaInset(edge: .top, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.medium))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .accessibilityHidden(true)
                    TextField("Suchen", text: $query, prompt: Text("Suchen").foregroundStyle(.secondaryText))
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onChange(of: focused) { _, value in isPresented?.wrappedValue = value }
                        .submitLabel(.search)
                        .onSubmit { focused = false }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityAddTraits(.isSearchField)
                        .accessibilityHint(prompt)
                        .accessibilityIdentifier(AccessibilityID.Common.listSearch)
                    if focused || !query.isEmpty {
                        Button {
                            query = ""
                            focused = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .foregroundStyle(.secondaryText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(query.isEmpty ? Text("Abbrechen") : Text("Suche leeren"))
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 4)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Color(.systemGroupedBackground))
            }
        } else if let isPresented {
            content.searchable(text: $query, isPresented: isPresented, placement: .navigationBarDrawer(displayMode: .always),
                               prompt: shortPrompt ? Text("Suchen") : prompt)
        } else {
            content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                               prompt: shortPrompt ? Text("Suchen") : prompt)
        }
    }
}
