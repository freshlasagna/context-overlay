// Reading, filtering and sorting the session files, and the text of the button and its menu. No UI.
import Foundation

struct SessionInfo: Equatable {
    let sessionId: String
    let project: String
    let remainingPercent: Int
    let updatedAt: Date
}

enum Band { case ok, amber, red }

/// `percentText` is coloured by `band`; `countText` follows it.
struct ButtonLabel: Equatable {
    let percentText: String
    let countText: String
    let band: Band
}

struct MenuRow: Equatable {
    let percentText: String
    let project: String
    let ageText: String
    let band: Band
}

private let redBelow = 15
private let amberBelow = 30
private let validPercents = 0...100
private let deleteAfter: TimeInterval = 24 * 60 * 60

/// The JSON that feed.sh writes.
private struct SessionFile: Decodable {
    let sessionId: String
    let project: String
    let remainingPercent: Int
    let updatedAt: String

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case project
        case remainingPercent = "remaining_percent"
        case updatedAt = "updated_at"
    }
}

func band(_ percent: Int) -> Band {
    if percent < redBelow { return .red }
    if percent < amberBelow { return .amber }
    return .ok
}

/// The active sessions in `dir`, lowest remaining first. Also deletes session files older than one day.
func loadSessions(dir: URL, now: Date, activeWindow: TimeInterval) -> [SessionInfo] {
    let dateParser = ISO8601DateFormatter()
    return jsonFiles(in: dir)
        .compactMap { file -> SessionInfo? in
            guard let session = readSession(at: file, dateParser: dateParser) else { return nil }
            let age = now.timeIntervalSince(session.updatedAt)
            if age > deleteAfter {
                // If this fails the file is still not shown, and the next refresh tries again.
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            guard age <= activeWindow, validPercents.contains(session.remainingPercent) else { return nil }
            return session
        }
        .sorted(by: isListedBefore)
}

/// The button's text. `sessions` is in `loadSessions` order, so the first one has the least left.
func buttonLabel(_ sessions: [SessionInfo]) -> ButtonLabel? {
    guard let lowest = sessions.first else { return nil }
    return ButtonLabel(
        percentText: "\(lowest.remainingPercent)%",
        countText: " · \(sessions.count) ▾",
        band: band(lowest.remainingPercent))
}

/// One menu row per session, in the order given.
func menuRows(_ sessions: [SessionInfo], now: Date) -> [MenuRow] {
    sessions.map { session in
        MenuRow(
            percentText: "\(session.remainingPercent)%",
            project: singleLine(session.project),
            ageText: ageText(since: session.updatedAt, now: now),
            band: band(session.remainingPercent))
    }
}

/// How long ago, in whole minutes. A date in the future counts as now.
func ageText(since date: Date, now: Date) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    return minutes < 1 ? "now" : "\(minutes) min"
}

/// Non-hidden regular `*.json` files directly inside `dir`. Links and folders are left out.
private func jsonFiles(in dir: URL) -> [URL] {
    // A folder that cannot be listed (normally: no session has reported yet) has no sessions.
    let entries = (try? FileManager.default.contentsOfDirectory(
        at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)) ?? []
    return entries.filter { entry in
        entry.pathExtension == "json"
            && (try? entry.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }
}

/// Nil when the file cannot be read or is not a session file.
private func readSession(at file: URL, dateParser: ISO8601DateFormatter) -> SessionInfo? {
    guard let data = try? Data(contentsOf: file),
        let record = try? JSONDecoder().decode(SessionFile.self, from: data),
        let updatedAt = dateParser.date(from: record.updatedAt)
    else { return nil }
    return SessionInfo(
        sessionId: record.sessionId,
        project: record.project,
        remainingPercent: record.remainingPercent,
        updatedAt: updatedAt)
}

/// Lowest remaining first, then newest first. The id keeps full ties from swapping places between refreshes.
private func isListedBefore(_ first: SessionInfo, _ second: SessionInfo) -> Bool {
    // `updatedAt` is crossed over on purpose: the later date sorts first.
    (first.remainingPercent, second.updatedAt, first.sessionId)
        < (second.remainingPercent, first.updatedAt, second.sessionId)
}

/// Tabs separate the menu's columns and a newline would split a row, so both become spaces.
private func singleLine(_ text: String) -> String {
    String(text.map { $0.isNewline || $0 == "\t" ? " " : $0 })
}
