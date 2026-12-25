import Testing
@testable import Gtree

@MainActor
struct ConflictResolverSessionTests {
    private let current = "Sources/Alpha.swift"
    private let next = "Sources/Beta.swift"

    @Test func reselectingAnUnresolvedPathMovesAnUneditedSession() {
        let session = ConflictResolverSession(path: current, window: nil, workspace: nil) {}
        session.requestFile("Sources/Missing.swift", remaining: [current, next])
        #expect(session.path == current)
        session.busy = true
        session.requestFile(next, remaining: [current, next])
        #expect(session.path == current)
        session.busy = false
        session.requestFile(next, remaining: [current, next])
        #expect(session.path == next)
        #expect(session.fileSwitch == nil)
    }

    @Test func reselectingAFileRequiresDiscardAndRechecksTheUnresolvedList() throws {
        let session = ConflictResolverSession(path: current, window: nil, workspace: nil) {}
        session.hasDraft = true
        session.requestFile(current, remaining: [current, next])
        #expect(session.fileSwitch == nil)

        session.requestFile(next, remaining: [current, next])
        #expect(session.path == current)
        #expect(session.fileSwitch?.target == next)
        session.cancelFileSwitch()
        #expect(session.path == current && session.hasDraft)

        session.requestFile(next, remaining: [current, next])
        let stale = try #require(session.fileSwitch)
        session.cancelFileSwitch()
        session.confirmFileSwitch(stale, remaining: [current])
        #expect(session.path == current && session.hasDraft)

        session.requestFile(next, remaining: [current, next])
        let replacement = try #require(session.fileSwitch)
        session.cancelFileSwitch()
        session.confirmFileSwitch(replacement, remaining: [current, next])
        #expect(session.path == next && !session.hasDraft)
    }

    @Test func quitRequiresConsentForAllDraftsAndDoesNotResetTheirState() {
        let first = ConflictResolverSession(path: current, window: nil, workspace: nil) {}
        let second = ConflictResolverSession(path: next, window: nil, workspace: nil) {}
        let sessions = [first, second]
        #expect(ConflictResolverWindows.canQuit(sessions: sessions) { _ in
            Issue.record("A clean resolver should not prompt.")
            return false
        })

        first.hasDraft = true
        second.hasDraft = true
        let keptEditing = ConflictResolverWindows.canQuit(sessions: sessions) {
            #expect($0 == 2)
            return false
        }
        #expect(!keptEditing)
        #expect(first.hasDraft && second.hasDraft)

        let confirmed = ConflictResolverWindows.canQuit(sessions: sessions) {
            #expect($0 == 2)
            return true
        }
        #expect(confirmed)
        #expect(first.hasDraft && second.hasDraft)
    }

    @Test func quitWaitsForAnInFlightResolutionOrAFileSwitchPrompt() {
        let session = ConflictResolverSession(path: current, window: nil, workspace: nil) {}
        session.hasDraft = true
        session.busy = true
        #expect(!ConflictResolverWindows.canQuit(sessions: [session]) { _ in
            Issue.record("Quit should wait for the resolution to finish.")
            return true
        })

        session.busy = false
        session.requestFile(next, remaining: [current, next])
        #expect(!ConflictResolverWindows.canQuit(sessions: [session]) { _ in
            Issue.record("Quit should wait for the existing file-switch prompt.")
            return true
        })
        #expect(session.path == current && session.hasDraft)
    }
}
