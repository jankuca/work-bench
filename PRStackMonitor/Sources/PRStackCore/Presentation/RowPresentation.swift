import Foundation

// Everything the row view draws, decided here rather than in SwiftUI.
//
// The seam is deliberate and it is not the usual one. Colour is named semantically
// (``StatusTone``) and resolved to literal values in `PanelUI/Tokens.swift`; wording,
// ordering and *which* elements exist are decided here. That puts every rule worth a test
// — the status phrase, the meta line's composition, the release track, the spine's
// direction — in a module that builds and tests on Linux, and leaves the AppKit layer
// with nothing but geometry and colour.
//
// It moves one thing across the line that `PanelModel` had left on the view's side: the
// per-row status phrase. `PanelSummary`'s comment still holds for the header — core
// counts, the view words it — because the header's wording is a sentence about the panel.
// A row's phrase is not: `2 checks failed` needs `CheckRollup.failingCount` and
// `waiting on #4127` needs the parent's number, so leaving it to the view means the view
// re-derives from the domain model. Better to derive it once, where it can be pinned.

// MARK: - Semantic roles

/// The colour role of a status. `PanelUI/Tokens.swift` is the only place these become
/// literal colours, in either appearance.
public enum StatusTone: String, Hashable, Sendable {
    /// Grey. Blocked, in review, closed — nothing to act on and nothing achieved.
    case neutral
    /// Red. The three attention statuses.
    case danger
    /// Green. Approved, ready to merge, released.
    case success
    /// Purple. Merged, waiting for a release tag.
    case merged
    /// Amber. No ``RowStatus`` maps to it — the release track's running segment is the
    /// only thing that carries it, since IMPLEMENTATION_PLAN §3 removed the amber pulsing
    /// deploy state the design used it for.
    case inFlight
    /// Indigo. A link affordance, never a state signal — which is why the Linear
    /// identifier is the one other colour the meta line permits.
    case accent
}

/// The mark inside the 16 pt status chip.
///
/// Shape carries the state as well as colour does, which is what keeps the panel readable
/// under `Differentiate without colour` (IMPLEMENTATION_PLAN §5).
public enum ChipGlyph: String, Hashable, Sendable {
    /// 6 pt dot — the live states.
    case dot
    /// 6×2 pt bar — waiting on something else, or closed. Nothing is happening.
    case bar
    /// A bar rotated 45° — a merge conflict, the one status that is a collision.
    case slash
}

/// Title weight and colour, as one value. 2a runs 500 → 560 across these three.
public enum TitleEmphasis: String, Hashable, Sendable {
    /// Weight 500, secondary text. Blocked, terminal, or snoozed — present but not asking.
    case dim
    /// Weight 520, primary text. The default.
    case normal
    /// Weight 560, primary text. Attention rows.
    case strong
}

/// One of the three 9×3 pt release segments.
public enum SegmentState: String, Hashable, Sendable {
    case empty
    case passing
    case failing
    case running

    /// `nil` is the unfilled track colour rather than a state — an empty segment is a
    /// stage not reached, not a stage that went grey.
    public var tone: StatusTone? {
        switch self {
        case .empty: return nil
        case .passing: return .success
        case .failing: return .danger
        case .running: return .inFlight
        }
    }
}

/// Which way the sleeve around the chips continues out of this row. Neither direction
/// means the row is not in a run at all and nothing is drawn; one direction is an end of
/// the run, which is where the sleeve caps.
public struct SpineDraw: Hashable, Sendable {
    public var drawsUp: Bool
    public var drawsDown: Bool

    public init(drawsUp: Bool, drawsDown: Bool) {
        self.drawsUp = drawsUp
        self.drawsDown = drawsDown
    }

    public static let none = SpineDraw(drawsUp: false, drawsDown: false)

    public var isVisible: Bool { drawsUp || drawsDown }

