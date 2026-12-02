import Foundation
import XCTest
@testable import PRStackCore

/// Merge-commit capture: what the panel remembers about a merged pull request while it
/// waits for a release tag, and what that remembering costs if it is wrong.
final class UnboundMergeTests: XCTestCase {
    private let mergedAt = Date(timeIntervalSince1970: 1_767_900_000)

    private func merged(
        _ number: Int,
        repo: String = "acme/billing",
        commit: String? = "9f1c2ab",
        mergedAt: Date? = nil
    ) -> PullRequest {
        PullRequest(
            repo: repo,
            number: number,
            title: "Merged \(number)",
            headRef: "avery/branch-\(number)",
            baseRef: "main",
            state: .merged,
            mergeCommit: commit,
            updatedAt: mergedAt ?? self.mergedAt,
            mergedAt: mergedAt ?? self.mergedAt
        )
    }

    func testOnlyMergedPullRequestsWithACommitAreRecorded() {
        var state = LocalState.empty
        let open = PullRequest(
            repo: "acme/billing",
            number: 1,
            title: "Open",
            headRef: "avery/open",
            baseRef: "main",
            updatedAt: mergedAt
        )
        state.recordMerges(from: [open, merged(2), merged(3, commit: nil)])

        XCTAssertEqual(Set(state.unboundMerges.keys), [PRID(repo: "acme/billing", number: 2)])
    }

    /// A merge with no commit to compare against would be a permanent no-op entry — and a
    /// live one, because it would drag the closed search's lower bound backwards forever.
    func testAMergeWithNoCommitDoesNotMoveTheQueryBound() {
        var state = LocalState.empty
        state.recordMerges(from: [merged(3, commit: nil, mergedAt: Date(timeIntervalSince1970: 1))])
        XCTAssertNil(state.oldestUnboundMergeAt)
    }

    func testAlreadyBoundAndDismissedPullRequestsAreSkipped() {
        let bound = PRID(repo: "acme/billing", number: 2)
        let gone = PRID(repo: "acme/billing", number: 3)
        var state = LocalState(dismissed: [gone], releaseBindings: [bound: "v1.4.0"])

        state.recordMerges(from: [merged(2), merged(3), merged(4)])

        XCTAssertEqual(Set(state.unboundMerges.keys), [PRID(repo: "acme/billing", number: 4)])
    }

    /// Polling is continuous, so this runs over the same pull request dozens of times an
    /// hour. Re-recording it must not throw away the tags already tested against it —
    /// that set is the only thing keeping the comparison count near zero in steady state.
    func testRecordingAgainKeepsTheComparedTags() {
        let id = PRID(repo: "acme/billing", number: 2)
        var state = LocalState.empty
        state.recordMerges(from: [merged(2)])
        state.recordComparison(id, against: "v1.4.0")

        state.recordMerges(from: [merged(2)])

        XCTAssertEqual(state.unboundMerges[id]?.comparedTags, ["v1.4.0"])
    }

    /// If the merge commit changes, those negatives were about a commit that is no longer
    /// this pull request's, and keeping them would suppress the comparison that binds it.
    func testANewMergeCommitDropsTheOldNegatives() {
        let id = PRID(repo: "acme/billing", number: 2)
        var state = LocalState.empty
        state.recordMerges(from: [merged(2)])
        state.recordComparison(id, against: "v1.4.0")

        state.recordMerges(from: [merged(2, commit: "deadbee")])

        XCTAssertEqual(state.unboundMerges[id]?.mergeCommit, "deadbee")
        XCTAssertEqual(state.unboundMerges[id]?.comparedTags, [])
    }

    func testBindingRetiresTheUnboundRecord() {
        let id = PRID(repo: "acme/billing", number: 2)
        var state = LocalState.empty
        state.recordMerges(from: [merged(2)])

        state.bind(id, toRelease: "v1.4.0")

        XCTAssertEqual(state.releaseBindings[id], "v1.4.0")
        XCTAssertNil(state.unboundMerges[id])
        // And a late negative for a bound pull request lands nowhere.
        state.recordComparison(id, against: "v1.5.0")
        XCTAssertNil(state.unboundMerges[id])
    }

