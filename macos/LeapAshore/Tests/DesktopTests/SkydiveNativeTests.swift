import Foundation
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveNativeTests: XCTestCase {
    private let screens: [SkydiveNative.Screen] = [
        (1, CGRect(x: 0, y: 0, width: 1200, height: 800)),
        (2, CGRect(x: -800, y: -200, width: 800, height: 600)),
    ]

    private func action(_ line: String) throws -> SkydiveNative.Action {
        try SkydiveNative.plan(line, in: screens[0].frame.union(screens[1].frame), screens: screens)
    }

    func testPointUsesDisplayLocalCoordinatesIncludingNegativeOriginsAndClosedEdges() throws {
        XCTAssertEqual(try action("click 100 100 right"),
                       .wire(2, screens[1].frame.size, ["click 200.0 100.0 right"], [CGPoint(x: -600, y: -100)]))
        XCTAssertEqual(try action("move 1000 1000"),
                       .wire(1, screens[0].frame.size, ["move 1199.0 799.0"], [CGPoint(x: 1199, y: 799)]))
        XCTAssertEqual(try action("scroll 500 500 -25 86"),
                       .wire(1, screens[0].frame.size, ["scroll 200.0 300.0 -25 86"], [CGPoint(x: 200, y: 300)]))
        XCTAssertNoThrow(try action("double 200 200"))
        XCTAssertNoThrow(try action("click 200 200 middle"))
        XCTAssertNoThrow(try action("drag 200 200 300 300"))
        for invalid in ["move 200 900", "click 500 100", "drag 100 100 500 500",
                        "double nan 300", "move 10 1001", "click 20 10 other", "move 1 2 3",
                        "scroll 0 0 2 -2147483648", "scroll 0 0 inf 1", "scroll 0 0 1 1e20"] {
            XCTAssertThrowsError(try action(invalid), invalid)
        }
    }

    func testKeyboardAndUnicodeChunksUseOneWireActionAtATime() throws {
        XCTAssertNoThrow(try action("press cmd+l"))
        XCTAssertThrowsError(try action("press cmd+l+enter"))
        XCTAssertThrowsError(try action("type unquoted"))
        let value = "123456789012345😀留学申请，\n\"Notes\"。"
        let json = String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        guard case let .wire(_, _, chunks, _) = try action("type " + json) else { return XCTFail() }
        XCTAssertGreaterThan(chunks.count, 1)
        let result = try chunks.map { line in
            XCTAssertTrue(line.hasPrefix("type "))
            let part = try JSONDecoder().decode(String.self, from: Data(line.dropFirst(5).utf8))
            XCTAssertLessThanOrEqual(part.utf16.count, 16)
            return part
        }
        XCTAssertEqual(result.joined(), value)
    }

    func testApplicationsAndWebLinksAreDataOnly() throws {
        for name in ["default_browser", "Example App", "org.example.app"] {
            XCTAssertEqual(try action("open_app \"\(name)\""), .app(name))
        }
        for scheme in ["https", "http"] {
            XCTAssertNoThrow(try action("open_url \"\(scheme)://example.org/path?q=test\""))
        }
        for invalid in ["open_app \"../Example.app\"", "open_app \"file:///Applications/Example.app\"",
                        "open_url \"https://user:secret@example.org\"", "open_url \"https://@example.org\"",
                        "open_url \"file:///tmp/document\"", "open_url \"javascript:example()\"",
                        "open_url \"https:///no-host\"", "shell command"] {
            XCTAssertThrowsError(try action(invalid))
        }
    }
}
