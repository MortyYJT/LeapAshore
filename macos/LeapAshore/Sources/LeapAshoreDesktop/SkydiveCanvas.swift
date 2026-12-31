import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// ScreenCaptureKit and Accessibility both use global, top-left display coordinates.
@MainActor enum SkydiveCanvas {
    private nonisolated static var changed: Problem {
        Problem("无法读取完整桌面，已暂停。请检查显示器连接和屏幕录制权限后继续。")
    }

    private static var panelIDs: Set<CGWindowID> {
        Set((NSApp?.windows ?? []).compactMap { window in
            guard window is SkydivePanelWindow, window.isVisible, !window.isMiniaturized,
                  window.screen != nil else { return nil }
            return CGWindowID(exactly: window.windowNumber)
        })
    }

    #if DEBUG && LEAP_LIVE_CHECKS
        // A live fixture can be covered by floating third-party utilities. Keep the
        // complete display coordinate space but exclude those apps from the test.
        static var fixtureProcess: pid_t?
    #endif

    static func capture() async throws -> SkydiveFrame {
        try Task.checkCancellation()
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let displays = content.displays.sorted { $0.displayID < $1.displayID }
            let frames = displays.map(\.frame)
            let layout = try Layout(frames)
            // Leave the rest of this app in place, including anything it obscures.
            let panels = panelIDs
            let excluded = content.windows.filter { panels.contains($0.windowID) }
            guard excluded.count == panels.count else { throw changed }
            var images = [CGImage]()
            for (display, tile) in zip(displays, layout.tiles) {
                try Task.checkCancellation()
                #if DEBUG && LEAP_LIVE_CHECKS
                    guard let pid = fixtureProcess,
                          let app = content.applications.first(where: { $0.processID == pid }) else { throw changed }
                    let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
                #else
                    let filter = SCContentFilter(display: display, excludingWindows: excluded)
                #endif
                let config = SCStreamConfiguration()
                config.width = Int(tile.width)
                config.height = Int(tile.height)
                config.showsCursor = false
                config.capturesAudio = false
                config.scalesToFit = true
                config.preservesAspectRatio = false
                images.append(try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config))
            }
            let frame = try await layout.render(images)
            try Task.checkCancellation()
            let current = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            try Task.checkCancellation()
            let now = current.displays.sorted { $0.displayID < $1.displayID }
            guard panels == panelIDs, now.map(\.displayID) == displays.map(\.displayID),
                  now.map(\.frame) == frames else { throw changed }
            return frame
        } catch {
            try Task.checkCancellation()
            throw changed
        }
    }

    /// Compute every tile from the same rounded edges so mixed scales never leave a seam.
    struct Layout {
        let bounds: CGRect
        let tiles: [CGRect]
        private let width: Int
        private let height: Int

        init(_ displays: [CGRect]) throws {
            let union = displays.reduce(CGRect.null) { $0.union($1) }
            guard !union.isEmpty, union.width.isFinite, union.height.isFinite,
                  displays.allSatisfy({ !$0.isEmpty && !$0.isInfinite }) else { throw changed }
            let scale = min(2, 2560 / max(union.width, union.height))
            let w = (union.width * scale).rounded(), h = (union.height * scale).rounded()
            func x(_ point: CGFloat) -> CGFloat { ((point - union.minX) * w / union.width).rounded() }
            // Only the tile position changes origin. Quartz draws the image itself upright.
            func y(_ point: CGFloat) -> CGFloat { h - ((point - union.minY) * h / union.height).rounded() }
            bounds = union
            width = Int(w)
            height = Int(h)
            tiles = displays.map { frame in
                let left = x(frame.minX), bottom = y(frame.maxY)
                return CGRect(x: left, y: bottom, width: x(frame.maxX) - left, height: y(frame.minY) - bottom)
            }
            guard tiles.allSatisfy({ !$0.isEmpty }) else { throw changed }
        }

        /// Compose and encode away from the panel's main actor so pause remains responsive.
        func render(_ images: [CGImage]) async throws -> SkydiveFrame {
            try Task.checkCancellation()
            guard images.count == tiles.count, let color = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: color, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw changed }
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (image, tile) in zip(images, tiles) {
                guard image.width == Int(tile.width), image.height == Int(tile.height) else { throw changed }
                context.draw(image, in: tile)
            }
            guard let image = context.makeImage(), let sample = SkydiveFrame.sample(image) else { throw changed }
            for quality in [0.86, 0.72, 0.55, 0.38] {
                try Task.checkCancellation()
                let data = NSMutableData()
                guard let output = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
                else { throw changed }
                CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(output) else { throw changed }
                if data.length < 5_000_000 {
                    return SkydiveFrame(jpeg: data as Data, width: width, height: height,
                                        bounds: bounds, at: .now, layout: sample)
                }
            }
            throw changed
        }
    }
}