    public init(_ position: SpinePosition) {
        switch position {
        case .none: self.init(drawsUp: false, drawsDown: false)
        case .top: self.init(drawsUp: false, drawsDown: true)
        case .middle: self.init(drawsUp: true, drawsDown: true)
        case .base: self.init(drawsUp: true, drawsDown: false)
        }
    }
}

// MARK: - Meta line

/// One token on the meta line. The view joins them with a separator; the order here is
/// the order they render in.
public enum MetaToken: Hashable, Sendable {
    case number(Int)
    /// `owner/name`, only when the list spans more than one repository (PRD §12.3).
    case repository(String)
    /// The one status phrase. The only coloured *status* token on the line.
    case phrase(String, tone: StatusTone)
    case age(String)
    /// What a snoozed row is waiting for — `until #4127 is merged`, `wakes in 2h`. Tertiary,
    /// and right behind the `snoozed` phrase it explains: a snooze is a fact about the user,
    /// not about the pull request.
    case snooze(String)
    /// The primary Linear issue. Indigo, opens the issue. Last on the line: the pull
    /// request's own number is what the row is called, and the ticket is where the row
    /// points.
    case issue(identifier: String, url: URL)
    /// `+2` — how many further tickets this pull request resolves. Tertiary grey, so it
    /// reads as a count rather than a second link, and it opens a menu of all of them.
    case additionalIssues(count: Int)

    /// What the token reads as, for the accessibility label and the text report.
    public var text: String {
        switch self {
        case .number(let number): return "#\(number)"
        case .repository(let name): return name
        case .phrase(let phrase, _): return phrase
        case .age(let age): return age
        case .snooze(let snooze): return snooze
        case .issue(let identifier, _): return identifier
        case .additionalIssues(let count): return "+\(count)"
        }
    }
}

// MARK: - Reviewers

/// One avatar: the picture at ``avatarURL`` where there is one, with initials over a
/// login-derived colour as the fallback while it loads or when it fails.
public struct ReviewerBadge: Hashable, Sendable {
    public var login: String
    public var initials: String
    public var avatarURL: URL?
    /// The 3 pt ring: this reviewer's own state, not the row's. On a pinned reviewer, the
    /// fill of the whole circle.
    public var tone: StatusTone
    /// False only for a pinned reviewer who has neither reviewed nor been asked — the one
    /// kind of badge that stands for nobody on the pull request itself.
    public var isOnPullRequest: Bool
    /// What the reviewer actually did, for words rather than colour: ``tone`` folds three
    /// states into neutral and greys changes-requested on a snoozed row. Nil when unknown.
    public var state: ReviewState?

    public init(
        login: String,
        initials: String,
        avatarURL: URL?,
        tone: StatusTone,
        isOnPullRequest: Bool = true,
        state: ReviewState? = nil
    ) {
        self.login = login
        self.initials = initials
        self.avatarURL = avatarURL
        self.tone = tone
        self.isOnPullRequest = isOnPullRequest
        self.state = state
    }

    /// `login approved`, `login not requested` — how a pinned reviewer is read aloud and
    /// listed in the `+N` tooltip.
    public var pinnedDescription: String {
        guard isOnPullRequest else { return "\(login) not requested" }
        let described: String
        switch state {
        case .approved: described = "approved"
        case .changesRequested: described = "requested changes"
        case .commented: described = "commented"
        case .dismissed: described = "review dismissed"
        case .requested, .pending: described = "review requested"
        case nil: described = "reviewing"
        }
        return "\(login) \(described)"
    }

    /// GitHub's picture for a login the pull request did not report one for — a pinned
    /// reviewer nobody has asked yet. `github.com/<login>.png` redirects to the same image
    /// the API would have returned. Nil for anything that is not a plausible login, so a
    /// typo in Settings cannot become an arbitrary path.
    public static func profilePictureURL(for login: String) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        guard !login.isEmpty, login.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return URL(string: "https://github.com/\(login).png")
    }

    /// Up to two letters. Login parts win over raw prefixes, so `jan-kuca` reads `JK`
    /// rather than `JA`.
    public static func initials(for login: String) -> String {
        let parts = login
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .filter { !$0.isEmpty }
        guard let first = parts.first else { return "?" }
        if parts.count >= 2, let second = parts.dropFirst().first {
            return (String(first.prefix(1)) + String(second.prefix(1))).uppercased()
        }
        return String(first.prefix(2)).uppercased()
    }
}

