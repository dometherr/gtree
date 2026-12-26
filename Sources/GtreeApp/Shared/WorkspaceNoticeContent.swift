import SwiftUI

/// Fits short notices to their contents and keeps the dismiss button at the
/// trailing edge when the message needs the available width.
struct WorkspaceNoticeContent: View {
    let message: String
    let failed: Bool
    let dismissLabel: String
    let dismiss: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(wrapping: false).fixedSize(horizontal: true, vertical: false)
            row(wrapping: true)
        }
        .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 4)
    }

    private func row(wrapping: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: failed ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(failed ? Theme.red : Theme.accent)
            Text(message).font(.system(size: 12)).foregroundStyle(Theme.text)
                .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: wrapping ? .infinity : nil, alignment: .leading)
            GlyphButton(symbol: "xmark", label: dismissLabel, action: dismiss)
                .fixedSize()
        }
    }
}
