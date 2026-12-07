import ApplicationServices
import XCTest
@testable import OpenComputerUseKit

/// Pins how typed text replaces the selection in UTF-16 units, the units accessibility ranges use, and checks the
/// splice against a brute-force reference over many small inputs and one large one.
final class TypedTextReplacementTests: XCTestCase {
    func testReplacementKeepsUTF16SelectionAndCaret() throws {
        let replaced = try XCTUnwrap(
            typedTextReplacement(value: "a\u{1F642}be\u{301}", selection: CFRange(location: 1, length: 2), text: "X\u{1F680}")
        )
        XCTAssertEqual(replaced.value, "aX\u{1F680}be\u{301}")
        XCTAssertEqual(replaced.caret, 4)
        XCTAssertEqual(typedTextReplacement(value: "e\u{301}", selection: CFRange(location: 1, length: 1), text: "X")?.value, "eX")
        XCTAssertEqual(typedTextReplacement(value: "  ", selection: CFRange(location: 0, length: 0), text: "X")?.value, "X  ")
        XCTAssertEqual(typedTextReplacement(value: "abc", selection: CFRange(location: 1, length: 0), text: "X")?.value, "aXbc")
        XCTAssertEqual(typedTextReplacement(value: "abc", selection: CFRange(location: 3, length: 0), text: "X")?.caret, 4)
        XCTAssertEqual(typedTextReplacement(value: "abc", selection: CFRange(location: 0, length: 3), text: "X")?.value, "X")
        XCTAssertEqual(typedTextReplacement(value: "", selection: CFRange(location: 0, length: 0), text: "X")?.value, "X")
    }

    func testReplacementRejectsInvalidSelection() {
        let ranges = [
            CFRange(location: -1, length: 0), CFRange(location: 4, length: 0),
            CFRange(location: 2, length: 2), CFRange(location: 0, length: -1),
            CFRange(location: 1, length: Int.max), CFRange(location: 1, length: 1),
        ]
        for range in ranges {
            XCTAssertNil(
                typedTextReplacement(value: "\u{1F642}x", selection: range, text: "X"),
                "location \(range.location) length \(range.length)"
            )
        }
    }

    // MARK: - Differential check against a brute-force reference

    /// Splices UTF-16 arrays directly. Rejects an out-of-bounds range and a start or end between a high and a low
    /// surrogate.
    private func reference(value: String, selection: CFRange, text: String) -> (value: String, caret: Int)? {
        let units = Array(value.utf16)
        let location = selection.location
        let length = selection.length
        guard location >= 0, length >= 0, location <= units.count, length <= units.count - location else {
            return nil
        }
        func isBetweenSurrogates(_ offset: Int) -> Bool {
            guard offset > 0, offset < units.count else {
                return false
            }
            return UTF16.isLeadSurrogate(units[offset - 1]) && UTF16.isTrailSurrogate(units[offset])
        }
        guard !isBetweenSurrogates(location), !isBetweenSurrogates(location + length) else {
            return nil
        }
        let inserted = Array(text.utf16)
        let spliced = Array(units[..<location]) + inserted + Array(units[(location + length)...])
        return (String(decoding: spliced, as: UTF16.self), location + inserted.count)
    }

    /// A fixed-seed linear congruential generator, so a failing input reproduces.
    private struct SeededGenerator {
        var state: UInt64