// MARK: - Collapsed member

/// One pull request folded into a collapsed row — what the row menu lists, so each layer
/// can still be opened or woken on its own.
public struct CollapsedMember: Hashable, Sendable {
    public var id: PRID
    public var title: String
    public var url: URL
    public var isUnread: Bool

    public init(id: PRID, title: String, url: URL, isUnread: Bool) {
        self.id = id
        self.title = title
        self.url = url
        self.isUnread = isUnread
    }

    /// `#1402 Title`, truncated the way the snooze submenus truncate.
    public var menuTitle: String {
        SnoozeTarget.menuTitle(number: id.number, title: title)
    }
}

// MARK: - Row

/// One row of the panel, fully resolved.
public struct RowPresentation: Equatable, Sendable {
    /// At most this many avatars render; the rest become a count.
    public static let avatarLimit = 3
    /// At most this many pinned circles render; the rest become a count after them. A
    /// handful is the intent, and a long list typed into Settings would otherwise push the
    /// title off a 440 pt panel.
    public static let pinnedLimit = 4

    public var id: PRID
    public var title: String
    public var emphasis: TitleEmphasis
    public var url: URL
    /// The indigo gutter dot. The 5 pt gutter is reserved either way, so rows never
    /// shift when this flips.
    public var isUnread: Bool
    /// The warm row tint. Attention and nothing else — snooze suppresses it, and unread
    /// never causes it (IMPLEMENTATION_PLAN §5; the tint is the panel's only "act on
    /// this" signal, and spending it on "something changed" would make it mean neither).
    public var isTinted: Bool
    public var chipTone: StatusTone
    public var chipGlyph: ChipGlyph
    public var spine: SpineDraw
    public var meta: [MetaToken]
    /// The repository's pinned reviewers (``PinnedReviewers``), in the order the user
    /// listed them, present whether or not the pull request has them. Drawn first, as
    /// solid status circles, and never counted against ``avatarLimit``.
    public var pinnedReviewers: [ReviewerBadge]
    /// Pinned reviewers past ``pinnedLimit``, in pinned order. Drawn only as `+2`, but
    /// kept whole so the count's tooltip and the row's VoiceOver label can name them.
    public var overflowPinned: [ReviewerBadge]
    public var overflowPinnedReviewers: Int { overflowPinned.count }
    /// Everyone else, pinned reviewers removed.
    public var reviewers: [ReviewerBadge]
    /// Reviewers past ``avatarLimit``, rendered as `+2`.
    public var overflowReviewers: Int
    public var segments: [SegmentState]
    /// Done rows carry a ✕. Every keyboard action needs a pointer affordance (§5).
    public var isDismissible: Bool
    /// Snoozed, with its condition not met yet. The meta line already says what it waits
    /// for; this is what adds `Wake now` to the row menu and draws the whole row lighter,
    /// so the view does not have to read a display token back to find out.
    public var isSnoozed: Bool
    /// The other rows this one can be snoozed against, stack members first — what the
    /// `Until merged` and `Until released` submenus list. Filled in by
    /// ``PanelPresentation``, which is the level that can see the other rows.
    public var snoozeTargets: [SnoozeTarget]
    /// The primary issue's URL, for the `L` key and the identifier click.
    public var issueURL: URL?
    /// Every linked issue, primary first — what `+N` opens and what repeated `L` cycles.
    public var issues: [IssueRef]
    /// The pull requests this row stands for when it is a run of snoozed stack layers
    /// folded into one, top-most first and the bottom-most — the row's own ``id`` — last.
    /// Empty on an ordinary row. See ``collapsed(_:showsRepoName:now:)``.
    public var collapsedMembers: [CollapsedMember]

