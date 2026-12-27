import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageLoader {
    enum Failure: LocalizedError {
        case unreadable, overLimit, unsupported
        var errorDescription: String? {
            switch self {
            case .unreadable: "无法打开这张图片，请检查文件是否完整或改用 PNG、JPEG 格式。"
            case .overLimit: "图片文件超过 64 MB，请缩小后再试。"
            case .unsupported: "请拖入本机的图片文件或直接拖入文字。"
            }
        }
    }

    private static let limit = 64 * 1_024 * 1_024

    static func read(_ url: URL) throws -> CGImage {
        guard url.isFileURL else { throw Failure.unsupported }
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey])
        guard info.isRegularFile == true, info.contentType?.conforms(to: .image) == true else {
            throw Failure.unsupported
        }
        guard (info.fileSize ?? 0) <= limit else { throw Failure.overLimit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure.unreadable }
        return try decode(source)
    }

    static func read(data: Data) throws -> CGImage {
        guard data.count <= limit else { throw Failure.overLimit }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.unreadable }
        return try decode(source)
    }

    private static func decode(_ source: CGImageSource) throws -> CGImage {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int,
            width > 0, height > 0, width <= 100_000, height <= 100_000, width * height <= 200_000_000
        else { throw Failure.unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: min(6_400, max(width, height)),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure.unreadable
        }
        return image
    }

    @MainActor
    static func pasteboardImage(_ board: NSPasteboard) -> CGImage? {
        for type in [NSPasteboard.PasteboardType.png, .tiff, .init("public.jpeg")] {
            if let data = board.data(forType: type), let image = try? read(data: data) { return image }
        }
        return nil
    }
}

@MainActor
enum DropReader {
    static func accept(_ items: [NSItemProvider], model: TranslatorModel) -> Bool {
        guard let item = items.first else { return false }
        if item.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            item.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                Task { @MainActor in
                    if let url {
                        model.perform(.drop(url))
                    } else {
                        model.fail(ImageLoader.Failure.unreadable.localizedDescription)
                    }
                }
            }
            return true
        }
        if item.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { bytes, _ in
                let image = bytes.flatMap { try? ImageLoader.read(data: $0) }
                Task { @MainActor in
                    if let image {
                        model.perform(.pasteImage(image))
                    } else {
                        model.fail(ImageLoader.Failure.unreadable.localizedDescription)
                    }
                }
            }
            return true
        }
        if item.canLoadObject(ofClass: NSString.self) {
            _ = item.loadObject(ofClass: NSString.self) { text, _ in
                let string = text as? String
                Task { @MainActor in if let string { model.accept(string) } }
            }
            return true
        }
        return false
    }
}
