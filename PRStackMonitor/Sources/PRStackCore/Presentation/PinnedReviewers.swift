import Foundation

/// The reviewers the user wants on every row of a repository, whether or not they were asked.
///
/// Stored as the text the user typed, per repository, and parsed here. Keeping the raw text
/// is what lets the Settings field round-trip exactly — a trailing comma mid-typing is not
/// eaten — while everything that reads the list sees clean logins.
///
/// Keyed like ``TagPatterns``: by `nameWithOwner`, case-insensitively, and not per account. A
/// repository's reviewers are the same people whoever is looking.
public struct PinnedReviewers: Equatable, Sendable {
    /// Lowercased `nameWithOwner` → logins in the order typed, deduplicated.
    public private(set) var byRepository: [String: [String]]

    public init(_ text: [String: String] = [:]) {
        byRepository = [:]
        for (repository, value) in text {
            let key = PinnedReviewers.key(repository)
            let logins = PinnedReviewers.parse(value)
            guard !key.isEmpty, !logins.isEmpty else { continue }
            byRepository[key] = logins
        }
    }

    public static let none = PinnedReviewers()

    public func logins(for repository: String) -> [String] {
        byRepository[PinnedReviewers.key(repository)] ?? []
    }

    /// Commas, spaces and newlines all separate; a leading `@` is dropped, because that is
    /// how a login is written everywhere else on GitHub. The first spelling of a login wins
    /// when the same one appears twice in different case.
    public static func parse(_ text: String) -> [String] {
        var seen: Set<String> = []
        var logins: [String] = []
        for part in text.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            var login = Substring(part)
            while login.first == "@" { login = login.dropFirst() }
            guard !login.isEmpty, seen.insert(login.lowercased()).inserted else { continue }
            logins.append(String(login))
        }
        return logins
    }

    private static func key(_ repository: String) -> String {
        repository.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
