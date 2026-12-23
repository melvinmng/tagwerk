import SwiftUI
import Vision
import AVFoundation

enum WakeVision {
    static let available: [HomeObject] = {
        let labels = (try? VNClassifyImageRequest().supportedIdentifiers()) ?? []
        return HomeObject.allCases.filter { target in labels.contains(where: target.matches) }
    }()

    static func barcode(_ data: Data) throws -> String? {
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(data: data).perform([request])
        return request.results?.compactMap(\.payloadStringValue).first
    }

    static func contains(_ target: HomeObject, image: Data) throws -> Bool {
        let request = VNClassifyImageRequest()
        try VNImageRequestHandler(data: image).perform([request])
        return request.results?.contains { $0.confidence >= 0.45 && target.matches($0.identifier) } == true
    }

    static func matches(_ reference: Data, image: Data) throws -> Bool {
        func fingerprint(_ bytes: Data) throws -> VNFeaturePrintObservation {
            let request = VNGenerateImageFeaturePrintRequest()
            request.revision = VNGenerateImageFeaturePrintRequestRevision2
            try VNImageRequestHandler(data: bytes).perform([request])
            guard let result = request.results?.first else { throw CocoaError(.fileReadCorruptFile) }
            return result
        }
        var distance: Float = 0
        try fingerprint(reference).computeDistance(&distance, to: fingerprint(image))
        return distance < 0.48
    }
}

struct WakeCamera: UIViewControllerRepresentable {
    let capture: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let owner: WakeCamera
        init(owner: WakeCamera) { self.owner = owner }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { owner.dismiss() }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            defer { owner.dismiss() }
            guard let image = info[.originalImage] as? UIImage else { return }
            let scale = min(1, 1200 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let bytes = normalized.jpegData(compressionQuality: 0.85) { owner.capture(bytes) }
        }
    }
}

struct WakeCaptureButton: View {
    let title: String
    var onNightBackground = false
    let capture: (Data) async -> Bool
    @Environment(\.openURL) private var openURL
    @State private var camera = false
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        VStack {
            Button {
                Task {
                    guard UIImagePickerController.isSourceTypeAvailable(.camera),
                          await AVCaptureDevice.requestAccess(for: .video) else {
                        message = String(localized: "Kamera nicht verfügbar.")
                        return
                    }
                    message = ""
                    camera = true
                }
            } label: {
                Label(title, systemImage: "camera")
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(onNightBackground ? Daylight.ink : Color.white)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(busy)
            .fullScreenCover(isPresented: $camera) {
                WakeCamera { bytes in
                    busy = true
                    Task {
                        if !(await capture(bytes)) { message = String(localized: "Nicht erkannt. Bitte erneut versuchen.") }
                        busy = false
                    }
                }
            }
            if busy { ProgressView("Bild wird geprüft …") }
            if !message.isEmpty {
                Label(message, systemImage: "exclamationmark.triangle").font(.subheadline)
                if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                    Button("Einstellungen öffnen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }.buttonStyle(.bordered)
                }
            }
        }
    }
}
