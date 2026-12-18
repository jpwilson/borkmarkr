import Foundation
/// `swiftc -parse-as-library -o /tmp/saved-content-tests Core/SavedContent.swift Scripts/test_saved_content.swift && /tmp/saved-content-tests`
@main enum SavedContentTests {
    struct Fixture: Decodable { let raw: String; let body: String?; let platform: String; let want: String }
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Scripts/fixtures/saved_content.json"))
        let fixtures = try JSONDecoder().decode([Fixture].self, from: data)
        for f in fixtures {
            precondition(SavedContent.title(f.raw, body: f.body, platform: f.platform) == f.want, f.raw)
        }
        // Titles with line breaks. Swift-only for now: the web's
        // `docs/saved-content.js` fix lands on another branch, and these
        // move into the shared fixture once both sides pass them.
        let multiline: [(raw: String, body: String?, want: String)] = [
            ("Sample Lab on X: \"A new model is out.\n\nHere is what it does\"", nil,
             "A new model is out. Here is what it does"),
            ("Sample on X:\n\"first line\nsecond line\"", nil, "first line second line"),
            ("Sample on Instagram: “a caption\nwith a break”", nil, "a caption with a break"),
            ("Sample\non X: \"text after a broken name\"", nil, "text after a broken name"),
            ("Sample (@sample) on X\n", "The post's own words.", "The post's own words."),
            ("Sample on X: \"\"", "The post's own words.", "The post's own words."),
        ]
        for c in multiline {
            let got = SavedContent.title(c.raw, body: c.body, platform: "x")
            precondition(got == c.want, "\(c.raw.debugDescription) → \(got.debugDescription)")
        }
        precondition(SavedContent.breadcrumb(topic: "Health", subtopic: "Green light") == "Health › Green light")
        precondition(SavedContent.breadcrumb(topic: nil, subtopic: nil).isEmpty)
        precondition(SavedContent.excerpt("  a useful\ncaption  ") == "a useful caption")
        precondition(SavedContent.excerpt("Sign in to continue") == nil)
        print("Saved content: shared fixtures, line breaks and breadcrumbs passed.")
    }
}