    /// Dismissal has to take the unbound record with it. A dismissed row never renders
    /// again, so a record left behind would go on dragging the closed search's lower bound
    /// backwards and spending comparisons on a row nobody will see — and `recordMerges`
    /// would not put it back, because it skips dismissed pull requests.
    func testDismissalRetiresTheUnboundRecordAndTheQueryBound() {
        let id = PRID(repo: "acme/billing", number: 2)
        var state = LocalState.empty
        state.recordMerges(from: [merged(2)])
        XCTAssertEqual(state.oldestUnboundMergeAt, mergedAt)

        state.dismiss(id)

        XCTAssertTrue(state.dismissed.contains(id))
        XCTAssertNil(state.unboundMerges[id])
        XCTAssertNil(state.oldestUnboundMergeAt)

        // And it stays gone across polls.
        state.recordMerges(from: [merged(2)])
        XCTAssertNil(state.unboundMerges[id])
    }

    /// `Clear all` dismisses a whole section at once, and has to do the same cleanup.
    func testDismissingASequenceRetiresEveryRecord() {
        var state = LocalState.empty
        state.recordMerges(from: [merged(2), merged(3)])

        state.dismiss([PRID(repo: "acme/billing", number: 2), PRID(repo: "acme/billing", number: 3)])

        XCTAssertTrue(state.unboundMerges.isEmpty)
        XCTAssertEqual(state.dismissed.count, 2)
    }

    /// The lower bound of the closed search. It is the *oldest* waiting merge, because that
    /// is the one that would otherwise age out of the query and strand.
    func testTheOldestWaitingMergeIsTheQueryBound() {
        var state = LocalState.empty
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        state.recordMerges(from: [merged(2), merged(3, mergedAt: old), merged(4)])
        XCTAssertEqual(state.oldestUnboundMergeAt, old)
    }

    // MARK: - Repositories without releases

    /// A merge in a repository that cuts no releases has no tag to wait for. Recording one
    /// would hold the closed search's window open at its merge date for as long as the row
    /// is in it — which is how a repository with no tags kept four months of closed pull
    /// requests in every sweep.
    func testAMergeInARepositoryWithoutReleasesIsNotRecorded() {
        var state = LocalState(repositoriesWithoutReleases: ["acme/tools"])

        state.recordMerges(from: [merged(2), merged(3, repo: "acme/tools")])

        XCTAssertEqual(Set(state.unboundMerges.keys), [PRID(repo: "acme/billing", number: 2)])
    }

    /// Learning that a repository cuts no releases retires the merges already waiting in it,
    /// and with them the lower bound they were holding back.
    func testARepositoryWithoutReleasesRetiresItsWaitingMerges() {
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        var state = LocalState.empty
        state.recordMerges(from: [merged(2), merged(3, repo: "acme/tools", mergedAt: old)])
        XCTAssertEqual(state.oldestUnboundMergeAt, old)

        state.noteReleaseHistory(withoutReleases: ["acme/tools"], withReleases: ["acme/billing"])

        XCTAssertEqual(state.repositoriesWithoutReleases, ["acme/tools"])
        XCTAssertEqual(Set(state.unboundMerges.keys), [PRID(repo: "acme/billing", number: 2)])
        XCTAssertEqual(state.oldestUnboundMergeAt, mergedAt)
        XCTAssertFalse(state.cutsReleases("acme/tools"))
        XCTAssertTrue(state.cutsReleases("acme/billing"))
    }

    /// A first release — or a pattern fixed in Settings — puts the repository back, and its
    /// merges are recorded again from then on.
    func testAFirstReleaseTracksTheRepositoryAgain() {
        var state = LocalState(repositoriesWithoutReleases: ["acme/tools"])

        state.noteReleaseHistory(withoutReleases: [], withReleases: ["acme/tools"])
        state.recordMerges(from: [merged(3, repo: "acme/tools")])

        XCTAssertTrue(state.repositoriesWithoutReleases.isEmpty)
        XCTAssertEqual(Set(state.unboundMerges.keys), [PRID(repo: "acme/tools", number: 3)])
    }

