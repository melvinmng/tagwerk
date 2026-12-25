import SwiftUI
import TagwerkCore

/// Settings of the travel time before events with a place (#168): switch, home address with suggestions, transport and
/// the way home (PL12b, PL15c).
struct TravelSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var address: HomeAddressModel?
    @State private var searchTask: Task<Void, Never>?
    @State private var editingAddress = false
    @State private var removingAddress = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        @Bindable var settings = environment.settings
        Form {
            Section {
                WrappingToggle("Fahrzeit berücksichtigen", isOn: $settings.travelTimeEnabled)
                NavigationLink("Mehr dazu") { TravelInfoView() }
            } footer: {
                WrappingTextLabel.footnote("Berechnet von Apple Karten. Tagwerk nutzt deinen Standort nicht.")
            }
            if settings.travelTimeEnabled {
                if let address {
                    addressSection(address)
                }
                Section {
                    FormChoiceRow(title: "Verkehrsmittel", selection: $settings.travelTransport, options: TravelTransport.allCases,
                                  symbol: TravelText.symbol, name: TravelText.name)
                    WrappingToggle("Rückweg anzeigen", isOn: $settings.travelShowsReturn)
                } footer: {
                    WrappingTextLabel.footnote("Verkehrsmittel und Start lassen sich je Termin ändern.")
                }
            }
        }
        .navigationTitle("Fahrzeit")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .onAppear {
            if address == nil {
                address = HomeAddressModel(settings: environment.settings, suggester: environment.addressSuggester,
                                           lookUp: { try await environment.travelTimes.lookUp(address: $0) },
                                           reload: { await environment.planning.reload() })
            }
        }
        .onDisappear { searchTask?.cancel() }
        .onChange(of: settings.travelTimeEnabled) { _, _ in Task { await environment.planning.reload() } }
        .onChange(of: settings.travelTransportRaw) { _, _ in Task { await environment.planning.reload() } }
        .onChange(of: settings.travelShowsReturn) { _, _ in Task { await environment.planning.reload() } }
    }

    @ViewBuilder
    private func addressSection(_ model: HomeAddressModel) -> some View {
        @Bindable var model = model
        if let saved = environment.settings.homeAddress, !saved.isEmpty {
            Section {
                Text(saved)
                if !editingAddress {
                    Button("Ändern") {
                        model.cancelSearch()
                        editingAddress = true
                        addressFocused = true
                    }
                    Button("Zuhause entfernen", role: .destructive) { removingAddress = true }
                        .confirmationDialog("Zuhause entfernen?", isPresented: $removingAddress, titleVisibility: .visible) {
                            Button("Entfernen", role: .destructive) { Task { await model.clear(undo: environment.undo) } }
                        }
                }
            } header: {
                Text("Zuhause").foregroundStyle(.secondaryText)
            }
        }
        if editingAddress || environment.settings.homeAddress?.isEmpty != false {
            Section {
                HStack {
                    TextField("Straße, Ort", text: $model.query, prompt: Text("Straße, Ort").foregroundStyle(.secondaryText))
                        .frame(minHeight: 44)
                        .textContentType(.fullStreetAddress)
                        .submitLabel(.search)
                        .focused($addressFocused)
                        .onChange(of: model.query) { _, _ in
                            // A later keystroke replaces the running search; the model drops the answer of the earlier one.
                            searchTask?.cancel()
                            searchTask = Task { await model.queryChanged() }
                        }
                    if !model.query.isEmpty {
                        Button {
                            searchTask?.cancel()
                            model.cancelSearch()
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondaryText).minimumTapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Suche leeren")
                    }
                }
                ForEach(model.suggestions) { suggestion in
                    Button {
                        addressFocused = false
                        Task { await model.choose(suggestion) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(suggestion.title).foregroundStyle(.primary)
                            if !suggestion.subtitle.isEmpty {
                                Text(suggestion.subtitle).font(.subheadline).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                }
                statusRow(model)
                if editingAddress {
                    Button("Suche abbrechen") {
                        searchTask?.cancel()
                        model.cancelSearch()
                        editingAddress = false
                    }
                }
            } header: {
                Text("Neue Adresse suchen").foregroundStyle(.secondaryText)
            }
            .onChange(of: model.status) { _, status in
                if case .saved = status { editingAddress = false }
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ model: HomeAddressModel) -> some View {
        switch model.status {
        case .idle:
            EmptyView()
        case .searching:
            HStack(spacing: 8) { ProgressView(); Text("Adresse wird gesucht …").foregroundStyle(.secondaryText) }
        case .noSuggestions:
            Text("Keine Vorschläge").foregroundStyle(.secondaryText)
            Button("Adresse trotzdem prüfen") { Task { await model.checkTypedAddress() } }
        case .saved(let description):
            Label(String(localized: "Gesichert: \(description)"), systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundStyle(.greenText)
        case .failed:
            Label("Adresse nicht gefunden", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline).foregroundStyle(.orangeText)
        }
    }
}
