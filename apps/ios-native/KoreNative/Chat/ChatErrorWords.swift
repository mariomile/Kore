import Foundation

/// What went wrong with an answer, in a sentence that says what to do next.
/// The providers and the CLIs write their errors for who builds on them.
enum ChatErrorWords {
    /// The words for an error as it came. One Kore doesn't know stays as it is.
    static func plain(_ raw: String) -> String {
        if let limit = limit(raw) { return limit }
        let lower = raw.lowercased()
        return known.first { $0.signs.contains(where: lower.contains) }?.words ?? raw
    }

    private static let known: [(signs: [String], words: String)] = [
        (["autocompact", "prompt is too long", "context_length_exceeded", "maximum context length", "context window", "conversation is too long",
          "input is too long", "exceeds the maximum number of tokens"],
         "This conversation got too long for the model. Start a new chat to go on."),
        (["credit balance is too low", "insufficient_quota", "exceeded your current quota", "insufficient credits"],
         "Your account with this model\u{2019}s provider is out of credit. Add some there, or pick another model."),
        (["overloaded", "at capacity", "service unavailable"],
         "The model is busy right now. Try again in a moment."),
        (["rate_limit_error", "too many requests"],
         "Too many requests right now. Try again in a moment."),
        (["issue with the selected model", "model_not_found", "does not exist or you do not have access", "not_found_error", "model: claude"],
         "Your account can\u{2019}t use this model. Pick another one."),
        (["fetch failed", "enotfound", "econnrefused", "econnreset", "etimedout", "getaddrinfo", "socket hang up", "unable to connect to api", "connection error"],
         "Kore couldn\u{2019}t reach the model. Check your connection and try again."),
    ]

    /// Claude Code's limit, with the second it ends: "Claude AI usage limit reached|1735603200".
    private static func limit(_ raw: String) -> String? {
        guard let match = raw.firstMatch(of: #/usage limit reached\|(\d{9,11})\b/#), let end = TimeInterval(match.1) else { return nil }
        let date = Date(timeIntervalSince1970: end)
        let today = Calendar.current.isDateInToday(date)
        return "You\u{2019}ve reached your Claude limit. It starts again \(today ? "at" : "on") \(date.formatted(date: today ? .omitted : .abbreviated, time: .shortened))."
    }
}
