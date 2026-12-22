import AppKit
import ApplicationServices
import ScreenCaptureKit

enum WindowCapture {
    struct Thumbnail {
        let pixels: CGImage
        let points: CGSize
    }

    struct Surface {
        let points: CGSize
        let scale: CGFloat
        let capture: (SCStreamConfiguration) async throws -> CGImage
    }

    /// OS boundaries only. Both capture paths use the same permission and sizing policy.
    struct Source {
        var permitted: () -> Bool = CGPreflightScreenCaptureAccess
        var request: () -> Bool = CGRequestScreenCaptureAccess
        var windowID: (AXUIElement) -> CGWindowID? = { element in
            var id = CGWindowID(0)
            guard _AXUIElementGetWindow(element, &id) == .success, id != 0 else { return nil }
            return id
        }
        var surface: ((CGWindowID) async throws -> Surface?)? = {
            if #available(macOS 14, *) { return shareableWindow }
            return nil
        }()
        var legacy: (CGWindowID) -> CGImage? = { id in
            CGWindowListCreateImage(.null, .optionIncludingWindow, id, [.boundsIgnoreFraming, .nominalResolution])
        }
        var reportFailure: (NSError) -> Void = { error in
            NSLog("FlowerHUD: ScreenCaptureKit window capture failed (%@ %ld)", error.domain, error.code)
        }
    }

    /// Runs on the capture worker. No image or shareable-window list is kept here.
    static func image(for element: AXUIElement, scale: CGFloat, source: Source = Source()) async -> Thumbnail? {
        guard !Task.isCancelled else { return nil }
        guard source.permitted() else {
            // Preserve the original one-time system prompt on an eligible hover.
            if !Task.isCancelled { _ = source.request() }
            return nil
        }
        guard !Task.isCancelled, let id = source.windowID(element), id != 0 else { return nil }

        let pixels: CGImage
        let points: CGSize
        if let lookup = source.surface {
            do {
                guard let surface = try await lookup(id), !Task.isCancelled,
                      let fit = fitted(surface.points) else { return nil }
                points = fit
                let config = SCStreamConfiguration()
                config.width = dimension(points.width * scale, limit: surface.points.width * surface.scale)
                config.height = dimension(points.height * scale, limit: surface.points.height * surface.scale)
                config.showsCursor = false
                config.scalesToFit = true
                pixels = try await surface.capture(config)
            } catch {
                if !Task.isCancelled, !(error is CancellationError) { source.reportFailure(error as NSError) }
                return nil
            }
        } else {
            // Nominal resolution is one pixel per point. Never retain the full-size image.
            guard !Task.isCancelled, let raw = source.legacy(id),
                  let fit = fitted(CGSize(width: raw.width, height: raw.height)) else { return nil }
            pixels = raw
            points = fit
        }
        guard !Task.isCancelled, pixels.width > 1, pixels.height > 1 else { return nil }
        let width = dimension(points.width * scale, limit: CGFloat(pixels.width))
        let height = dimension(points.height * scale, limit: CGFloat(pixels.height))
        if pixels.width == width && pixels.height == height {
            return Thumbnail(pixels: pixels, points: points)
        }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let small = context.makeImage() else { return nil }
        return Thumbnail(pixels: small, points: points)
    }

    private static func dimension(_ desired: CGFloat, limit: CGFloat) -> Int {
        max(1, Int(min(desired, limit).rounded()))
    }

    private static func fitted(_ size: CGSize) -> CGSize? {
        guard size.width.isFinite, size.height.isFinite, size.width > 1, size.height > 1 else { return nil }
        let ratio = min(1, 380 / size.width, 260 / size.height)
        return CGSize(width: size.width * ratio, height: size.height * ratio)
    }

    @available(macOS 14, *)
    private static func shareableWindow(_ id: CGWindowID) async throws -> Surface? {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == id }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        return Surface(points: window.frame.size, scale: CGFloat(filter.pointPixelScale)) { config in
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
    }
}

// Same AX → CG window bridge used by the original preview.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement,
                                   _ identifier: UnsafeMutablePointer<CGWindowID>) -> AXError
