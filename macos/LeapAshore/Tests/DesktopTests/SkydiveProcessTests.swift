import XCTest
@testable import LeapAshoreDesktop

final class SkydiveProcessTests: XCTestCase {
    private func interpreter() throws -> URL {
        guard let assets = ProcessInfo.processInfo.environment["LEAP_TEST_ASSETS"] else {
            throw XCTSkip("Requires the bundled interpreter")
        }
        return URL(fileURLWithPath: assets).appendingPathComponent("SkydiveRuntime/bin/python3")
    }

    func testUnrelatedSignedExecutableIsRejected() {
        XCTAssertFalse(SkydiveCodex.isOfficial(URL(fileURLWithPath: "/bin/echo")))
    }

    @MainActor func testFastStatusNeedsNoWrite() async throws {
        let status = try SkydiveProcess()
        defer { status.stop() }
        try status.start(URL(fileURLWithPath: "/bin/echo"), arguments: ["ready"], codex: true, status: true)
        status.deadline(5)
        var lines = [String]()
        for try await line in status.lines { lines.append(line.s) }
        XCTAssertEqual(lines, ["ready"])
        XCTAssertFalse(status.running)
    }

    @MainActor func testPictureHasNoNamedBytesBeforeLaunch() async throws {
        let process = try SkydiveProcess()
        defer { process.stop() }
        let jpeg = Data("fixture".utf8)
        let image = try process.picture(jpeg)
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.path))
        XCTAssertThrowsError(try process.picture(jpeg))
    }

    @MainActor func testSupervisedImageAndPromptOnlyReachThisChild() async throws {
        let process = try SkydiveProcess()
        defer { process.stop() }
        let image = try process.picture(Data(repeating: 65, count: 300_000))
        let fixture = #"""
        import os, sys, json
        with open(sys.argv[1], 'rb') as image:
            print(json.dumps({"anonymous": os.fstat(image.fileno()).st_nlink == 0,
                              "image": image.read() == b'A' * 300000,
                              "prompt": sys.stdin.buffer.read() == b'Q' * 96000}))
        """#
        try process.start(interpreter(), arguments: ["-IBS", "-c", fixture, image.path], codex: true)
        process.deadline(10)
        try await process.send(Data(repeating: 81, count: 96_000), end: true)
        var replies = [V]()
        for try await line in process.lines { replies.append(line) }
        XCTAssertEqual(replies, [["anonymous": true, "image": true, "prompt": true]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.deletingLastPathComponent().path))
    }

    @MainActor func testClosingControlPipeReapsInFlightCall() async throws {
        let process = try SkydiveProcess()
        defer { process.stop() }
        let fixture = #"""
        import os, signal, sys
        assert sys.stdin.buffer.read() == b"test"
        print(os.getpid(), flush=True)
        signal.pause()
        """#
        try process.start(interpreter(), arguments: ["-IBS", "-c", fixture], codex: true)
        process.deadline(10)
        try await process.send(Data("test".utf8), end: true)
        var stream = process.lines.makeAsyncIterator()
        let line = try await stream.next()
        let pid = try XCTUnwrap(line?.n)
        guard pid > 1 else { return XCTFail("Missing fixture child") }
        let ready = expectation(description: "Watching the active child")
        let exited = expectation(description: "Child exited on control pipe EOF")
        let monitor = DispatchSource.makeProcessSource(identifier: pid_t(pid), eventMask: .exit, queue: .global())
        monitor.setRegistrationHandler { ready.fulfill() }
        monitor.setEventHandler { exited.fulfill() }
        monitor.resume()
        defer { monitor.cancel() }
        await fulfillment(of: [ready], timeout: 5)
        process.stop()
        await fulfillment(of: [exited], timeout: 5)
    }
}