        mutating func next(below bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    private static let pieces: [String] = [
        "a", "Z", " ", "\u{1F642}", "\u{1D538}", "e\u{301}",
        // Swift strings cannot hold a lone surrogate: decoding one gives U+FFFD, a single BMP unit.
        String(decoding: [0xD83D] as [UInt16], as: UTF16.self),
    ]

    private func randomString(_ generator: inout SeededGenerator) -> String {
        var units: [UInt16] = []
        let target = generator.next(below: 9)
        while units.count < target {
            let piece = Array(Self.pieces[generator.next(below: Self.pieces.count)].utf16)
            if units.count + piece.count > 8 {
                break
            }
            units += piece
        }
        return String(decoding: units, as: UTF16.self)
    }

    private func assertAgrees(value: String, selection: CFRange, text: String, file: StaticString = #filePath, line: UInt = #line) {
        let actual = typedTextReplacement(value: value, selection: selection, text: text)
        let expected = reference(value: value, selection: selection, text: text)
        let context = "value \(Array(value.utf16)) location \(selection.location) length \(selection.length)"
        XCTAssertEqual(actual == nil, expected == nil, context, file: file, line: line)
        if let actual, let expected {
            XCTAssertEqual(Array(actual.value.utf16), Array(expected.value.utf16), context, file: file, line: line)
            XCTAssertEqual(actual.caret, expected.caret, context, file: file, line: line)
        }
    }

    func testSmallInputsAgreeWithTheReference() {
        var generator = SeededGenerator(state: 0x5EED_1234)
        let texts = ["X", "\u{1F680}", ""]
        for round in 0..<500 {
            let value = randomString(&generator)
            let count = value.utf16.count
            let text = texts[round % texts.count]
            for location in -1...(count + 1) {
                for length in -1...(count + 1) {
                    assertAgrees(value: value, selection: CFRange(location: location, length: length), text: text)
                }
            }
        }
    }

    func testLargeInputAgreesWithTheReferenceQuickly() {
        // Seven UTF-16 units per block; the range starts and ends on block boundaries, so it splits no surrogate pair.
        let value = String(repeating: "ab\u{1F642}e\u{301}c", count: 100_000 / 7) + "abcde"
        XCTAssertEqual(value.utf16.count, 100_000)
        let selection = CFRange(location: 50_001, length: 700)
        let start = Date()
        let actual = typedTextReplacement(value: value, selection: selection, text: "X\u{1F680}")
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 1.0)
        assertAgrees(value: value, selection: selection, text: "X\u{1F680}")
        XCTAssertNotNil(actual)
    }

    // MARK: - Splice base

    private func spliceBase(
        _ value: String,
        known: Set<String> = [],
        placeholders: [String] = [],
        descendantTexts: [String] = [],
        reads: inout [String]
    ) -> String {
        var log: [String] = []
        let base = typedTextSpliceBase(
            reportedValue: value,
            isKnownPlaceholder: { known.contains(normalizeEditablePlaceholderText($0)) },
            readPlaceholders: {
                log.append("placeholders")
                return placeholders
            },
            readDescendantTexts: {
                log.append("descendants")
                return descendantTexts
            }
        )
        reads = log
        return base
    }

    func testRealTextIsTheSpliceBaseWithoutReadingTheDescendants() {
        var reads: [String] = []
        XCTAssertEqual(spliceBase("hello world", placeholders: ["Search"], reads: &reads), "hello world")
        XCTAssertEqual(reads, ["placeholders"])
    }

    func testBlankValueIsKeptAsReportedWithoutFurtherReads() {
        var reads: [String] = []
        XCTAssertEqual(spliceBase(" \u{200B}\n", placeholders: [""], reads: &reads), " \u{200B}\n")
        XCTAssertEqual(reads, [])
    }

    func testValueEqualToAPlaceholderAttributeIsReplaced() {
        var reads: [String] = []
        XCTAssertEqual(spliceBase("\u{200B}Search ", placeholders: ["Name", " Search"], reads: &reads), "")
        XCTAssertEqual(reads, ["placeholders", "descendants"])
    }

    func testKnownPlaceholderTextIsReplacedWithoutReadingTheAttributes() {
        var reads: [String] = []
        XCTAssertEqual(
            spliceBase("\u{200B}Say hi ", known: ["Say hi"], descendantTexts: [" Say hi", "  "], reads: &reads),
            ""
        )
        XCTAssertEqual(reads, ["descendants"])
    }

    func testRealTextBelowAPlaceholderMatchKeepsTheReportedValue() {
        var reads: [String] = []
        XCTAssertEqual(spliceBase("Search", placeholders: ["Search"], descendantTexts: ["Search"], reads: &reads), "Search")
        XCTAssertEqual(reads, ["placeholders", "descendants"])
    }
}
