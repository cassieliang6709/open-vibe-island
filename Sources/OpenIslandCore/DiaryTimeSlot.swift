import Foundation

/// Splits a leading time slot such as `14:00–14:15` off a todo.
enum DiaryTimeSlot {
    struct Split: Equatable {
        var title: String
        var start: Date?
        var end: Date?
    }

    private static let pattern =
        #"^(\d{1,2})[:：](\d{2})\s*[-~–—～]\s*(\d{1,2})[:：](\d{2})(?!\d)[\s:：|｜,，]*"#
    /// An end before the start means past midnight, up to this long. Beyond
    /// it the slot is more likely a typo, and the text is left alone.
    private static let longestOvernight: TimeInterval = 12 * 3_600

    /// `text` must already be cleaned of inline Markdown, which removes the
    /// bold markers around `**14:00–14:15**`.
    static func split(_ text: String, on day: Date, calendar: Calendar) -> Split {
        let untouched = Split(title: text)
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let matched = Range(match.range, in: text) else { return untouched }
        let numbers = (1...4).compactMap { Range(match.range(at: $0), in: text).flatMap { Int(text[$0]) } }
        guard numbers.count == 4,
              let start = date(hour: numbers[0], minute: numbers[1], on: day, calendar: calendar),
              var end = date(hour: numbers[2], minute: numbers[3], on: day, calendar: calendar),
              start != end else { return untouched }
        if end < start {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: end),
                  nextDay.timeIntervalSince(start) <= longestOvernight else { return untouched }
            end = nextDay
        }
        let title = String(text[matched.upperBound...]).trimmingCharacters(in: .whitespaces)
        return Split(title: title.isEmpty ? text : title, start: start, end: end)
    }

    /// Accepts `24:00` as the following midnight.
    private static func date(hour: Int, minute: Int, on day: Date, calendar: Calendar) -> Date? {
        guard (0...59).contains(minute), (0...23).contains(hour) || (hour == 24 && minute == 0) else { return nil }
        let midnight = calendar.startOfDay(for: day)
        if hour == 24 {
            return calendar.date(byAdding: .day, value: 1, to: midnight)
        }
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: midnight)
    }
}
