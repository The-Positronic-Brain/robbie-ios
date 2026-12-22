import Foundation

/* Times and lengths as the screens write them (Android `Common.kt`). English, like the rest of the app. */

public func formatDuration(_ ms: Int64) -> String {
    let total = max(ms / 1000, 0)
    return String(format: "%lld:%02lld", total / 60, total % 60)
}

/// What is happening to a note, in words.
public func stateLabel(_ state: String) -> String {
    switch state {
    case "received", "stored": return "Waiting to transcribe"
    case "parsed": return "Transcribing"
    case "segmented", "indexed", "available": return "Transcribed"
    case "failed": return "Transcription failed"
    default: return state
    }
}

private func formatted(_ date: Date, _ pattern: String, _ timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = timeZone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
}

private func daysBetween(_ from: Date, _ to: Date, _ timeZone: TimeZone) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents(
        [.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)
    )
    return parts.day ?? 0
}

/// "Today", "Yesterday", or "Monday 3 September".
public func dayLabel(_ iso: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let instant = parseInstant(iso) else { return "Earlier" }
    switch daysBetween(instant, now, timeZone) {
    case 0: return "Today"
    case 1: return "Yesterday"
    default: return formatted(instant, "EEEE d MMMM", timeZone)
    }
}

public func timeLabel(_ iso: String, timeZone: TimeZone = .current) -> String {
    guard let instant = parseInstant(iso) else { return "" }
    return formatted(instant, "HH:mm", timeZone)
}

/// "4 min ago". Coarse on purpose.
public func relativeLabel(_ iso: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let instant = parseInstant(iso) else { return "" }
    let seconds = now.timeIntervalSince(instant)
    let minutes = Int(seconds / 60)
    let hours = minutes / 60
    let days = hours / 24
    if minutes < 1 { return "just now" }
    if minutes < 60 { return "\(minutes) min ago" }
    if hours < 24 { return "\(hours) h ago" }
    if days == 1 { return "yesterday" }
    if days < 7 { return "\(days) days ago" }
    return formatted(instant, "EEEE d MMMM", timeZone)
}

/// "Due today", "Due tomorrow", "Due Friday", "Due 10 Jan", or "Overdue".
public func dueLabel(_ iso: String, now: Date = Date(), timeZone: TimeZone = .current) -> String {
    guard let instant = parseInstant(iso) else { return "Due" }
    let days = daysBetween(now, instant, timeZone)
    if days < 0 { return "Overdue" }
    if days == 0 { return "Due today" }
    if days == 1 { return "Due tomorrow" }
    if days < 7 { return "Due \(formatted(instant, "EEEE", timeZone))" }
    return "Due \(formatted(instant, "d MMM", timeZone))"
}
