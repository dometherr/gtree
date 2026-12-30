import AppKit
import SwiftUI
import WebKit

struct MarkdownModePicker: View {
    @Binding var rendered: Bool

    var body: some View {
        HStack(spacing: 3) {
            modeButton("Source", rendered: false)
            modeButton("Preview", rendered: true)
        }
        .padding(3)
        .background(Theme.canvas.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Markdown display mode")
    }

    private func modeButton(_ title: String, rendered value: Bool) -> some View {
        Button { rendered = value } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(rendered == value ? Theme.text : Theme.secondary)
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(rendered == value ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(InteractiveStyle())
        .accessibilityAddTraits(rendered == value ? .isSelected : [])
    }
}

@MainActor
final class MarkdownReadingPosition {
    let id = UUID()
    var offset: Double?
}

/// WebKit hosts only the bundled document renderer within the native window.
/// Repository content is passed as data, never interpolated into JavaScript.
struct MarkdownDocumentView: View {
    let text: String
    var anchor: String? = nil
    var onRepositoryLink: ((String) -> Void)? = nil
    var repositoryImage: ((String) async -> String?)? = nil
    var readingPosition: MarkdownReadingPosition? = nil
    var failureRecovery: String? = "Switch to Source to read the document."
    @State private var failure: String?

    var body: some View {
        ZStack {
            MarkdownWebView(text: text, anchor: anchor, onRepositoryLink: onRepositoryLink,
                repositoryImage: repositoryImage, readingPosition: readingPosition, failure: $failure)
            if let failure {
                VStack(spacing: 10) {
                    Image(systemName: "doc.badge.ellipsis").font(.system(size: 25, weight: .light))
                    Text("Markdown preview unavailable").font(.system(size: 14, weight: .semibold))
                    Text(failure).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    if let failureRecovery {
                        Text(failureRecovery).font(.system(size: 11))
                    }
                }
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.panel)
            }
        }
    }
}

private struct MarkdownWebView: NSViewRepresentable {
    let text: String
    let anchor: String?
    let onRepositoryLink: ((String) -> Void)?
    let repositoryImage: ((String) async -> String?)?
    let readingPosition: MarkdownReadingPosition?
    @Binding var failure: String?
    @Environment(\.translucentWorkspace) private var translucent

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "documentLink")
        if readingPosition != nil {
            configuration.userContentController.add(context.coordinator, name: "documentScroll")
        }
        configuration.userContentController.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "documentImage")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.underPageBackgroundColor = NSColor(Theme.document).withAlphaComponent(translucent ? 0.62 : 1)
        webView.allowsMagnification = true
        webView.setAccessibilityLabel("Rendered Markdown")

        let rendererBundle = Bundle.main.url(forResource: "Gtree_Gtree", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? Bundle.module
        guard let root = rendererBundle.url(forResource: "Renderer", withExtension: nil) else {
            DispatchQueue.main.async { failure = "The document renderer could not be found." }
            return webView
        }
        let index = root.appendingPathComponent("index.html")
        context.coordinator.indexURL = index
        webView.loadFileURL(index, allowingReadAccessTo: root)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        let background = NSColor(Theme.document).withAlphaComponent(translucent ? 0.62 : 1)
        if webView.underPageBackgroundColor != background { webView.underPageBackgroundColor = background }
        context.coordinator.renderIfNeeded(in: webView)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "documentLink")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "documentScroll")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "documentImage", contentWorld: .page)
        webView.navigationDelegate = nil
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
        var parent: MarkdownWebView
        var indexURL: URL?
        private var ready = false
        private var rendering = false
        private var renderedText: String?
        private var renderedAnchor: String?

        init(_ parent: MarkdownWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            renderIfNeeded(in: webView)
        }

        func renderIfNeeded(in webView: WKWebView) {
            guard ready, !rendering else { return }
            let text = parent.text
            if renderedText != text {
                rendering = true
                let anchor = parent.anchor
                let offset = parent.readingPosition?.offset
                webView.callAsyncJavaScript("await window.renderMarkdown(source, anchor, offset)",
                    arguments: ["source": text, "anchor": anchor as Any? ?? NSNull(),
                        "offset": offset as Any? ?? NSNull()], in: nil, in: .page) { [weak self, weak webView] result in
                    guard let self, let webView else { return }
                    self.rendering = false
                    self.renderedText = text
                    self.renderedAnchor = anchor
                    if case .failure(let error) = result { self.parent.failure = error.localizedDescription }
                    else { self.parent.failure = nil }
                    self.renderIfNeeded(in: webView)
                }
            } else if let anchor = parent.anchor, renderedAnchor != anchor {
                renderedAnchor = anchor
                webView.callAsyncJavaScript("window.scrollToHeading(anchor)", arguments: ["anchor": anchor], in: nil, in: .page, completionHandler: nil)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.failure = error.localizedDescription
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.failure = error.localizedDescription
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.failure = "The document rendering process stopped."
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            decisionHandler(!ready && action.request.url == indexURL && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            if message.name == "documentScroll" {
                if let offset = message.body as? Double, offset.isFinite, offset >= 0 {
                    parent.readingPosition?.offset = offset
                }
                return
            }
            guard message.name == "documentLink", let href = message.body as? String,
                  let components = URLComponents(string: href) else { return }
            if let scheme = components.scheme?.lowercased() {
                if ["https", "http", "mailto"].contains(scheme), let url = components.url {
                    NSWorkspace.shared.open(url)
                }
            } else if components.host == nil {
                parent.onRepositoryLink?(href)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
            guard message.name == "documentImage", message.frameInfo.isMainFrame,
                  let href = message.body as? String, let load = parent.repositoryImage else {
                replyHandler(NSNull(), nil)
                return
            }
            Task { @MainActor in
                let image = await load(href)
                replyHandler(image as Any? ?? NSNull(), nil)
            }
        }
    }
}
