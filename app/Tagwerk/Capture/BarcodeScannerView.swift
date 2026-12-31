import AVFoundation
import SwiftUI
import TagwerkCore
import VisionKit

/// What opens the barcode scan sheet; an identity, so the sheet starts fresh for each tap.
struct BarcodeScanRequest: Identifiable {
    let id = UUID()
}

/// How the scan sheet ended; the food list acts on it once the sheet is gone (two sheets of one list never change at the same moment).
enum BarcodeScanOutcome {
    /// The code belongs to a food in "Meine Lebensmittel": its amount sheet opens.
    case ownFood(FoodValue)
    /// A new food with the barcode: the edit sheet opens.
    case newFood(FoodEditSheet.Seed)
    /// A product of Open Food Facts was saved as a food: the list redraws.
    case foodSaved
}

/// The camera permission of the system.
@MainActor
final class SystemCameraAccess: CameraAccessProviding {
    var status: CameraAccessStatus {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .authorized
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func requestAccess() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }
}

/// "Strichcode scannen": the camera (or typed digits) reads a code, "Meine Lebensmittel" is searched first, and only an unknown code is
/// looked up in Open Food Facts, after the consent. The camera image never leaves the device and is not stored; only the digits are sent.
struct BarcodeScannerSheet: View {
    let onOutcome: (BarcodeScanOutcome) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var model: BarcodeScanModel?
    @FocusState private var manualFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    content(model)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Strichcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
            }
        }
        .formSheetPresentation(requiresFullHeight: true)
        .task {
            environment.connectivity.start()
            if model == nil {
                model = BarcodeScanModel(
                    lookup: environment.productLookup,
                    foodByBarcode: { environment.foods.food(barcode: $0) },
                    hasConsent: { environment.settings.isFoodLookupEnabled },
                    isOnline: { environment.connectivity.isOnline },
                    isSignedIn: { environment.ai.isSignedIn },
                    camera: SystemCameraAccess(),
                    isScannerSupported: DataScannerViewController.isSupported)
            }
            await model?.start()
        }
        .onDisappear { environment.productLookup.clearMemory() }
    }

    // MARK: Phases

    @ViewBuilder
    private func content(_ model: BarcodeScanModel) -> some View {
        Group {
            switch model.phase {
            case .starting:
                ProgressView()
            case .scanning:
                scanningView(model)
            case .manualEntry:
                manualEntryView(model)
            case .cameraDenied:
                cameraDeniedView(model)
            case .scannerFailed(let failure):
                scannerFailureView(model, failure: failure)
            case .needsConsent(let code):
                messageForm(code: code, message: String(localized: "Dieser Strichcode ist nicht in „Meine Lebensmittel“. Bevor Tagwerk bei Open Food Facts nachfragt, brauchen wir deine Einwilligung."),
                            model: model, offersRetry: false, offersLabelPhoto: false)
            case .lookingUp:
                lookingUpView
            case .found:
                // The preview is pushed (see `navigationDestination` below); this is what lies behind it.
                lookingUpView
            case .ownFood:
                ProgressView()
            case .notFound(let code):
                messageForm(code: code, message: String(localized: "Open Food Facts kennt diesen Strichcode nicht."), model: model, offersRetry: false,
                            offersLabelPhoto: model.offersLabelPhoto)
            case .notInOwnFoods(let code):
                messageForm(code: code, message: String(localized: "Dieser Strichcode ist nicht in „Meine Lebensmittel“. Ohne Einwilligung fragt Tagwerk nicht bei Open Food Facts nach."),
                            model: model, offersRetry: false, offersLabelPhoto: false)
            case .failed(let code, let message):
                messageForm(code: code, message: message, model: model, offersRetry: true, offersLabelPhoto: false, isProblem: true)
            }
        }
        .navigationDestination(isPresented: foundBinding(model)) {
            if case .found(let candidate) = model.phase {
                ProductPreviewView(candidate: candidate, onFoodSaved: {
                    onOutcome(.foodSaved)
                    dismiss()
                })
            }
        }
        .sheet(isPresented: consentBinding(model)) {
            FoodLookupConsentSheet(startsSearch: true) {
                Task { await model.consentGiven() }
            } onDecline: {
                model.consentDeclined()
            }
        }
        .onChange(of: model.phase) { old, new in
            if case .ownFood(let food) = new {
                onOutcome(.ownFood(food))
                dismiss()
            }
            if old == .scanning, new.hasRecognizedCode {
                AccessibilityNotification.Announcement(String(localized: "Strichcode erkannt")).post()
            }
        }
        .sensoryFeedback(trigger: model.phase) { old, new in old == .scanning && new.hasRecognizedCode ? .success : nil }
    }

    private func foundBinding(_ model: BarcodeScanModel) -> Binding<Bool> {
        Binding(
            get: { if case .found = model.phase { true } else { false } },
            // The back button of the preview: read the next code.
            set: { isPresented in if !isPresented, case .found = model.phase { model.rescan() } })
    }

    private func consentBinding(_ model: BarcodeScanModel) -> Binding<Bool> {
        Binding(get: { if case .needsConsent = model.phase { true } else { false } }, set: { _ in })
    }

    // MARK: Camera

    private func scanningView(_ model: BarcodeScanModel) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                let session = model.scanSession
                BarcodeCameraView { result in
                    switch result {
                    case .success(let code): await model.handleScanned(code, session: session)
                    case .failure(let failure): model.scannerFailed(failure, session: session)
                    }
                }
                .id(session)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.9), lineWidth: 3).padding(36)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Kamera zum Lesen von Strichcodes")
                .accessibilityHint("Halte den Strichcode in den Rahmen, oder gib die Nummer von Hand ein.")
                Text("Halte den Strichcode in den Rahmen.").font(.subheadline).foregroundStyle(.secondaryText)
                    .multilineTextAlignment(.center)
                Button { model.showManualEntry() } label: {
                    Label("Nummer eingeben", systemImage: "keyboard").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier(AccessibilityID.FoodLookup.manualEntryButton)
                Text("Das Kamerabild bleibt auf dem Gerät. Gesendet wird höchstens die Nummer, und nur nach deiner Einwilligung.")
                    .font(.footnote).foregroundStyle(.secondaryText).multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    private func scannerFailureView(_ model: BarcodeScanModel, failure: BarcodeScanModel.ScannerFailure) -> some View {
        Form {
            Section {
                switch failure {
                case .startFailed:
                    Text("Der Strichcode-Scanner konnte nicht gestartet werden.")
                case .interrupted:
                    Text("Der Scan wurde unterbrochen. Die Kamera ist nicht mehr verfügbar.")
                }
                Button("Nummer eingeben", systemImage: "keyboard") { model.showManualEntry() }
                    .accessibilityIdentifier(AccessibilityID.FoodLookup.manualEntryButton)
                Button("Erneut scannen", systemImage: "barcode.viewfinder") { model.rescan() }
                    .accessibilityIdentifier(AccessibilityID.FoodLookup.scanAgain)
            } footer: {
                Text("Du kannst die Nummer unter dem Strichcode auch von Hand eingeben.").foregroundStyle(.secondaryText)
            }
        }
    }

    private func cameraDeniedView(_ model: BarcodeScanModel) -> some View {
        Form {
            Section {
                Text("Die Kamera ist für Tagwerk ausgeschaltet.")
                Button("Einstellungen öffnen", systemImage: "gear") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Nummer eingeben", systemImage: "keyboard") { model.showManualEntry() }
                    .accessibilityIdentifier(AccessibilityID.FoodLookup.manualEntryButton)
            } footer: {
                Text("Du kannst die Nummer unter dem Strichcode auch von Hand eingeben.").foregroundStyle(.secondaryText)
            }
        }
    }

    // MARK: Manual entry

    private func manualEntryView(_ model: BarcodeScanModel) -> some View {
        @Bindable var model = model
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    WrappingTextLabel(text: String(localized: "Strichcode-Nummer"), style: .headline)
                    TextField("", text: $model.manualText)
                        .monospacedDigit()
                        .keyboardType(.numberPad)
                        .focused($manualFocused)
                        .keyboardDoneButton(focus: $manualFocused)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityLabel("Strichcode-Nummer")
                        .accessibilityIdentifier(AccessibilityID.FoodLookup.manualField)
                }
                Button {
                    manualFocused = false
                    Task { await model.submitManual() }
                } label: {
                    FormActionLabel("Suchen", systemImage: "magnifyingglass")
                }
                .accessibilityIdentifier(AccessibilityID.FoodLookup.manualSubmit)
                if let error = model.manualError {
                    Text(error).font(.subheadline).foregroundStyle(.orangeText)
                }
            } footer: {
                WrappingTextLabel.footnote("Gib die Nummer unter dem Strichcode ein.")
            }
            if model.isScannerAvailable {
                Section {
                    Button("Kamera verwenden", systemImage: "barcode.viewfinder") { model.rescan() }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Results

    private var lookingUpView: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Suche bei Open Food Facts …").foregroundStyle(.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The result of a code that led to no food: what happened, the code, and the ways on.
    private func messageForm(code: String, message: String, model: BarcodeScanModel, offersRetry: Bool, offersLabelPhoto: Bool,
                             isProblem: Bool = false) -> some View {
        Form {
            Section {
                WrappingTextLabel(text: message, color: isProblem ? UIColor(Color.orangeText) : .label)
                AdaptiveValueRow {
                    WrappingTextLabel(text: String(localized: "Strichcode"))
                } value: {
                    Text(verbatim: code)
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .foregroundStyle(.secondaryText)
                        .speechSpellsOutCharacters(true)
                }
            }
            Section {
                if offersRetry {
                    Button {
                        Task { await model.retry() }
                    } label: {
                        FormActionLabel("Erneut versuchen", systemImage: "arrow.clockwise")
                    }
                    .accessibilityIdentifier(AccessibilityID.FoodLookup.scanRetry)
                }
                if offersLabelPhoto {
                    Button {
                        finish(.newFood(BarcodeScanModel.foodSeed(barcode: code, withLabelPhoto: true)))
                    } label: {
                        FormActionLabel("Etikett fotografieren", systemImage: "camera")
                    }
                }
                Button {
                    finish(.newFood(BarcodeScanModel.foodSeed(barcode: code, withLabelPhoto: false)))
                } label: {
                    FormActionLabel("Selbst anlegen", systemImage: "plus")
                }
                .accessibilityIdentifier(AccessibilityID.FoodLookup.scanCreateFood)
                Button {
                    model.rescan()
                } label: {
                    FormActionLabel("Erneut scannen", systemImage: "barcode.viewfinder")
                }
                .accessibilityIdentifier(AccessibilityID.FoodLookup.scanAgain)
            } footer: {
                WrappingTextLabel.footnote("Beim Anlegen wird der Strichcode mit dem Lebensmittel gespeichert.")
            }
        }
    }

    private func finish(_ outcome: BarcodeScanOutcome) {
        onOutcome(outcome)
        dismiss()
    }
}

// MARK: Camera view

/// Each controller belongs to one scan session and delivers at most one result.
struct BarcodeCameraView: UIViewControllerRepresentable {
    typealias Completion = @MainActor (Result<String, BarcodeScanModel.ScannerFailure>) async -> Void
    let onResult: Completion

    func makeUIViewController(context: Context) -> BarcodeCameraController {
        BarcodeCameraController(onResult: onResult)
    }

    func updateUIViewController(_ controller: BarcodeCameraController, context: Context) {}

    static func dismantleUIViewController(_ controller: BarcodeCameraController, coordinator: ()) {
        controller.invalidate()
    }
}

@MainActor
final class BarcodeCameraController: UIViewController, DataScannerViewControllerDelegate {
    private let onResult: BarcodeCameraView.Completion
    private let scanner = DataScannerViewController(
        recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8])], qualityLevel: .balanced,
        recognizesMultipleItems: false, isHighlightingEnabled: true)
    private var finished = false
    private var invalidated = false

    init(onResult: @escaping BarcodeCameraView.Completion) {
        self.onResult = onResult
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        scanner.delegate = self
        addChild(scanner)
        scanner.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scanner.view)
        NSLayoutConstraint.activate([
            scanner.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scanner.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scanner.view.topAnchor.constraint(equalTo: view.topAnchor),
            scanner.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        scanner.didMove(toParent: self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !finished, !scanner.isScanning else { return }
        do {
            try scanner.startScanning()
        } catch {
            finish(.failure(.startFailed))
        }
    }

    func invalidate() {
        invalidated = true
        finished = true
        scanner.delegate = nil
        if scanner.isScanning { scanner.stopScanning() }
    }

    private func finish(_ result: Result<String, BarcodeScanModel.ScannerFailure>) {
        guard !finished else { return }
        finished = true
        if scanner.isScanning { scanner.stopScanning() }
        // Defer SwiftUI state changes until the presentation callback has returned.
        Task { [weak self] in
            guard let self, !self.invalidated else { return }
            await self.onResult(result)
        }
    }

    func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
        finish(.failure(.interrupted))
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        for case .barcode(let barcode) in addedItems {
            guard let payload = barcode.payloadStringValue, Barcode.normalized(payload) != nil else { continue }
            finish(.success(payload))
            return
        }
    }
}
