import XCTest
@testable import MacHandsCore

final class KeyTests: XCTestCase {
    func testScreenshotChord() throws {
        let c = try KeyMap.parse("cmd+shift+4")
        XCTAssertEqual(c.modifiers, [.command, .shift])
        XCTAssertEqual(c.keyCode, 21)
    }
    func testSingleKeys() throws {
        XCTAssertEqual(try KeyMap.parse("return").keyCode, 36)
        XCTAssertEqual(try KeyMap.parse("Tab").keyCode, 48)
        XCTAssertEqual(try KeyMap.parse("esc").keyCode, 53)
        XCTAssertEqual(try KeyMap.parse("space").keyCode, 49)
        XCTAssertEqual(try KeyMap.parse("delete").keyCode, 51)
        XCTAssertEqual(try KeyMap.parse("left").keyCode, 123)
        XCTAssertEqual(try KeyMap.parse("right").keyCode, 124)
        XCTAssertEqual(try KeyMap.parse("down").keyCode, 125)
        XCTAssertEqual(try KeyMap.parse("up").keyCode, 126)
        XCTAssertEqual(try KeyMap.parse("f12").keyCode, 111)
        XCTAssertEqual(try KeyMap.parse("a").modifiers, [])
    }
    func testAliasesAndSpaces() throws {
        let c = try KeyMap.parse(" Ctrl + Option + Delete ")
        XCTAssertEqual(c.modifiers, [.control, .option])
        XCTAssertEqual(c.keyCode, 51)
        XCTAssertEqual(try KeyMap.parse("command+space").modifiers, [.command])
    }
    func testPlusKey() throws {
        let c = try KeyMap.parse("cmd++")
        XCTAssertEqual(c.modifiers, [.command])
        XCTAssertEqual(c.keyCode, 24)
    }
    func testErrors() {
        XCTAssertThrowsError(try KeyMap.parse(""))
        XCTAssertThrowsError(try KeyMap.parse("cmd+shift"))
        XCTAssertThrowsError(try KeyMap.parse("cmd+banana"))
        XCTAssertThrowsError(try KeyMap.parse("a+b"))
    }
    func testModifierKeyCodes() {
        XCTAssertEqual(Modifiers.command.keyCode, 55)
        XCTAssertEqual(Modifiers.shift.keyCode, 56)
        XCTAssertEqual(Modifiers.option.keyCode, 58)
        XCTAssertEqual(Modifiers.control.keyCode, 59)
    }
}

final class MappingTests: XCTestCase {
    func testRetinaDownscale() {
        // 1512x982pt MacBook Pro at 2x = 3024x1964 native; cap at 1600.
        let s = Mapping.targetSize(pointsWidth: 1512, pointsHeight: 982, backingScale: 2, maxSide: 1600)
        XCTAssertEqual(s.width, 1600)
        XCTAssertEqual(s.height, 1039)
        let d = Rect(x: 0, y: 0, width: 1512, height: 982)
        let p = Mapping.imageToScreen(800, 519.5, display: d, image: s)
        XCTAssertEqual(p.x, 756, accuracy: 0.01)
        XCTAssertEqual(p.y, 491, accuracy: 0.5)
    }
    func testNoUpscale() {
        let s = Mapping.targetSize(pointsWidth: 800, pointsHeight: 600, backingScale: 1, maxSide: 1600)
        XCTAssertEqual(s, ImageSize(width: 800, height: 600))
        let n = Mapping.targetSize(pointsWidth: 1440, pointsHeight: 900, backingScale: 2, maxSide: 0)
        XCTAssertEqual(n, ImageSize(width: 2880, height: 1800))
    }
    func testSecondaryDisplayOffsetRoundTrip() {
        let d = Rect(x: -1920, y: -200, width: 1920, height: 1080)
        let img = ImageSize(width: 1600, height: 900)
        let p = Mapping.imageToScreen(400, 300, display: d, image: img)
        XCTAssertEqual(p.x, -1440, accuracy: 0.001)
        XCTAssertEqual(p.y, 160, accuracy: 0.001)
        let back = Mapping.screenToImage(p.x, p.y, display: d, image: img)
        XCTAssertEqual(back.x, 400, accuracy: 0.001)
        XCTAssertEqual(back.y, 300, accuracy: 0.001)
    }
}

final class ArgTests: XCTestCase {
    func testOptionsAndFlags() throws {
        let a = try ArgParser.parse(["shot.png", "--max", "1200", "--display=1", "--cursor"], valueOptions: ["max", "display"])
        XCTAssertEqual(a.positionals, ["shot.png"])
        XCTAssertEqual(try a.int(option: "max", default: 1600), 1200)
        XCTAssertEqual(try a.int(option: "display", default: 0), 1)
        XCTAssertTrue(a.has("cursor"))
    }
    func testNegativeNumbersArePositionals() throws {
        let a = try ArgParser.parse(["0", "-120"])
        XCTAssertEqual(try a.double(1, "dy"), -120)
    }
    func testDoubleDashEndsOptions() throws {
        let a = try ArgParser.parse(["--", "--help", "-x"])
        XCTAssertEqual(a.positionals, ["--help", "-x"])
        XCTAssertTrue(a.flags.isEmpty)
    }
    func testBadNumber() throws {
        let a = try ArgParser.parse(["abc"])
        XCTAssertThrowsError(try a.double(0, "x"))
        XCTAssertThrowsError(try ArgParser.parse(["--max"], valueOptions: ["max"]))
    }
}

final class TextAndJSONTests: XCTestCase {
    func testChunking() {
        XCTAssertEqual(TextChunker.chunks("hello\nworld", maxUnits: 16), ["hello", "\n", "world"])
        let long = String(repeating: "a", count: 40)
        XCTAssertEqual(TextChunker.chunks(long, maxUnits: 16).map(\.count), [16, 16, 8])
        // Emoji (2 UTF-16 units, or more for ZWJ sequences) must not be split.
        let fam = "👨‍👩‍👧"
        let chunks = TextChunker.chunks(String(repeating: fam, count: 3), maxUnits: 16)
        XCTAssertEqual(chunks.joined(), String(repeating: fam, count: 3))
        for c in chunks { XCTAssertTrue(c.utf16.count <= 16 || c.count == 1) }
    }
    func testJSON() {
        let v = JSONValue.object([("a", .int(1)), ("b", .string("q\"\n")), ("c", .number(0.5)), ("d", .array([.bool(true), .null]))])
        XCTAssertEqual(v.render(), #"{"a":1,"b":"q\"\n","c":0.5,"d":[true,null]}"#)
        XCTAssertEqual(JSONValue.number(1.89).render(), "1.89")
        XCTAssertEqual(JSONValue.number(-3).render(), "-3")
    }
}
