import CoreGraphics
import Darwin
import ImageIO
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveCanvasTests: XCTestCase {
    private typealias RGB = (CGFloat, CGFloat, CGFloat)

    /// A synthetic display with distinguishable top and bottom edges.
    private func screen(_ tile: CGRect, top: RGB, bottom: RGB) throws -> CGImage {
        let width = Int(tile.width), height = Int(tile.height)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let half = tile.height / 2
        for (y, color) in [(half, top), (0, bottom)] {
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            context.fill(CGRect(x: 0, y: y, width: tile.width, height: half))
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// Decode the delivered JPEG in top-left image coordinates, not the drawing context's coordinates.
    private func check(_ image: CGImage, _ x: Int, _ y: Int, _ expected: RGB,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        for (actual, value) in zip(rgba, [expected.0, expected.1, expected.2]) {
            XCTAssertEqual(CGFloat(actual), value * 255, accuracy: 12, file: file, line: line)
        }
    }

    func testJPEGRetainsDisplayPlacementOrientationAndBlackGaps() async throws {
        let main = CGRect(x: 0, y: 0, width: 200, height: 120)
        let left = CGRect(x: -160, y: -60, width: 160, height: 100)
        let layout = try SkydiveCanvas.Layout([main, left])
        let frame = try await layout.render([
            screen(layout.tiles[0], top: (1, 0, 0), bottom: (0, 1, 0)),
            screen(layout.tiles[1], top: (0, 0, 1), bottom: (1, 1, 0)),
        ])
        XCTAssertEqual(frame.bounds, CGRect(x: -160, y: -60, width: 360, height: 180))
        XCTAssertEqual(frame.width, 720)
        XCTAssertEqual(frame.height, 360)
        XCTAssertLessThan(frame.jpeg.count, 5_000_000)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(frame.jpeg as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.jpeg")
        let jpeg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(jpeg.width, frame.width)
        XCTAssertEqual(jpeg.height, frame.height)
        try check(jpeg, 160, 50, (0, 0, 1))
        try check(jpeg, 160, 150, (1, 1, 0))
        try check(jpeg, 160, 300, (0, 0, 0))
        try check(jpeg, 520, 60, (0, 0, 0))
        try check(jpeg, 520, 180, (1, 0, 0))
        try check(jpeg, 520, 300, (0, 1, 0))
        let decoded = try XCTUnwrap(SkydiveFrame.sample(jpeg))
        XCTAssertTrue(SkydiveFrame.matches(frame.layout, decoded))
    }

    func testScaleIsBoundedAndRoundedEdgesMeetWithoutASeam() throws {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let laptop = try SkydiveCanvas.Layout([main])
        XCTAssertEqual(laptop.tiles, [CGRect(x: 0, y: 0, width: 2560, height: 1600)])
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let pair = try SkydiveCanvas.Layout([main, right])
        XCTAssertEqual(pair.tiles[0].maxX, pair.tiles[1].minX)
        XCTAssertEqual(pair.tiles[0].maxY, pair.tiles[1].maxY)
        XCTAssertEqual(pair.tiles[1].maxX, 2560)
        XCTAssertEqual(pair.tiles[1].height, 823)
        let portrait = try SkydiveCanvas.Layout([CGRect(x: 0, y: 0, width: 1080, height: 1920)])
        XCTAssertEqual(portrait.tiles, [CGRect(x: 0, y: 0, width: 1440, height: 2560)])
    }

    func testHighEntropyDesktopFitsByteLimitWithoutChangingGeometryOrSamples() async throws {
        // Uniform noise at maximum area exceeds the transport limit at the first JPEG quality.
        let layout = try SkydiveCanvas.Layout([CGRect(x: 0, y: 0, width: 1280, height: 1280)])
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2560, height: 2560, bitsPerComponent: 8, bytesPerRow: 0,
            space: color, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        arc4random_buf(try XCTUnwrap(context.data), context.bytesPerRow * context.height)
        let image = try XCTUnwrap(context.makeImage())
        let frame = try await layout.render([image])
        XCTAssertLessThan(frame.jpeg.count, 5_000_000)
        XCTAssertEqual(frame.layout, SkydiveFrame.sample(image))
        XCTAssertEqual(frame.width, 2560)
        XCTAssertEqual(frame.height, 2560)
    }

    func testAnIncompleteOrResizedDesktopDoesNotProduceAFrame() async throws {
        XCTAssertThrowsError(try SkydiveCanvas.Layout([]))
        XCTAssertThrowsError(try SkydiveCanvas.Layout([.zero]))
        let layout = try SkydiveCanvas.Layout([
            CGRect(x: 0, y: 0, width: 120, height: 100), CGRect(x: 120, y: 0, width: 160, height: 120),
        ])
        let captured = try screen(layout.tiles[0], top: (1, 0, 0), bottom: (1, 0, 0))
        for images in [[captured], [captured, captured]] {
            do {
                _ = try await layout.render(images)
                XCTFail("A missing or resized second display must invalidate the entire frame")
            } catch is Problem {}
        }
    }
}
