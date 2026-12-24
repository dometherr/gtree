import AppKit
import Foundation
import SwiftUI

enum ConflictLineMatch: Equatable, Sendable {
    case current, incoming

    var tint: Color {
        switch self {
        case .current: Theme.accent
        case .incoming: Theme.violet
        }
    }

    @MainActor var background: NSColor { NSColor(tint).withAlphaComponent(0.18) }
}

struct ConflictLineMatches: Sendable {
    let current: Set<Int>
    let incoming: Set<Int>
    let isLimited: Bool
    private let currentText: [Data]
    private let incomingText: [Data]
    private static let lineLimit = 2_500
    private static let byteLimit = 300_000

    init(base: String?, current: String?, incoming: String?) {
        let versions = [base, current, incoming].compactMap { $0 }
        let withinBudget = versions.allSatisfy { Self.withinBudget($0) }
        let original = withinBudget ? base.map(Self.lines) ?? [] : []
        currentText = withinBudget ? current.map(Self.lines) ?? [] : []
        incomingText = withinBudget ? incoming.map(Self.lines) ?? [] : []
        isLimited = !withinBudget
        self.current = Self.changedLines(from: original, to: currentText)
        self.incoming = Self.changedLines(from: original, to: incomingText)
    }

    static func withinBudget(_ text: String) -> Bool {
        text.utf8.count <= byteLimit && text.utf8.lazy.filter { $0 == 10 }.prefix(lineLimit).count < lineLimit
    }

    func inResult(_ result: String) -> [Int: ConflictLineMatch] {
        guard !isLimited, Self.withinBudget(result) else { return [:] }
        let lines = Self.lines(result)
        let matchingCurrent = Self.match(current, from: currentText, in: lines)
        let matchingIncoming = Self.match(incoming, from: incomingText, in: lines)
        var matches: [Int: ConflictLineMatch] = [:]
        // Shared matches are neutral. The colors represent matching changed
        // lines in an aligned version, not where the user got the text.
        for line in matchingCurrent.subtracting(matchingIncoming) { matches[line] = .current }
        for line in matchingIncoming.subtracting(matchingCurrent) { matches[line] = .incoming }
        return matches
    }

    private static func lines(_ text: String) -> [Data] {
        text.components(separatedBy: "\n").map { Data($0.utf8) }
    }

    private static func changedLines(from base: [Data], to version: [Data]) -> Set<Int> {
        Set(version.difference(from: base).insertions.compactMap { change in
            if case .insert(let offset, _, _) = change { return offset }
            return nil
        })
    }

    private static func match(_ changed: Set<Int>, from version: [Data], in result: [Data]) -> Set<Int> {
        guard !changed.isEmpty else { return [] }
        let difference = result.difference(from: version)
        let removed = Set(difference.removals.map { change in
            if case .remove(let offset, _, _) = change { return offset }
            return -1
        })
        let inserted = Set(difference.insertions.map { change in
            if case .insert(let offset, _, _) = change { return offset }
            return -1
        })
        let keptVersion = version.indices.lazy.filter { !removed.contains($0) }
        let keptResult = result.indices.lazy.filter { !inserted.contains($0) }
        return Set(zip(keptVersion, keptResult).compactMap { original, result in
            changed.contains(original) ? result : nil
        })
    }
}
