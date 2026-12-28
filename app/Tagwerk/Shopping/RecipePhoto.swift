import ImageIO
import PhotosUI
import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

/// A page kept only for the current import. The small preview avoids decoding the full JPEG for every row.
struct RecipePhoto: Identifiable, Transferable {
    let id = UUID()
    let jpeg: Data
    let image: UIImage

    /// Resize during transfer so a paste of several pages does not keep all the originals until the callback.
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { data in
            try Task.checkCancellation()
            return try autoreleasepool {
                guard let photo = RecipePhoto(source: CGImageSourceCreateWithData(data as CFData, nil)) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return photo
            }
        }
    }

    enum Source: Sendable {
        case file(URL?)
        case picker(PhotosPickerItem)
    }

    /// Process one original at a time, retaining only the resized pages in selection order.
    @concurrent static func load(_ sources: [Source]) async -> [RecipePhoto] {
        var photos: [RecipePhoto] = []
        for source in sources.prefix(RecipePhotos.maximumCount) {
            guard !Task.isCancelled else { return [] }
            let photo: RecipePhoto?
            switch source {
            case .file(let url):
                guard let url else { continue }
                photo = autoreleasepool { RecipePhoto(source: CGImageSourceCreateWithURL(url as CFURL, nil)) }
            case .picker(let item):
                photo = try? await item.loadTransferable(type: RecipePhoto.self)
            }
            if let photo { photos.append(photo) }
        }
        return photos
    }

    private init?(source: CGImageSource?) {
        guard let image = Self.thumbnail(source, edge: 1024) else { return nil }
        self.init(image: image)
    }

    init?(image: UIImage) {
        // The largest preview is 76 points high on a 3x display.
        guard let jpeg = ImageDownscaler.jpeg(from: image),
              let preview = Self.thumbnail(CGImageSourceCreateWithData(jpeg as CFData, nil), edge: 228) else { return nil }
        self.jpeg = jpeg
        self.image = preview
    }

    private static func thumbnail(_ source: CGImageSource?, edge: Int) -> UIImage? {
        guard let source else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: edge]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
