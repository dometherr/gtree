import GtreeCore
import SwiftUI

struct ReviewDescriptionSheet: View {
    let request: HostedReviewRequest
    @Environment(\.dismiss) private var dismiss
    @State private var rendered = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Description").font(.headline).foregroundStyle(Theme.text)
                    Text("#\(request.id) \(request.title)").font(.subheadline).foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
                Spacer()
                MarkdownModePicker(rendered: $rendered)
                Button("Done") { dismiss() }.buttonStyle(SoftButton())
            }.padding(16)
            Rectangle().fill(Theme.border).frame(height: 1)
            if rendered {
                MarkdownDocumentView(text: request.description)
            } else {
                ScrollView {
                    Text(request.description).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }.compactScrollbars()
            }
        }
        .frame(minWidth: 400, idealWidth: 680, minHeight: 320, idealHeight: 500)
        .background(Theme.panel)
    }
}