    public init(
        id: PRID,
        title: String,
        emphasis: TitleEmphasis,
        url: URL,
        isUnread: Bool,
        isTinted: Bool,
        chipTone: StatusTone,
        chipGlyph: ChipGlyph,
        spine: SpineDraw,
        meta: [MetaToken],
        pinnedReviewers: [ReviewerBadge] = [],
        overflowPinned: [ReviewerBadge] = [],
        reviewers: [ReviewerBadge],
        overflowReviewers: Int,
        segments: [SegmentState],
        isDismissible: Bool,
        isSnoozed: Bool,
        snoozeTargets: [SnoozeTarget] = [],
        issueURL: URL?,
        issues: [IssueRef],
        collapsedMembers: [CollapsedMember] = []
    ) {
        self.id = id
        self.title = title
        self.emphasis = emphasis
        self.url = url
        self.isUnread = isUnread
        self.isTinted = isTinted
        self.chipTone = chipTone
        self.chipGlyph = chipGlyph
        self.spine = spine
        self.meta = meta
        self.pinnedReviewers = pinnedReviewers
        self.overflowPinned = overflowPinned
        self.reviewers = reviewers
        self.overflowReviewers = overflowReviewers
        self.segments = segments
        self.isDismissible = isDismissible
        self.isSnoozed = isSnoozed
        self.snoozeTargets = snoozeTargets
        self.issueURL = issueURL
        self.issues = issues
        self.collapsedMembers = collapsedMembers
    }

    /// Whether this row is several snoozed pull requests folded into one.
    public var isCollapsed: Bool { !collapsedMembers.isEmpty }

    /// Every pull request the row's actions apply to: the folded members of a collapsed
    /// row, or the row's own pull request. `Mark read`, `Wake` and `Snooze` act on all of
    /// them — a collapsed row that woke only the one it is named after would leave the rest
    /// asleep behind a row that no longer says they are there. Opening is the exception:
    /// it opens the bottom-most, and marks only that one read.
    public var memberIDs: [PRID] {
        isCollapsed ? collapsedMembers.map(\.id) : [id]
    }

    /// `Wake all` on a collapsed row, so the menu and the rotor say how far it reaches.
    public var wakeTitle: String {
        isCollapsed ? "Wake all" : "Wake now"
    }

    /// One sentence for VoiceOver. The row is a single accessibility element: reading it
    /// as eight separate labels is how a list like this becomes unusable by ear.
    public var accessibilityLabel: String {
        var parts = [title]
        parts.append(contentsOf: meta.map(\.text))
        // The pinned circles are the one part of the trailing cluster the user asked to
        // always see, so they are read too; the row is one element and would hide them.
        // Every pinned reviewer, the ones folded into `+N` included: the count is all the
        // eye gets, but the ear has no tooltip to hover for the rest.
        let allPinned = pinnedReviewers + overflowPinned
        if !allPinned.isEmpty {
            parts.append("pinned: " + allPinned.map(\.pinnedDescription).joined(separator: ", "))
        }
        if isUnread { parts.append("unread") }
        return parts.joined(separator: ", ")
    }

    /// `Until merged` lists only open pull requests; `Until released` also lists the merged
    /// ones still waiting for a tag.
    public var mergeTargets: [SnoozeTarget] { snoozeTargets.filter(\.isOpen) }
    public var releaseTargets: [SnoozeTarget] { snoozeTargets }

