import Foundation
import Testing
@testable import Gtree

struct RepositoryTabCloseTests {
    private let tabs = ["first", "middle", "last"].map {
        RepositoryTab(path: URL(fileURLWithPath: "/tmp/gtree-tab-test/\($0)"), name: $0)
    }

    @Test func targetsTheClickedTabInTabOrder() {
        let clicked = tabs[1]
        #expect(RepositoryTabCloseAction.close.targets(in: tabs, clicked: clicked) == [tabs[1]])
        #expect(RepositoryTabCloseAction.right.targets(in: tabs, clicked: clicked) == [tabs[2]])
        #expect(RepositoryTabCloseAction.others.targets(in: tabs, clicked: clicked) == [tabs[0], tabs[2]])
    }

    @Test func emptyActionsHaveNoTargets() {
        let last = tabs[2]
        #expect(RepositoryTabCloseAction.right.targets(in: tabs, clicked: last).isEmpty)
        #expect(RepositoryTabCloseAction.others.targets(in: [last], clicked: last).isEmpty)
        #expect(RepositoryTabCloseAction.close.targets(in: [last], clicked: last) == [last])
        for action in RepositoryTabCloseAction.allCases {
            #expect(action.targets(in: [last], clicked: tabs[0]).isEmpty)
        }
    }
}
