import Foundation

@main
@MainActor
struct CoreTests {
    static var failures = 0

    static let now = Date(timeIntervalSince1970: 1_795_857_300)
    static let minute: TimeInterval = 60
    static let hour: TimeInterval = 60 * 60
    static let window: TimeInterval = 60 * 60

    static func main() {
        testOrderingAndTies()
        testActiveWindow()
        testInvalidFilesAreIgnored()
        testPercentLimits()
        testSameProjectTwice()
        testHiddenAndOtherFilesAreIgnored()
        testMissingFolder()
        testOldFilesAreDeleted()
        testNothingElseIsDeleted()
        testBand()
        testButtonLabel()
        testMenuRows()
        testAgeText()

        if failures > 0 {
            print("\(failures) check(s) failed")
            exit(1)
        }
        print("all checks passed")
    }

    static func check(_ condition: Bool, _ message: String) {
        if !condition {
            failures += 1
            print("FAIL: \(message)")
        }
    }

    // MARK: - loadSessions

    static func testOrderingAndTies() {
        withFolder { dir in
            write(dir, "high.json", json(id: "high", percent: 80, age: minute))
            write(dir, "tie-older.json", json(id: "tie-older", percent: 40, age: 10 * minute))
            write(dir, "low.json", json(id: "low", percent: 5, age: 30 * minute))
            write(dir, "tie-newer.json", json(id: "tie-newer", percent: 40, age: 2 * minute))
            write(dir, "same-b.json", json(id: "same-b", percent: 90, age: minute))
            write(dir, "same-a.json", json(id: "same-a", percent: 90, age: minute))

            let ids = load(dir).map(\.sessionId)

            check(
                ids == ["low", "tie-newer", "tie-older", "high", "same-a", "same-b"],
                "lowest first, ties newest first, then by id; got \(ids)")
        }
        withFolder { dir in
            write(dir, "abc123.json", json(id: "abc123", project: "web-app", percent: 38, age: 0))

            let expected = SessionInfo(sessionId: "abc123", project: "web-app", remainingPercent: 38, updatedAt: now)

            check(load(dir) == [expected], "all four fields are read; got \(load(dir))")
        }
        withFolder { dir in
            write(dir, "literal.json", #"{"session_id":"literal","project":"p","remaining_percent":50,"updated_at":"2026-11-28T09:15:00Z"}"#)
            let parsed = ISO8601DateFormatter().date(from: "2026-11-28T09:15:00Z")!

            let sessions = loadSessions(dir: dir, now: parsed.addingTimeInterval(minute), activeWindow: window)

            check(sessions.map(\.updatedAt) == [parsed], "the timestamp format from feed.sh is read; got \(sessions)")
        }
    }

    static func testActiveWindow() {
        withFolder { dir in
            write(dir, "in.json", json(id: "in", percent: 50, age: 59 * minute))
            write(dir, "edge.json", json(id: "edge", percent: 51, age: 60 * minute))
            write(dir, "out.json", json(id: "out", percent: 10, age: 61 * minute))

            let ids = load(dir).map(\.sessionId)

            check(ids == ["in", "edge"], "59 and 60 minutes are active, 61 is not; got \(ids)")
            check(exists(dir, "out.json"), "an inactive file younger than a day is kept")
        }
    }

    static func testInvalidFilesAreIgnored() {
        withFolder { dir in
            let stamp = timestamp(age: minute)
            write(dir, "good.json", json(id: "good", percent: 50, age: minute))
            write(dir, "corrupt.json", #"{"session_id":"corrupt","proj"#)
            write(dir, "empty.json", "")
            write(dir, "array.json", "[]")
            write(dir, "over.json", json(id: "over", percent: 140, age: minute))
            write(dir, "text-percent.json", record(id: #""a""#, percent: #""38""#, updated: "\"\(stamp)\""))
            write(dir, "fraction.json", record(id: #""b""#, percent: "38.5", updated: "\"\(stamp)\""))
            write(dir, "bool-percent.json", record(id: #""c""#, percent: "true", updated: "\"\(stamp)\""))
            write(dir, "null-percent.json", record(id: #""d""#, percent: "null", updated: "\"\(stamp)\""))
            write(dir, "number-id.json", record(id: "7", percent: "38", updated: "\"\(stamp)\""))
            write(dir, "number-date.json", record(id: #""e""#, percent: "38", updated: "1795857300"))
            write(dir, "bad-date.json", record(id: #""f""#, percent: "38", updated: #""yesterday""#))
            write(dir, "missing.json", #"{"session_id":"g","remaining_percent":38,"updated_at":"\#(stamp)"}"#)

            let ids = load(dir).map(\.sessionId)

            check(ids == ["good"], "only the valid file is returned; got \(ids)")
        }
    }

    static func testPercentLimits() {
        withFolder { dir in
            write(dir, "below.json", json(id: "below", percent: -1, age: minute))
            write(dir, "zero.json", json(id: "zero", percent: 0, age: minute))
            write(dir, "full.json", json(id: "full", percent: 100, age: minute))
            write(dir, "above.json", json(id: "above", percent: 101, age: minute))

            let ids = load(dir).map(\.sessionId)

            check(ids == ["zero", "full"], "0 and 100 are valid, -1 and 101 are not; got \(ids)")
        }
    }

    static func testSameProjectTwice() {
        withFolder { dir in
            write(dir, "one.json", json(id: "one", project: "web-app", percent: 20, age: minute))
            write(dir, "two.json", json(id: "two", project: "web-app", percent: 20, age: minute))

            let ids = load(dir).map(\.sessionId)

            check(ids == ["one", "two"], "two sessions in one project are both returned; got \(ids)")
        }
    }

    static func testHiddenAndOtherFilesAreIgnored() {
        withFolder { dir in
            write(dir, ".context-overlay.ab12.json", json(id: "hidden", percent: 10, age: minute))
            write(dir, ".context-overlay.cd34", json(id: "temp", percent: 10, age: minute))
            write(dir, "notes.txt", json(id: "text", percent: 10, age: minute))
            write(dir, "sub/nested.json", json(id: "nested", percent: 10, age: minute))

            check(load(dir).isEmpty, "only non-hidden *.json files in the folder are read; got \(load(dir))")
        }
    }

    static func testMissingFolder() {
        withFolder { dir in
            let sessions = load(dir.appendingPathComponent("not-there"))

            check(sessions.isEmpty, "a missing folder gives no sessions")
        }
    }

    static func testOldFilesAreDeleted() {
        withFolder { dir in
            write(dir, "day-old.json", json(id: "day-old", percent: 50, age: 25 * hour))
            write(dir, "just-over.json", json(id: "just-over", percent: 50, age: 24 * hour + 1))
            write(dir, "old-over.json", json(id: "old-over", percent: 140, age: 48 * hour))
            write(dir, "just-under.json", json(id: "just-under", percent: 50, age: 24 * hour))
            write(dir, "recent.json", json(id: "recent", percent: 50, age: 23 * hour))

            let sessions = load(dir)

            check(sessions.isEmpty, "none of these are active; got \(sessions)")
            check(!exists(dir, "day-old.json"), "a file older than a day is deleted")
            check(!exists(dir, "just-over.json"), "a file one second over a day old is deleted")
            check(!exists(dir, "old-over.json"), "an old file that parses is deleted whatever its percent")
            check(exists(dir, "just-under.json"), "a file exactly a day old is kept")
            check(exists(dir, "recent.json"), "a file younger than a day is kept")
        }
        withFolder { dir in
            write(dir, "old.json", json(id: "old", percent: 50, age: 25 * hour))

            let sessions = loadSessions(dir: dir, now: now, activeWindow: 48 * hour)

            check(sessions.isEmpty, "a deleted file is not returned, even inside a long window")
        }
    }

    static func testNothingElseIsDeleted() {
        withFolder { root in
            let dir = root.appendingPathComponent("sessions")
            let old = json(id: "old", percent: 50, age: 48 * hour)
            let kept = [
                ".hidden.json",
                "notes.txt",
                "no-extension",
                "sub/nested.json",
                "folder.json/inside.json",
                "corrupt.json",
                "bad-date.json",
                "wrong-type.json",
            ]
            for name in kept.prefix(5) {
                write(dir, name, old)
            }
            write(dir, "corrupt.json", "{")
            write(dir, "bad-date.json", record(id: #""a""#, percent: "50", updated: #""2001""#))
            write(dir, "wrong-type.json", record(id: #""b""#, percent: #""50""#, updated: #""2001-01-01T00:00:00Z""#))
            write(root, "outside.json", old)
            let link = dir.appendingPathComponent("link.json")
            attempt("create link") {
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("outside.json"))
            }

            let sessions = load(dir)

            check(sessions.isEmpty, "nothing here is a session; got \(sessions)")
            for name in kept {
                check(exists(dir, name), "\(name) is not deleted")
            }
            check(exists(dir, "link.json"), "a symbolic link is not deleted")
            check(exists(root, "outside.json"), "a file outside the folder is not deleted")
        }
    }

    // MARK: - band, button and menu

    static func testBand() {
        let cases: [(Int, Band)] = [(0, .red), (14, .red), (15, .amber), (29, .amber), (30, .ok), (100, .ok)]
        for (percent, expected) in cases {
            check(band(percent) == expected, "band(\(percent)) is \(expected); got \(band(percent))")
        }
    }

    static func testButtonLabel() {
        let three = [session("web-app", 10), session("api-server", 20), session("docs-site", 84)]

        let many = buttonLabel(three)
        let one = buttonLabel([session("docs-site", 63)])
        let none = buttonLabel([])

        check(
            many == ButtonLabel(percentText: "10%", countText: " · 3 ▾", band: .red),
            "the first (lowest) session and the number of sessions; got \(String(describing: many))")
        check(
            one == ButtonLabel(percentText: "63%", countText: " · 1 ▾", band: .ok),
            "one session still shows its count; got \(String(describing: one))")
        check(none == nil, "no sessions give no button; got \(String(describing: none))")
    }

    static func testMenuRows() {
        let sessions = [
            SessionInfo(
                sessionId: "a", project: "web-app-with-a-long-name", remainingPercent: 14,
                updatedAt: now.addingTimeInterval(-16 * minute)),
            SessionInfo(sessionId: "b", project: "two\nlines\tand tab", remainingPercent: 71, updatedAt: now),
        ]

        let rows = menuRows(sessions, now: now)

        check(
            rows == [
                MenuRow(percentText: "14%", project: "web-app-with-a-long-name", ageText: "16 min", band: .red),
                MenuRow(percentText: "71%", project: "two lines and tab", ageText: "now", band: .ok),
            ],
            "every session in the given order, full names on one line; got \(rows)")
        check(menuRows([], now: now).isEmpty, "no sessions give no rows")
        let many = (1...12).map { session("p\($0)", $0) }
        check(menuRows(many, now: now).count == 12, "no session is left out of the menu")
    }

    static func testAgeText() {
        let cases: [(TimeInterval, String)] = [
            (-90, "now"), (0, "now"), (59, "now"), (60, "1 min"), (119, "1 min"), (120, "2 min"), (60 * minute, "60 min"),
        ]
        for (age, expected) in cases {
            let text = ageText(since: now.addingTimeInterval(-age), now: now)
            check(text == expected, "\(age) seconds old shows as \(expected); got \(text)")
        }
    }

    // MARK: - Helpers

    static func session(_ project: String, _ percent: Int) -> SessionInfo {
        SessionInfo(sessionId: project, project: project, remainingPercent: percent, updatedAt: now)
    }

    static func load(_ dir: URL) -> [SessionInfo] {
        loadSessions(dir: dir, now: now, activeWindow: window)
    }

    static func timestamp(age: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(-age))
    }

    /// A session file body from raw JSON values, so that wrong types can be written.
    static func record(id: String, percent: String, updated: String) -> String {
        #"{"session_id":\#(id),"project":"p","remaining_percent":\#(percent),"updated_at":\#(updated)}"#
    }

    static func json(id: String, project: String = "p", percent: Int, age: TimeInterval) -> String {
        #"{"session_id":"\#(id)","project":"\#(project)","remaining_percent":\#(percent),"updated_at":"\#(timestamp(age: age))"}"#
    }

    static func withFolder(_ body: (URL) -> Void) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("context-overlay-tests-\(UUID().uuidString)")
        attempt("create temp folder") {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        body(dir)
        attempt("remove temp folder") { try FileManager.default.removeItem(at: dir) }
    }

    static func write(_ dir: URL, _ name: String, _ content: String) {
        let url = dir.appendingPathComponent(name)
        attempt("write \(name)") {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: false, encoding: .utf8)
        }
    }

    static func exists(_ dir: URL, _ name: String) -> Bool {
        // attributesOfItem does not follow a symbolic link, so this sees the link itself.
        (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(name).path)) != nil
    }

    static func attempt(_ what: String, _ body: () throws -> Void) {
        do {
            try body()
        } catch {
            check(false, "\(what): \(error)")
        }
    }
}