    public static func make(
        row: PanelRow,
        showsRepoName: Bool,
        now: Date,
        pinned: PinnedReviewers = .none
    ) -> RowPresentation {
        let pullRequest = row.pullRequest
        // A snoozed row is grey, whatever it would otherwise be. The status underneath is
        // still the row's — it comes back the moment the row wakes — but red and green are
        // both asking for something, and asking is exactly what the user put it aside to
        // stop.
        let isSnoozed = row.snooze != nil
        let tone = isSnoozed ? StatusTone.neutral : StatusTone(row.status)
        let (pinnedReviewers, reviewers) = split(
            badges(for: pullRequest.reviews, isSnoozed: isSnoozed),
            pinning: pinned.logins(for: pullRequest.repo)
        )

        return RowPresentation(
            id: row.id,
            title: pullRequest.title,
            emphasis: emphasis(for: row),
            url: pullRequest.url,
            isUnread: row.isUnread,
            isTinted: row.isAttention,
            chipTone: tone,
            // The bar is "waiting on something else", which is what a snooze is. The slash a
            // conflict would draw is exactly the signal a snoozed row should not carry.
            chipGlyph: isSnoozed ? .bar : ChipGlyph(row.status),
            spine: SpineDraw(row.spine),
            meta: metaTokens(row: row, tone: tone, showsRepoName: showsRepoName, now: now),
            pinnedReviewers: Array(pinnedReviewers.prefix(pinnedLimit)),
            overflowPinned: Array(pinnedReviewers.dropFirst(pinnedLimit)),
            reviewers: Array(reviewers.prefix(avatarLimit)),
            overflowReviewers: max(0, reviewers.count - avatarLimit),
            segments: segments(for: row, isSnoozed: isSnoozed),
            isDismissible: row.status.belongsInDone,
            // `snooze` is already nil once the condition is met, so this is "asleep now"
            // rather than "has ever been snoozed".
            isSnoozed: isSnoozed,
            issueURL: row.primaryIssue?.url,
            issues: orderedIssues(of: pullRequest)
        )
    }

    // MARK: Collapsed

    /// Two or more adjacent snoozed layers of one stack run, as a single row.
    ///
    /// `rows` is the run segment in panel order — top-most first, bottom-most last — and
    /// every one of them is suppressed. The row is the **bottom-most** one's: its title,
    /// its link, its ticket and its snooze. That is the layer whose condition is the next
    /// thing that happens to the whole segment — the ones above it are snoozed on each
    /// other, `until #N is merged` one rung at a time, and only the bottom-most waits on a
    /// pull request that is awake. When it is met, that layer wakes and leaves the row, and
    /// the row shrinks by one.
    ///
    /// The number is the one thing of the bottom-most's the row does not show: the phrase
    /// says `3 snoozed` in its place, and a number would read as though the row were one
    /// pull request with a count beside it. The age is the newest of the members', because
    /// the row stands for all of them — paired with the unread dot, which is lit by any of
    /// them, it is how a change to a layer that has no row of its own still shows.
    ///
    /// No reviewers and no release track: a snoozed row already greys both out, and
    /// three pull requests' worth of either would be noise on the row meant to remove it.
    public static func collapsed(_ rows: [PanelRow], showsRepoName: Bool, now: Date) -> RowPresentation {
        precondition(!rows.isEmpty, "A collapsed row needs at least one member")
        let top = rows[0]
        let bottom = rows[rows.count - 1]
        let pullRequest = bottom.pullRequest
        let newest = rows.map(\.pullRequest.updatedAt).max() ?? pullRequest.updatedAt

        var meta: [MetaToken] = []
        if showsRepoName {
            meta.append(.repository(pullRequest.repo))
        }
        meta.append(.phrase("\(rows.count) snoozed", tone: .neutral))
        if let snooze = bottom.snooze {
            meta.append(.snooze(snoozeDetail(snooze, now: now)))
        }
        meta.append(.age(RelativeTime.short(since: newest, now: now)))
        meta.append(contentsOf: issueTokens(for: bottom))

        return RowPresentation(
            id: bottom.id,
            title: pullRequest.title,
            emphasis: .dim,
            url: pullRequest.url,
            isUnread: rows.contains(where: \.isUnread),
            isTinted: false,
            chipTone: .neutral,
            chipGlyph: .bar,
            // The sleeve enters where the top-most member's did and leaves where the
            // bottom-most's did. A segment that is the whole run draws none.
            spine: SpineDraw(
                drawsUp: SpineDraw(top.spine).drawsUp,
                drawsDown: SpineDraw(bottom.spine).drawsDown
            ),
            meta: meta,
            reviewers: [],
            overflowReviewers: 0,
            segments: [],
            isDismissible: false,
            isSnoozed: true,
            issueURL: bottom.primaryIssue?.url,
            issues: orderedIssues(of: pullRequest),
            collapsedMembers: rows.map { row in
                CollapsedMember(
                    id: row.id,
                    title: row.pullRequest.title,
                    url: row.pullRequest.url,
                    isUnread: row.isUnread
                )
            }
        )
    }

