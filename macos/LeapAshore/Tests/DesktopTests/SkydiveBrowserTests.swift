import AppKit
import ApplicationServices
import XCTest
@testable import LeapAshoreDesktop

final class SkydiveBrowserTests: XCTestCase {
    func testOnlyTheStandardNewTabMenuShortcutIsRecognized() {
        XCTAssertTrue(SkydiveBrowser.isNewTab(character: "t", modifiers: 0))
        XCTAssertTrue(SkydiveBrowser.isNewTab(character: "T", modifiers: 0))
        for key in ["", "tt", "n", "w", "\r", " "] {
            XCTAssertFalse(SkydiveBrowser.isNewTab(character: key, modifiers: 0))
        }
        for flags in [nil, 1, 2, 4, 8, 15] as [Int?] {
            XCTAssertFalse(SkydiveBrowser.isNewTab(character: "T", modifiers: flags))
        }
    }

    func testPointerMustLandOnAnActualDisplayAndNearTheRequestedPoint() {
        let displays = [CGRect(x: -900, y: -60, width: 900, height: 500),
                        CGRect(x: 0, y: 0, width: 1200, height: 800)]
        let point = CGPoint(x: -101.4, y: -21.1)
        XCTAssertTrue(SkydiveBrowser.contains(point, on: displays))
        XCTAssertFalse(SkydiveBrowser.contains(CGPoint(x: -100, y: 570), on: displays))
        XCTAssertFalse(SkydiveBrowser.contains(CGPoint(x: 1200, y: 0), on: displays))
        XCTAssertFalse(SkydiveBrowser.contains(CGPoint(x: CGFloat.nan, y: 50), on: displays))
        XCTAssertTrue(SkydiveBrowser.reached(point, observed: CGPoint(x: -101, y: -21)))
        XCTAssertFalse(SkydiveBrowser.reached(point, observed: CGPoint(x: -104, y: -21)))
    }

    func testPlainBrowserAndSearchInputsExcludePrivateFieldsAndNonTextControls() {
        for role in [kAXComboBoxRole, kAXTextAreaRole, kAXTextFieldRole] {
            XCTAssertTrue(SkydiveTarget.plainText(role: role, subrole: nil, input: nil, content: nil))
        }
        XCTAssertTrue(SkydiveTarget.plainText(role: kAXTextFieldRole, subrole: kAXSearchFieldSubrole,
                                              input: "search", content: nil))
        XCTAssertFalse(SkydiveTarget.plainText(role: kAXButtonRole, subrole: nil, input: nil, content: nil))
        XCTAssertFalse(SkydiveTarget.plainText(role: kAXComboBoxRole, subrole: kAXSecureTextFieldSubrole,
                                               input: nil, content: nil))
        for input in ["PASSWORD", "file", "submit", "hidden", "radio", "checkbox", "reset"] {
            XCTAssertFalse(SkydiveTarget.plainText(role: kAXTextFieldRole, subrole: nil, input: input, content: nil))
        }
        for content in ["oneTimeCode", "password", "newPassword", "creditCardNumber", "creditCardSecurityCode"] {
            XCTAssertFalse(SkydiveTarget.plainText(role: kAXComboBoxRole, subrole: nil, input: nil, content: content))
        }
    }

    func testAddressAndComboBoxMustBeBlankButOrdinaryFormsSupportAuthorizedReplacement() {
        XCTAssertTrue(SkydiveTarget.canFill(original: "", current: "", requiresBlank: true))
        for value in [" ", "previous", "\n", "中文"] {
            XCTAssertFalse(SkydiveTarget.canFill(original: value, current: value, requiresBlank: true))
            XCTAssertTrue(SkydiveTarget.canFill(original: value, current: value, requiresBlank: false))
            for flag in [true, false] {
                XCTAssertFalse(SkydiveTarget.canFill(original: "", current: value, requiresBlank: flag))
                XCTAssertFalse(SkydiveTarget.canFill(original: value, current: "", requiresBlank: flag))
            }
        }
    }
}
