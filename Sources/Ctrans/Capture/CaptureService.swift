import AppKit
import ScreenCaptureKit

/// Call on a user action. Hide the translation panel before `capture()` and
/// restore it afterwards. Reading an imported image never requires screen access.
@MainActor
final class CaptureService {
    private var isSelecting = false

    var isAuthorized: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    func requestAccess() -> Bool {
        isAuthorized || CGRequestScreenCaptureAccess()
    }

    func capture() async throws -> CGImage {
        try Task.checkCancellation()
        guard isAuthorized else { throw CaptureFailure.permission }
        guard !isSelecting else { throw CaptureFailure.alreadySelecting }
        isSelecting = true
        defer { isSelecting = false }

        // Request pixels only after the user has finished dragging. No full-screen
        // images, temporary files or general pasteboard changes are needed.
        let region = try await RegionSelector().select()
        try Task.checkCancellation()
        do {
            return try await screenshot(in: region)
        } catch let failure as CaptureFailure {
            throw failure
        } catch {
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            let cause = error as NSError
            if cause.domain == SCStreamErrorDomain {
                if cause.code == SCStreamError.Code.userDeclined.rawValue { throw CaptureFailure.permission }
                if cause.code == SCStreamError.Code.userStopped.rawValue { throw CancellationError() }
            }
            if !isAuthorized { throw CaptureFailure.permission }
            throw CaptureFailure.unavailable
        }
    }

    func recognize(_ image: CGImage) async throws -> String {
        try Task.checkCancellation()
        let job = ScreenTextRecognizer()
        let worker = Task.detached(priority: .userInitiated) { try job.read(image) }
        return try await withTaskCancellationHandler {
            let text = try await worker.value
            try Task.checkCancellation()
            return text
        } onCancel: {
            worker.cancel()
            job.cancel()
        }
    }

    private func screenshot(in region: CGRect) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let app = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        var slices: [(filter: SCContentFilter, area: CaptureArea)] = []
        for display in content.displays {
            let filter = SCContentFilter(display: display, excludingApplications: app, exceptingWindows: [])
            if let area = CaptureArea(region: region, display: display.frame, scale: CGFloat(filter.pointPixelScale)) {
                slices.append((filter, area))
            }
        }
        guard let scale = slices.map({ $0.area.scale }).max() else { throw CaptureFailure.unavailable }
        let size = region.size.applying(.init(scaleX: scale, y: scale))
        guard size.width * size.height <= 48_000_000,
            max(size.width, size.height) <= 16_384
        else { throw CaptureFailure.tooLarge }

        var layers: [(CGRect, CGImage)] = []
        for (filter, area) in slices {
            try Task.checkCancellation()
            let config = SCStreamConfiguration()
            config.showsCursor = false
            config.sourceRect = area.source
            config.width = Int((area.source.width * area.scale).rounded(.up))
            config.height = Int((area.source.height * area.scale).rounded(.up))
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            if slices.count == 1 { return image }
            layers.append((area.destination, image))
        }

        // A drag across displays of different scale factors uses the highest
        // available backing scale. Empty space between displays stays white.
        guard
            let context = CGContext(
                data: nil, width: Int(ceil(size.width)), height: Int(ceil(size.height)),
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { throw CaptureFailure.unavailable }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: region.size))
        for (frame, image) in layers { context.draw(image, in: frame) }
        guard let result = context.makeImage() else { throw CaptureFailure.unavailable }
        return result
    }
}

struct CaptureArea {
    let source: CGRect
    let destination: CGRect
    let scale: CGFloat

    /// AppKit's origin is below the main display, Quartz's at its top left.
    static func displayRect(for selection: CGRect, primaryTop: CGFloat) -> CGRect {
        CGRect(
            x: selection.minX, y: primaryTop - selection.maxY,
            width: selection.width, height: selection.height
        ).integral
    }

    /// Region and display are in global Quartz points. ScreenCaptureKit samples
    /// local, top-left points. CGContext draws in bottom-left coordinates.
    init?(region: CGRect, display: CGRect, scale: CGFloat) {
        let overlap = region.intersection(display)
        guard !overlap.isEmpty else { return nil }
        source = overlap.offsetBy(dx: -display.minX, dy: -display.minY)
        destination = CGRect(
            x: overlap.minX - region.minX, y: region.maxY - overlap.maxY,
            width: overlap.width, height: overlap.height)
        self.scale = max(1, scale)
    }
}

enum CaptureFailure: LocalizedError {
    case permission, alreadySelecting, unavailable, tooLarge, noText, recognition

    var errorDescription: String? {
        switch self {
        case .permission:
            return "请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许本应用访问屏幕，必要时退出后重新打开。"
        case .alreadySelecting: return "正在框选截图，请先完成框选或按 Esc 取消。"
        case .unavailable: return "截图失败，请确认显示器已连接，并重新框选文字区域。"
        case .tooLarge: return "图片过大，请缩小到需要识别的文字区域。"
        case .noText: return "没有识别到文字，请框选更清晰的区域，并在文字四周留一点空白。"
        case .recognition: return "系统无法识别这张图片，请换一张图片或重新截图。"
        }
    }
}
