import SwiftUI
import AppKit
import GtreeCore

struct RepositoryHeader: View {
    let repo: Repository
    var compact = false

    var body: some View {
        if compact { compactHeader } else { expandedHeader }
    }

    private var compactHeader: some View {
        HStack(spacing: 12) {
            Text(repo.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text)
                .lineLimit(1).help(repo.path.path)
            Spacer(minLength: 0)
            Label(repo.branch, systemImage: "arrow.branch")
                .foregroundStyle(Theme.accent).lineLimit(1).help("Branch: \(repo.branch)")
            Label("\(repo.changes.count)", systemImage: "square.stack")
                .foregroundStyle(Theme.secondary).help("\(repo.staged.count) staged · \(repo.unstaged.count) unstaged")
            Label([syncTitle, syncCounts, syncUpstream].compactMap { $0 }.joined(separator: " · "), systemImage: "arrow.triangle.swap")
                .foregroundStyle(Theme.secondary).lineLimit(1)
                .help(["Sync", syncTitle, syncUpstream, syncCounts].compactMap { $0 }.joined(separator: " · "))
        }
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 12).frame(height: 40)
        .background(Theme.panel.opacity(0.67), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.border))
    }

    private var expandedHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text("Repository").foregroundStyle(Theme.muted)
                }.font(.system(size: 11, weight: .medium))
                HStack(spacing: 10) {
                    Text(repo.name).font(.system(size: 25, weight: .semibold)).tracking(-1.0).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 4) {
                        EmeraldDot()
                        Text("Local").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.secondary)
                    }.padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Theme.panelRaised, in: Capsule())
                }
                .measureDockFrame(\.title)
                Text(repo.path.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                    .measureDockFrame(\.path)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                metric("Branch", repo.branch, "\(repo.refs.filter { $0.kind == "local" }.count) local", "point.topleft.down.curvedto.point.bottomright.up", accent: true)
                metric("Changes", "\(repo.changes.count)", "\(repo.staged.count) staged · \(repo.unstaged.count) unstaged", "square.stack")
                metric("Sync", syncTitle, syncUpstream, "arrow.triangle.swap", counts: syncCounts)
            }
            .layoutPriority(1)
            .measureDockFrame(\.cards)
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
    }

    private var syncTitle: String {
        switch repo.sync {
        case .localOnly: "Local only"
        case .noUpstream: "No upstream"
        case .upstreamGone: "Upstream gone"
        case .tracking(_, let ahead, let behind): ahead == 0 && behind == 0 ? "Up to date" : "Changes"
        }
    }

    private var syncUpstream: String? {
        switch repo.sync {
        case .localOnly, .noUpstream: nil
        case .upstreamGone(let upstream), .tracking(let upstream, _, _): upstream
        }
    }

    private var syncCounts: String? {
        guard case .tracking(_, let ahead, let behind) = repo.sync else { return nil }
        return "↑ \(ahead) ↓ \(behind)"
    }

    private func metric(_ label: String, _ title: String, _ detail: String?, _ icon: String,
                        accent: Bool = false, counts: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Label(label, systemImage: icon).foregroundStyle(Theme.muted)
                if let counts { Text(counts).foregroundStyle(Theme.secondary).fixedSize() }
            }.font(.system(size: 10, weight: .medium))
            Text(title).font(.system(size: 17, weight: .semibold)).tracking(-0.4).foregroundStyle(accent ? Theme.accent : Theme.text).lineLimit(1)
            if let detail {
                Text(detail).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
            }
        }.padding(10).frame(minWidth: 85, idealWidth: 125, maxWidth: 142, alignment: .leading)
            .help([label, title, detail, counts].compactMap { $0 }.joined(separator: " · "))
            .background(Theme.panel.opacity(0.67), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.border))
    }
}