    // MARK: Meta line

    private static func metaTokens(
        row: PanelRow,
        tone: StatusTone,
        showsRepoName: Bool,
        now: Date
    ) -> [MetaToken] {
        var tokens: [MetaToken] = []

        // The number leads: it is what the row is called, it is on every row, and it is
        // the one token whose position never depends on what else the row happens to have.
        tokens.append(.number(row.pullRequest.number))
        if showsRepoName {
            tokens.append(.repository(row.pullRequest.repo))
        }
        tokens.append(.phrase(phrase(for: row), tone: tone))
        // Right behind the phrase it explains, rather than after the age: `snoozed · until
        // #4127 is merged` is one thought, and the age between them would split it.
        if let snooze = row.snooze {
            tokens.append(.snooze(snoozeDetail(snooze, now: now)))
        }
        tokens.append(.age(age(for: row, now: now)))
        tokens.append(contentsOf: issueTokens(for: row))
        return tokens
    }

    /// The ticket trails the line, after the age. No placeholder when there is none:
    /// design 2a's Other-section row reads `#4051 · merge conflict · 2d`, and the section
    /// heading already says `Other` (IMPLEMENTATION_PLAN §5).
    private static func issueTokens(for row: PanelRow) -> [MetaToken] {
        guard let issue = row.primaryIssue else { return [] }
        var tokens: [MetaToken] = [.issue(identifier: issue.identifier, url: issue.url)]
        if row.additionalIssueCount > 0 {
            tokens.append(.additionalIssues(count: row.additionalIssueCount))
        }
        return tokens
    }

    /// Exactly one phrase per row, from the row's one status.
    ///
    /// Design 2a shows `3 new comments` on one row, which this does not reproduce:
    /// comment activity is not a ``RowStatus`` and a second phrase would break the
    /// single-status rule (§2). The gutter dot already says something changed, and the
    /// pull request page says what.
    static func phrase(for row: PanelRow) -> String {
        // Snoozed is the status the row shows while it sleeps. A conflict or a red check
        // under it is not news the user asked to hear, and the phrase is the one place on
        // the line that would say it.
        if row.snooze != nil { return "snoozed" }
        switch row.status {
        case .closed:
            // A pull request merged into one that was then closed unmerged is closed too —
            // its change never reached trunk — but it was not the thing that got closed,
            // and "closed without merging" would read as though it were.
            if case .mergedIntoAbandonedPullRequest(let parent) = row.releaseStage {
                return "merged into #\(parent.number), closed"
            }
            return "closed without merging"
        case .shipped(let tag):
            // Not the design's "live in production". Tags-only tracking (§3) knows that a
            // release tag contains the merge commit and nothing about whether it was
            // deployed, so naming the tag is the whole of what was verified.
            return "released in \(tag)"
        case .mergedUntracked:
            // Names the branch rather than claiming a release. Nothing has been shown to
            // contain this merge; what is known is where it went. A merge in a repository
            // with no releases has nowhere further to go, so it reads as plain `merged`.
            guard case .mergedIntoBranch(let branch) = row.releaseStage else { return "merged" }
            return "merged into \(branch)"
        case .merged:
            // A nested merge is waiting on the pull request it went into, not on a release
            // of its own, and saying so is the difference between a row that looks stuck
            // and a row that explains itself.
            if case .mergedIntoPullRequest(let parent) = row.releaseStage {
                return "merged into #\(parent.number)"
            }
            return "awaiting release"
        case .draft:
            return "draft"
        case .conflicted:
            return "merge conflict"
        case .changesRequested:
            return "changes requested"
        case .checksFailing:
            let failing = row.pullRequest.checks.failingCount
            // A rollup can report failing without a usable count — the `"checks":
            // "failing"` short form in a fixture, or a rollup GitHub summarised without
            // per-context detail. `0 checks failed` would be a contradiction.
            guard failing > 0 else { return "checks failed" }
            return failing == 1 ? "1 check failed" : "\(failing) checks failed"
        case .blocked(let parent):
            return "waiting on #\(parent.number)"
        case .readyToMerge:
            return "ready to merge"
        case .approved:
            return "approved"
        case .inReview:
            return "in review"
        }
    }