    /// Named both ways, the release wins: recording a merge that did not need it costs a
    /// little, missing a release costs the row its binding.
    func testAReleaseOutranksNoReleasesForTheSameRepository() {
        var state = LocalState.empty
        state.recordMerges(from: [merged(3, repo: "acme/tools")])

        state.noteReleaseHistory(withoutReleases: ["acme/tools"], withReleases: ["acme/tools"])

        XCTAssertTrue(state.repositoriesWithoutReleases.isEmpty)
        XCTAssertEqual(state.unboundMerges.count, 1)
    }

    /// Persisted, so a relaunch does not re-record every merge in the window and send the
    /// search back to the oldest one before the tracker has looked again.
    func testRepositoriesWithoutReleasesSurviveARoundTrip() throws {
        let state = LocalState(repositoriesWithoutReleases: ["acme/web", "acme/tools"])
        let data = try JSONEncoder().encode(state)

        XCTAssertEqual(try JSONDecoder().decode(LocalState.self, from: data), state)
        // Sorted on disk, so the file does not churn between writes.
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["repositoriesWithoutReleases"] as? [String], ["acme/tools", "acme/web"])
    }

    /// A file from before this existed decodes with every repository assumed to cut
    /// releases — the behaviour it was written under.
    func testAFileWithoutTheKeyAssumesReleases() throws {
        let state = try JSONDecoder().decode(LocalState.self, from: Data("{}".utf8))
        XCTAssertTrue(state.repositoriesWithoutReleases.isEmpty)
    }

    /// The row itself: merged, finished, and in Done rather than `awaiting release`.
    func testAMergeInARepositoryWithoutReleasesIsDone() {
        let local = LocalState(repositoriesWithoutReleases: ["acme/tools"])
        let pullRequest = merged(3, repo: "acme/tools")

        let stage = Derivation.releaseStage(for: pullRequest, in: [:], local: local)
        let status = RowStatusResolver.resolve(pullRequest: pullRequest, releaseStage: stage, parent: nil)

        XCTAssertEqual(stage, .mergedWithoutReleases)
        XCTAssertTrue(status.belongsInDone)
        XCTAssertEqual(
            Derivation.releaseStage(for: merged(2), in: [:], local: local),
            .mergedAwaitingTag,
            "a repository that cuts releases still waits for one"
        )
    }

    /// A merge into an integration branch whose record was retired for want of releases is
    /// not one that spent its comparison allowance. When the repository cuts a release, the
    /// anchor that would read it as finished is forgotten, and the merge is tracked again.
    func testARegainedRepositoryTracksItsIntegrationBranchMergesAgain() {
        let id = PRID(repo: "acme/tools", number: 3)
        let anchor = MergeAnchor(outcome: .untracked(branch: "develop"), checkedAt: mergedAt)
        // Still comparing: an integration-branch merge under its allowance keeps its record.
        var state = LocalState(
            unboundMerges: [id: UnboundMerge(mergeCommit: "9f1c2ab", mergedAt: mergedAt)],
            mergeAnchors: [id: anchor]
        )

        state.noteReleaseHistory(withoutReleases: ["acme/tools"], withReleases: [])
        XCTAssertNil(state.unboundMerges[id])
        XCTAssertEqual(state.mergeAnchors[id], anchor, "nothing is forgotten while it has no releases")

        state.noteReleaseHistory(withoutReleases: [], withReleases: ["acme/tools"])
        state.recordMerges(from: [merged(3, repo: "acme/tools")])

        XCTAssertNil(state.mergeAnchors[id])
        XCTAssertNotNil(state.unboundMerges[id])
    }

    /// Forgetting is only for a repository coming back. One that has always cut releases
    /// keeps an anchor that really did spend its allowance.
    func testAnAlwaysReleasingRepositoryKeepsItsSpentAnchors() {
        let id = PRID(repo: "acme/billing", number: 3)
        let anchor = MergeAnchor(outcome: .untracked(branch: "develop"), checkedAt: mergedAt)
        var state = LocalState(mergeAnchors: [id: anchor])

        state.noteReleaseHistory(withoutReleases: [], withReleases: ["acme/billing"])

        XCTAssertEqual(state.mergeAnchors[id], anchor)
    }
}
