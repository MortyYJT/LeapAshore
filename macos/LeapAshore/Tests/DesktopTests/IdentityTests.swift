import AppKit
import XCTest

@testable import LeapAshoreDesktop

#if DEBUG
    final class IdentityTests: XCTestCase {
        func testSeparateForms() throws {
            XCTAssertThrowsError(try LoginMethod.checkPassword("abc", "abc"))
            XCTAssertThrowsError(try LoginMethod.checkPassword("a longer passphrase", "a different password"))
            XCTAssertNoThrow(try LoginMethod.checkPassword("春天在这片山谷里开满了白色的小花", "春天在这片山谷里开满了白色的小花"))
            let password = try LoginMethod.password.request(
                email: "person@example.test", code: "", password: "only in memory")
            XCTAssertEqual(password.path, "auth/login")
            XCTAssertFalse(password.body.code.present)
            let code = try LoginMethod.login.request(
                email: "person@example.test", code: "123456", password: "should not be sent")
            XCTAssertEqual(code.body.purpose.s, "login")
            XCTAssertFalse(code.body.password.present)
            let registration = try LoginMethod.register.request(
                email: "a@example.test", code: "001234", password: "isolated password")
            XCTAssertEqual(registration.path, "auth/register")
            XCTAssertEqual(registration.body.code.s, "001234")
            XCTAssertTrue(registration.body.password.present)
            XCTAssertThrowsError(try LoginMethod.reset.request(email: "", code: "", password: ""))
        }

        @MainActor func testSharedIdentityAndRecovery() async throws {
            let env = ProcessInfo.processInfo.environment
            guard let port = env["LEAP_TEST_PORT"].flatMap(UInt16.init), let root = env["LEAP_TEST_ASSETS"],
                let mail = env["LEAP_TEST_MAIL"]
            else { throw XCTSkip("Run with the isolated account fixture.") }
            let name = "desktop.access." + UUID().uuidString
            let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { prefs.removePersistentDomain(forName: name) }
            let assets = URL(fileURLWithPath: root)
            let mac = try Workspace(resources: assets, api: API(testPort: port), prefs: prefs, testing: true)
            let other = API(testPort: port)
            let email = env["LEAP_TEST_ACCOUNT"] ?? "qa-" + UUID().uuidString.lowercased() + "@example.test"
            guard email.hasSuffix("@example.test") else { throw Problem("Test domain required") }
            let password = env["LEAP_TEST_PASSPHRASE"] ?? UUID().uuidString
            func code(_ mode: LoginMethod) async throws -> String {
                _ = try await mac.requestCode(email, method: mode)
                let last = try String(contentsOfFile: mail, encoding: .utf8).split(separator: "\n").last {
                    $0.contains(" " + email + " ")
                }
                return String(try XCTUnwrap(last?.split(separator: " ").last))
            }
            if env["LEAP_TEST_ACCOUNT"] == nil {
                let token = try await code(.register)
                try await mac.login(email, token, method: .register, password: password)
                XCTAssertTrue(mac.account.hasPassword.flag)
                try await mac.signOut()
            }
            try await mac.login(email, method: .password, password: password)
            let original = mac.account
            XCTAssertTrue(mac.signedIn)
            let session = try await other.send(
                "auth/login", "POST", ["email": V(email), "password": V(password)])
            XCTAssertEqual(mac.account.id, session.account.id)
            if env["LEAP_TEST_ACCOUNT"] != nil {
                XCTAssertEqual(mac.displayName, "海边")
                let originalAvatar = try XCTUnwrap(mac.avatar)
                XCTAssertNotNil(NSImage(data: originalAvatar))
                try await mac.saveIdentity(original, name: "山间", image: originalAvatar)
                print("desktop fixture: browser to Mac identity received, Mac nickname saved")
                return
            }
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 12, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0))
            for y in 0..<12 { for x in 0..<12 { bitmap.setColor(.systemBlue, atX: x, y: y) } }
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try await mac.saveIdentity(original, name: "海边", image: png)
            let copy = try await other.get("auth/me")
            XCTAssertEqual(copy.account.displayName.s, "海边")
            XCTAssertEqual(copy.account.avatar, mac.account.avatar)
            let image = try XCTUnwrap(mac.avatar)
            XCTAssertNotNil(NSImage(data: image))
            let fresh = try await other.send(
                "auth/identity", "PUT",
                ["accountId": original.id, "version": copy.account.profileVersion, "displayName": "山间"])
            do {
                try await mac.saveIdentity(mac.account, name: "过期", image: image)
                XCTFail("stale version succeeded")
            } catch let problem as Problem { XCTAssertEqual(problem.status, 409) }
            try await mac.syncIdentity()
            XCTAssertEqual(mac.displayName, "山间")
            XCTAssertEqual(mac.account.profileVersion, fresh.account.profileVersion)
            XCTAssertEqual(mac.avatar, image)
            try await mac.saveIdentity(mac.account, name: "", image: nil)
            prefs.set("过往名称", forKey: "name." + email)
            try await mac.syncIdentity()
            XCTAssertTrue(mac.displayName.isEmpty && mac.avatar == nil && !mac.localIdentity)
            let next = UUID().uuidString
            let reset = try await code(.reset)
            try await mac.resetPassword(email, code: reset, password: next)
            XCTAssertFalse(mac.signedIn)
            let inactive = try await other.get("auth/me")
            XCTAssertFalse(inactive.account.present)
            try await mac.login(email, method: .password, password: next)
            XCTAssertEqual(original.id, mac.account.id)
            try await mac.signOut()
            let otp = try await code(.login)
            try await mac.login(email, otp, method: .login)
            XCTAssertEqual(original.id, mac.account.id)
            try await mac.signOut(remove: true)
            XCTAssertFalse(mac.signedIn)
            print(
                "desktop fixture: registration, password login, code login, avatar, conflict, recovery, revocation and clear"
            )
        }
    }
#endif
