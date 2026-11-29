import XCTest

final class StringCatalogTests: XCTestCase {
    func testStringCatalogCoversUIStrings() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let catalogURL = root.appendingPathComponent("Sources/GrokUsage/Resources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        XCTAssertEqual(catalog?["sourceLanguage"] as? String, "en")
        let strings = try XCTUnwrap(catalog?["strings"] as? [String: Any])
        let pattern = try NSRegularExpression(pattern: #"L\.(?:tr|format)\(\s*"((?:\\.|[^"\\])*)""#)
        let app = root.appendingPathComponent("Sources/GrokUsage")
        let files = try FileManager.default.subpathsOfDirectory(atPath: app.path).filter { $0.hasSuffix(".swift") }
        var used = Set<String>()
        for file in files {
            let source = try String(contentsOf: app.appendingPathComponent(file), encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            pattern.enumerateMatches(in: source, range: range) { match, _, _ in
                guard let match, match.numberOfRanges > 1, let slice = Range(match.range(at: 1), in: source) else { return }
                used.insert(String(source[slice]).replacingOccurrences(of: "\\\"", with: "\""))
            }
            if source.contains("Text(\"") && !file.hasSuffix("UsagePopoverView.swift") {
                XCTFail("Hard-coded Text in \(file)")
            }
        }
        XCTAssertFalse(used.isEmpty)
        for key in used.sorted() {
            let entry = strings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            let english = localizations?["en"] as? [String: Any]
            let unit = english?["stringUnit"] as? [String: Any]
            XCTAssertEqual(unit?["value"] as? String, key, "Missing English catalog entry for \(key)")
        }
        let unused = Set(strings.keys).subtracting(used)
        XCTAssertEqual(unused, [], "Unused catalog entries: \(unused.sorted())")
    }
}
