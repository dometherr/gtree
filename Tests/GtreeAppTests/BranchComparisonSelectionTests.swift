import Foundation
import Testing
@testable import Gtree
@testable import GtreeCore

@MainActor
struct BranchComparisonSelectionTests {
    private let main = Self.branch("main")
    private let feature = Self.branch("feature")
    private let other = Self.branch("other")
    private let topic = Self.branch("topic")

    @Test func defaultsMainToTargetAndDoesNotGuessAnAmbiguousSource() {
        let refs = [feature, main, topic]
        let defaults = BranchComparisonSelection()
        #expect(defaults.resolved(in: refs, checkedOutBranch: "main")
                == BranchComparisonSelection(targetID: main.id))
        #expect(defaults.resolved(in: refs, checkedOutBranch: "feature")
                == BranchComparisonSelection(sourceID: feature.id, targetID: main.id))
        #expect(defaults.resolved(in: [main], checkedOutBranch: "main")
                == BranchComparisonSelection(targetID: main.id))
        #expect(defaults.resolved(in: [], checkedOutBranch: "") == defaults)
        #expect(defaults.resolved(in: [feature, topic], checkedOutBranch: "feature")
                == BranchComparisonSelection(sourceID: feature.id, targetID: topic.id))
    }

    @Test func keepsManualPicksAndSwapAcrossViewsAndWorktrees() {
        let model = WorkspaceModel()
        let primary = repository(at: "/tmp/compare-main", branch: "main")
        let linked = repository(at: "/tmp/compare-linked", branch: "feature")
        model.repo = primary
        model.updateComparisonSelection(in: primary.path) { $0.selectSource(feature.id) }
        model.updateComparisonSelection(in: primary.path) { $0.selectTarget(other.id) }

        model.navigate(.compare)
        model.navigate(.files)
        model.navigate(.compare)
        #expect(model.comparisonSelection(for: primary, branches: primary.refs)
                == BranchComparisonSelection(sourceID: feature.id, targetID: other.id))

        model.compareBranch(topic)
        #expect(model.comparisonSelection(for: primary, branches: primary.refs)
                == BranchComparisonSelection(sourceID: topic.id, targetID: other.id))
        model.updateComparisonSelection(in: primary.path) {
            $0 = BranchComparisonSelection(sourceID: main.id, targetID: topic.id)
        }
        model.navigate(.files)
        model.navigate(.compare)
        #expect(model.comparisonSelection(for: primary, branches: primary.refs)
                == BranchComparisonSelection(sourceID: main.id, targetID: topic.id))
        #expect(model.comparisonSelection(for: linked, branches: linked.refs)
                == BranchComparisonSelection(sourceID: feature.id, targetID: main.id))

        let remaining = [feature, main, other]
        let result = model.comparisonSelection(for: primary, branches: remaining)
        #expect(result.sourceID == main.id && result.targetID == feature.id)
    }

    private static func branch(_ name: String) -> Ref {
        Ref(id: "refs/heads/\(name)", commit: name, name: name, kind: "local", upstream: "", tracking: "")
    }

    private func repository(at path: String, branch: String) -> Repository {
        Repository(path: URL(fileURLWithPath: path), name: "Fixture", branch: branch, headCommit: nil,
                   changes: [], commits: [], hasMoreCommits: false, refs: [feature, main, other, topic],
                   stashes: [], remotes: [], worktrees: [], ahead: 0, behind: 0, version: "")
    }
}
