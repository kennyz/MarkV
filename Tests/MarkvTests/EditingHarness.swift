import AppKit
import Foundation
import Testing
import WebKit
@testable import Markv

@MainActor
final class EditingHarness {
    let webView: WKWebView
    let coordinator: MarkdownWebView.Coordinator
    let window: NSWindow

    init() {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: MarkdownWebView.shortcutDetectorJavaScript,
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        coordinator = MarkdownWebView.Coordinator(
            onChange: { _ in }, onPDFExport: { _ in }, onImageImport: { _ in }
        )
        for name in ["editorChanged", "editorEditingBegan", "editorHeadingChanged", "editorModeChanged", "imageImported", "outlineVisibility", "copyText"] {
            configuration.userContentController.add(coordinator, name: name)
        }
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 650), configuration: configuration)
        window = NSWindow(contentRect: webView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = webView
        window.makeFirstResponder(webView)
        webView.navigationDelegate = coordinator
        // WebKit stops painting when the window is off-screen or covered by others. The screen's
        // origin isn't always (0, 0), so place the window on it, and ignore windows on top.
        if let screen = NSScreen.main { window.setFrameOrigin(screen.visibleFrame.origin) }
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if webView.responds(to: occlusion) {
            typealias Setter = @convention(c) (NSObject, Selector, Bool) -> Void
            unsafeBitCast(webView.method(for: occlusion), to: Setter.self)(webView, occlusion, false)
        }
    }

    func load(_ markdown: String) async throws {
        if !coordinator.isReady {
            webView.loadHTMLString(MarkdownWebView.documentShell, baseURL: nil)
            for _ in 0..<200 {
                if coordinator.isReady { break }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        try #require(coordinator.isReady)
        let payload = try JSONSerialization.data(withJSONObject: [
            MarkdownRenderer.render(markdown), markdown, "white", false, false, "zh", 17
        ] as [Any])
        _ = try await evaluate("markvSetContent(...\(String(decoding: payload, as: UTF8.self))); 'loaded';")
    }

    func evaluate(_ script: String) async throws -> String {
        let result = try await webView.evaluateJavaScript(script)
        return result as? String ?? ""
    }

    func bind(_ model: AppModel) {
        coordinator.onChange = { [weak self, weak model] text in
            guard let self, let model else { return }
            model.updateDocument(text)
            self.apply(model)
        }
        coordinator.onSourceModeChange = { [weak self, weak model] source, text in
            guard let self, let model else { return }
            model.updateEditorMode(source: source, markdown: text)
            self.apply(model)
        }
        apply(model)
    }

    func apply(_ model: AppModel) {
        let state = MarkdownWebView.Coordinator.NativeState(
            markdown: model.documentText, documentID: model.currentFile?.path ?? "mode-test", theme: "white",
            fontSize: model.editorFontSize, focusMode: false, typewriterMode: false,
            language: "zh", baseURL: model.currentFile?.deletingLastPathComponent(),
            sourceMode: model.isSourceMode
        )
        coordinator.pending = state
        coordinator.apply(state, in: webView)
    }

    func waitForJavaScript(_ condition: String) async throws {
        for _ in 0..<100 {
            if try await evaluate("String(\(condition));") == "true" { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try await evaluate("String(\(condition));") == "true")
    }

    func snapshot(_ name: String) async throws {
        guard let directory = ProcessInfo.processInfo.environment["MARKV_EDITING_SNAPSHOTS"] else { return }
        let image = try await webView.takeSnapshot(configuration: nil)
        let representation = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let data = try #require(representation.representation(using: .png, properties: [:]))
        let folder = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
