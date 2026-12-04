import Foundation
import XCTest
@testable import PRStackCore

/// Folding headings by hand: what a folded heading says, and when the fold is forgotten.
final class HeadingCollapseTests: XCTestCase {
    private let billing = HeadingID(rawValue: "project:proj-billing")
    private let payments = HeadingID(rawValue: "project:proj-payments")
    private let search = HeadingID(rawValue: "project:proj-search")
    private let searchV2 = HeadingID(rawValue: "project:proj-search/milestone:ms-search-v2")
    private let searchNone = HeadingID(rawValue: "project:proj-search/no-milestone")

    private func present(_ name: String, collapsed: Set<HeadingID>) throws -> [SectionPresentation] {
        let fixture = try Fixtures.load(name)
        let panel = PanelPresentation.make(
            model: fixture.derive(),
            status: .fixture(now: fixture.now),
            now: fixture.now,
            collapsed: collapsed
        )
        guard case .sections(let sections) = panel.body else {
            XCTFail("\(name) presents no sections")
            return []
        }
        return sections
    }

    func testEveryHeadingIsNamedByWhatItGroups() throws {
        let model = try Fixtures.derive("milestone-headings")
        XCTAssertEqual(model.headingIDs, [billing, payments, search, searchV2, searchNone])
    }

    func testNothingIsFoldedUnlessAsked() throws {
        for section in try present("milestone-headings", collapsed: []) {
            XCTAssertFalse(section.isCollapsed, section.heading)
            XCTAssertEqual(section.visibleRows, section.rows, section.heading)
            XCTAssertTrue(section.subsections.allSatisfy { !$0.isCollapsed }, section.heading)
        }
    }

    func testAFoldedSectionKeepsItsRowsButShowsNone() throws {
        let sections = try present("milestone-headings", collapsed: [billing])
        let folded = try XCTUnwrap(sections.first { $0.id == billing })
        XCTAssertTrue(folded.isCollapsed)
        XCTAssertEqual(folded.rows.count, 2, "lookups by id still find a folded section's rows")
        XCTAssertTrue(folded.visibleRows.isEmpty)
        XCTAssertEqual(folded.overview.entries, [.init(tone: .neutral, count: 2)])
        XCTAssertEqual(folded.overview.label, "2 waiting")
        XCTAssertTrue(sections.filter { $0.id != billing }.allSatisfy { !$0.isCollapsed })
    }

    func testAFoldedMilestoneHidesOnlyItsOwnRows() throws {
        let sections = try present("milestone-headings", collapsed: [searchV2])
        let section = try XCTUnwrap(sections.first { $0.id == search })
        XCTAssertFalse(section.isCollapsed)
        XCTAssertEqual(section.subsections.map(\.isCollapsed), [true, false])
        XCTAssertEqual(section.visibleRows.map(\.id), section.subsections[1].rows.map(\.id))
    }

    func testTheOverviewCountsByChipColourInAFixedOrder() throws {
        // panel-2a's Billing: one waiting, two failing, one ready, one awaiting release.
        let fixture = try Fixtures.load("panel-2a")
        let model = fixture.derive()
        let section = try XCTUnwrap(model.sections.first { $0.rows.count == 5 })
        let overview = HeadingOverview.make(section.rows, isDone: false)
        XCTAssertEqual(overview.entries.map(\.tone), [.neutral, .danger, .success, .merged])
        XCTAssertEqual(overview.entries.map(\.count), [1, 2, 1, 1])
        XCTAssertEqual(overview.label, "1 waiting · 2 need attention · 1 ready · 1 awaiting release")
    }

    func testDoneSaysShippedAndClosed() throws {
        let sections = try present("panel-2a", collapsed: [HeadingID(rawValue: "done")])
        let done = try XCTUnwrap(sections.first { $0.kind == .done })
        XCTAssertTrue(done.isCollapsed)
        XCTAssertEqual(done.overview.label, "1 closed · 1 shipped")
    }

    func testToggleFoldsAndUnfolds() {
        var state = LocalState()
        state.toggleCollapsed(billing)
        XCTAssertEqual(state.collapsedHeadings, [billing])
        state.toggleCollapsed(billing)
        XCTAssertTrue(state.collapsedHeadings.isEmpty)
    }

    func testAFoldIsForgottenOnceItsHeadingIsGone() throws {
        let model = try Fixtures.derive("milestone-headings")
        let gone = HeadingID(rawValue: "project:proj-finished")
        let goneMilestone = HeadingID(rawValue: "project:proj-search/milestone:ms-shipped")
        var state = LocalState(collapsedHeadings: [billing, searchNone, gone, goneMilestone])

        XCTAssertTrue(state.forgetCollapsedHeadings(absentFrom: model))
        XCTAssertEqual(state.collapsedHeadings, [billing, searchNone])
        XCTAssertFalse(state.forgetCollapsedHeadings(absentFrom: model), "nothing left to forget")
    }

    func testFoldedHeadingsAreReportedAndUnfoldedOnesAreNot() throws {
        let fixture = try Fixtures.load("milestone-headings")
        let panel = PanelPresentation.make(
            model: fixture.derive(),
            status: .fixture(now: fixture.now),
            now: fixture.now,
            collapsed: [billing, searchNone]
        )
        let report = PanelPresentationReport.render(panel)
        XCTAssertTrue(report.contains(#"section heading="Billing" count=2 muted=false clearAll=- collapsed=[neutral=2] label="2 waiting""#), report)
        XCTAssertTrue(report.contains(#"subsection heading="No milestone" count=1 collapsed=[neutral=1] label="1 waiting""#), report)
        XCTAssertTrue(report.contains(#"subsection heading="Search v2" count=1"# + "\n"), report)
    }
}
