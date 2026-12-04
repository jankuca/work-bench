import Foundation

// Folding a heading by hand: which headings exist, which ones the user folded, and when a
// fold is forgotten.

/// A section or milestone heading, named by what it groups rather than by where it sits.
///
/// Projects and milestones go by their Linear ids, so renaming one in Linear keeps the
/// fold, and two projects that happen to share a name never share one. A milestone is
/// qualified by its project: the id would be unique on its own, but `No milestone` has no
/// id and exists once per split project.
public struct HeadingID: RawRepresentable, Hashable, Comparable, Sendable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static func section(_ kind: PanelSection.Kind) -> HeadingID {
        switch kind {
        case .project(let id, _): return HeadingID(rawValue: "project:\(id)")
        case .other: return HeadingID(rawValue: "other")
        case .done: return HeadingID(rawValue: "done")
        }
    }

    public static func subsection(_ kind: PanelSubsection.Kind, in section: PanelSection.Kind) -> HeadingID {
        let parent = HeadingID.section(section).rawValue
        switch kind {
        case .milestone(let milestone): return HeadingID(rawValue: "\(parent)/milestone:\(milestone.id)")
        case .noMilestone: return HeadingID(rawValue: "\(parent)/no-milestone")
        }
    }

    public static func < (left: HeadingID, right: HeadingID) -> Bool {
        left.rawValue < right.rawValue
    }
}

extension PanelModel {
    /// Every heading the panel draws: each section's, and each milestone's in a split one.
    public var headingIDs: Set<HeadingID> {
        var ids: Set<HeadingID> = []
        for section in sections {
            ids.insert(.section(section.kind))
            for subsection in section.subsections {
                ids.insert(.subsection(subsection.kind, in: section.kind))
            }
        }
        return ids
    }
}

extension LocalState {
    /// Folds a heading, or unfolds it if it is folded.
    public mutating func toggleCollapsed(_ id: HeadingID) {
        if collapsedHeadings.contains(id) {
            collapsedHeadings.remove(id)
        } else {
            collapsedHeadings.insert(id)
        }
    }

    /// Forgets the fold on every heading `model` no longer draws, and says whether it forgot
    /// any.
    ///
    /// A fold is about a heading the user can see. Once its last pull request is done the
    /// heading is gone, and when work in that project starts again it is new work — it comes
    /// back unfolded rather than hiding behind a choice made about the old rows. The same
    /// goes for a milestone heading that disappears because its project stopped being split.
    ///
    /// Only call this with a model derived from a snapshot a full poll produced. Before the
    /// first one lands the model is empty, and a model with headings missing for any reason
    /// other than the work being finished would forget folds the user still wants.
    @discardableResult
    public mutating func forgetCollapsedHeadings(absentFrom model: PanelModel) -> Bool {
        guard !collapsedHeadings.isEmpty else { return false }
        let kept = collapsedHeadings.intersection(model.headingIDs)
        guard kept.count != collapsedHeadings.count else { return false }
        collapsedHeadings = kept
        return true
    }
}