    /// What a snooze is waiting for, in the fewest words that still name it.
    static func snoozeDetail(_ snooze: Snooze, now: Date) -> String {
        switch snooze {
        case .until(let deadline):
            return "wakes in " + RelativeTime.remaining(until: deadline, now: now)
        case .anyChange:
            return "until any change"
        case .merged(let target):
            return "until #\(target.number) is merged"
        case .released(let target):
            return "until #\(target.number) is released"
        case .nextRelease:
            return "until the next release"
        }
    }

    /// Open rows date from their last update; Done rows date from the merge or close, in
    /// the past form, because "2d" on a finished pull request reads as a duration rather
    /// than a moment.
    private static func age(for row: PanelRow, now: Date) -> String {
        guard row.status.belongsInDone else {
            return RelativeTime.short(since: row.pullRequest.updatedAt, now: now)
        }
        let reference = row.pullRequest.mergedAt ?? row.pullRequest.updatedAt
        return RelativeTime.past(since: reference, now: now)
    }

    // MARK: Release track

    /// Segment 1 is CI, segment 2 fills on merge to trunk, segment 3 when a matching tag
    /// contains the merge commit. No pulse — there is no fourth thing to be in flight
    /// between (§3).
    ///
    /// A snoozed row's failing checks read as an empty segment rather than a red one: the
    /// track is the last place on the row a failure could still be shouted from.
    private static func segments(for row: PanelRow, isSnoozed: Bool) -> [SegmentState] {
        let checks: SegmentState
        switch row.pullRequest.checks.state {
        case .noChecks: checks = .empty
        case .running: checks = .running
        case .passing: checks = .passing
        case .failing: checks = isSnoozed ? .empty : .failing
        }

        let merged: SegmentState
        let released: SegmentState
        switch row.releaseStage {
        case .unmerged:
            merged = .empty
            released = .empty
        case .mergedAwaitingTag, .deploying, .mergedIntoPullRequest:
            merged = .passing
            released = .empty
        // The change merged, and then stopped. Nothing shipped and nothing failed a
        // deploy, so the third segment stays empty rather than turning red — PRD §10 is
        // explicit that an untagged merge is quiet by design, not an error.
        case .mergedIntoAbandonedPullRequest, .mergedIntoBranch, .mergedWithoutReleases:
            merged = .passing
            released = .empty
        case .released:
            merged = .passing
            released = .passing
        case .deployFailed:
            merged = .passing
            released = .failing
        }

        return [checks, merged, released]
    }

    // MARK: Reviewers

    /// One badge per reviewer, first appearance wins.
    ///
    /// GitHub reports a review per submission, so a reviewer who commented and then
    /// approved appears twice. Source order is the mapper's order, which is GitHub's
    /// newest-state-per-reviewer ordering — taking the first occurrence keeps the current
    /// state and drops the history.
    ///
    /// On a snoozed row a changes-requested ring goes grey with everything else red on it.
    private static func badges(for reviews: [ReviewerState], isSnoozed: Bool) -> [ReviewerBadge] {
        var seen: Set<String> = []
        var badges: [ReviewerBadge] = []
        for review in reviews {
            guard seen.insert(review.login).inserted else { continue }
            badges.append(
                ReviewerBadge(
                    login: review.login,
                    initials: ReviewerBadge.initials(for: review.login),
                    avatarURL: review.avatarURL,
                    tone: isSnoozed && review.state == .changesRequested ? .neutral : StatusTone(review.state),
                    state: review.state
                )
            )
        }
        return badges
    }

