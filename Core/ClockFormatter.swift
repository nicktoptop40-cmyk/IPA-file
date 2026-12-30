import Foundation

enum ClockFormatter {
    static func time(_ date: Date, uses24Hour: Bool, timeZone: TimeZone = .current) -> String {
        format(date, pattern: uses24Hour ? "HH:mm" : "h:mm a", locale: "en_US_POSIX", timeZone: timeZone)
    }

    static func longDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        format(date, pattern: "EEEE, d 'de' MMMM", locale: "pt_BR", timeZone: timeZone)
    }

    static func shortDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        format(date, pattern: "dd/MM", locale: "pt_BR", timeZone: timeZone)
    }

    private static func format(_ date: Date, pattern: String, locale: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
