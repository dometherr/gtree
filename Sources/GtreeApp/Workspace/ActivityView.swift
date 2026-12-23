import SwiftUI
import AppKit
import GtreeCore

struct ActivityView: View {
    @ObservedObject var model: WorkspaceModel
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Git activity").font(.system(size: 19, weight: .semibold)).foregroundStyle(Theme.text)
                    Text("Commands executed during this session").font(.system(size: 11)).foregroundStyle(Theme.muted)
                }.padding(16)
                if model.activity.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "terminal").font(.system(size: 29, weight: .light)).foregroundStyle(Theme.accent)
                        Text("No commands yet").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("Git operations will appear here.").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(model.activity) { entry in
                                VStack(alignment: .leading, spacing: 11) {
                                    HStack(spacing: 8) {
                                        Image(systemName: entry.success ? "checkmark.circle" : "exclamationmark.circle")
                                            .foregroundStyle(entry.success ? Theme.accent : Theme.red)
                                        Text(entry.command).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Theme.text)
                                        Spacer()
                                        Text(entry.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 10)).foregroundStyle(Theme.muted)
                                    }
                                    Text(entry.output.isEmpty ? "Completed successfully." : entry.output).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.secondary).textSelection(.enabled)
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border))
                            }
                        }.padding(14).compactScrollbars()
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