    /// Takes the pinned logins out of `badges` and returns them first, in pinned order.
    ///
    /// Matched without regard to case: the user types logins by hand and GitHub does not
    /// care how they are capitalised. A pinned reviewer the pull request has never heard of
    /// gets a neutral badge under the spelling the user typed — present, asked nothing, no
    /// verdict — which is the whole point of pinning: the row says they have not looked.
    static func split(
        _ badges: [ReviewerBadge],
        pinning logins: [String]
    ) -> (pinned: [ReviewerBadge], rest: [ReviewerBadge]) {
        guard !logins.isEmpty else { return ([], badges) }
        let pinnedKeys = Set(logins.map { $0.lowercased() })
        var byLogin: [String: ReviewerBadge] = [:]
        for badge in badges where byLogin[badge.login.lowercased()] == nil {
            byLogin[badge.login.lowercased()] = badge
        }
        let pinned = logins.map { login in
            byLogin[login.lowercased()] ?? ReviewerBadge(
                login: login,
                initials: ReviewerBadge.initials(for: login),
                avatarURL: ReviewerBadge.profilePictureURL(for: login),
                tone: .neutral,
                isOnPullRequest: false
            )
        }
        let rest = badges.filter { !pinnedKeys.contains($0.login.lowercased()) }
        return (pinned, rest)
    }

    // MARK: Emphasis

    private static func emphasis(for row: PanelRow) -> TitleEmphasis {
        if row.isAttention { return .strong }
        // A snoozed row stops asking, so it dims with the rest of the "nothing for you
        // here" cases rather than staying at full weight.
        if row.isSuppressed || row.status.belongsInDone { return .dim }
        switch row.status {
        // A draft dims with the rest of the "present but not asking" cases. It is the
        // user's own unfinished work sitting alongside pull requests that are waiting on
        // someone, and full weight would put it ahead of them.
        case .merged, .mergedUntracked, .blocked, .draft: return .dim
        default: return .normal
        }
    }

    /// Primary first, then the rest in the pull request's own order. This is the order
    /// `+N` lists and repeated `L` presses cycle through (``IssueCycle``).
    private static func orderedIssues(of pullRequest: PullRequest) -> [IssueRef] {
        guard let primary = pullRequest.primaryIssue else { return [] }
        var rest = pullRequest.linearIssues
        // Remove the primary's own entry, not every entry equal to it — otherwise a pull
        // request that lists the same ticket twice would show `+1` and then offer one
        // issue in the menu the affix promises two of.
        guard let index = rest.firstIndex(of: primary) else { return [primary] }
        rest.remove(at: index)
        return [primary] + rest
    }
}

// MARK: - Tone mapping

extension StatusTone {
    public init(_ status: RowStatus) {
        switch status {
        case .conflicted, .changesRequested, .checksFailing:
            self = .danger
        case .approved, .readyToMerge, .shipped:
            self = .success
        // Purple, like any other merge. It did merge — the colour says that much, and the
        // phrase says the release could not be followed.
        case .merged, .mergedUntracked:
            self = .merged
        case .closed, .blocked, .inReview, .draft:
            self = .neutral
        }
    }

    public init(_ state: ReviewState) {
        switch state {
        case .approved: self = .success
        case .changesRequested: self = .danger
        // A comment is not a verdict, a dismissed review has been withdrawn, and a
        // requested reviewer has not answered yet. None is a state to colour: only the
        // two that gate the merge get one.
        case .commented, .pending, .dismissed, .requested: self = .neutral
        }
    }
}

extension ChipGlyph {
    public init(_ status: RowStatus) {
        switch status {
        case .conflicted:
            self = .slash
        case .blocked, .closed, .draft:
            // The bar is "nothing is happening here", which is exactly a draft: it is not
            // waiting on a reviewer, it is waiting on its author.
            self = .bar
        default:
            self = .dot
        }
    }
}
