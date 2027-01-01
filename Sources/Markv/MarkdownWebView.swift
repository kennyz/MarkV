import AppKit
import SwiftUI
import WebKit

enum PDFExportError: LocalizedError {
    case failed

    var errorDescription: String? {
        "The print operation did not create a PDF file."
    }
}

enum EditorAction: Equatable {
    case paragraph
    case heading(Int)
    case bold
    case italic
    case strike
    case inlineCode
    case codeBlock
    case quote
    case unorderedList
    case orderedList
    case taskList
    case link
    case image
    case insertImage(String)
    case table
    case horizontalRule
    case jumpToHeading(String)
    case focusEditor
    case toggleSourceMode
    case exportPDF(URL)
}

struct EditorCommand: Identifiable, Equatable {
    let id = UUID()
    let action: EditorAction
}

struct EditorImagePayload: Equatable {
    let data: Data
    let suggestedFilename: String?
    let mimeType: String?
}

@MainActor
enum MarkvPDFExporter {
    private static let a4Page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    private static let pageMargin: CGFloat = 42

    static func export(
        _ webView: WKWebView,
        to destination: URL,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        Task { @MainActor in
            do {
                _ = try await webView.evaluateJavaScript(
                    "document.body.classList.add('pdf-export'); true"
                )
                let dimensions = try await pageDimensions(in: webView)
                let configuration = WKPDFConfiguration()
                configuration.rect = CGRect(origin: .zero, size: dimensions)
                configuration.allowTransparentBackground = false
                let sourceData = try await webView.pdf(configuration: configuration)
                _ = try? await webView.evaluateJavaScript(
                    "document.body.classList.remove('pdf-export'); true"
                )

                let paginated = try paginate(sourceData)
                try paginated.write(to: destination, options: .atomic)
                completion(.success(destination))
            } catch {
                _ = try? await webView.evaluateJavaScript(
                    "document.body.classList.remove('pdf-export'); true"
                )
                completion(.failure(error))
            }
        }
    }

    private static func pageDimensions(in webView: WKWebView) async throws -> CGSize {
        let result = try await webView.evaluateJavaScript(
            """
            ({
              width: Math.max(document.documentElement.scrollWidth, document.body.scrollWidth),
              height: Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)
            })
            """
        )
        guard let values = result as? [String: Any],
              let width = (values["width"] as? NSNumber)?.doubleValue,
              let height = (values["height"] as? NSNumber)?.doubleValue,
              width > 0,
              height > 0 else {
            throw PDFExportError.failed
        }
        return CGSize(width: width, height: height)
    }

    static func paginate(_ sourceData: Data) throws -> Data {
        guard let provider = CGDataProvider(data: sourceData as CFData),
              let sourceDocument = CGPDFDocument(provider),
              sourceDocument.numberOfPages > 0 else {
            throw PDFExportError.failed
        }

        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData) else {
            throw PDFExportError.failed
        }
        var pageBox = a4Page
        guard let context = CGContext(consumer: consumer, mediaBox: &pageBox, nil) else {
            throw PDFExportError.failed
        }

        let printable = a4Page.insetBy(dx: pageMargin, dy: pageMargin)
        for pageNumber in 1...sourceDocument.numberOfPages {
            guard let sourcePage = sourceDocument.page(at: pageNumber) else { continue }
            let sourceBox = sourcePage.getBoxRect(.mediaBox)
            guard sourceBox.width > 0, sourceBox.height > 0 else { continue }

            let scale = printable.width / sourceBox.width
            let sourceSliceHeight = printable.height / scale
            let sliceCount = max(1, Int(ceil(sourceBox.height / sourceSliceHeight)))

            for sliceIndex in 0..<sliceCount {
                let sourceUpperY = sourceBox.maxY - (CGFloat(sliceIndex) * sourceSliceHeight)
                let xOffset = printable.minX - (sourceBox.minX * scale)
                let yOffset = printable.maxY - (sourceUpperY * scale)

                context.beginPDFPage(nil)
                context.saveGState()
                context.clip(to: printable)
                context.concatenate(CGAffineTransform(
                    a: scale,
                    b: 0,
                    c: 0,
                    d: scale,
                    tx: xOffset,
                    ty: yOffset
                ))
                context.drawPDFPage(sourcePage)
                context.restoreGState()
                context.endPDFPage()
            }
        }

        context.closePDF()
        guard output.length > 0 else { throw PDFExportError.failed }
        return output as Data
    }
}

struct MarkdownWebView: NSViewRepresentable {
    let markdown: String
    let documentID: String
    let theme: AppearanceTheme
    let fontSize: Double
    let baseURL: URL?
    let focusMode: Bool
    let typewriterMode: Bool
    let language: AppLanguage
    let command: EditorCommand?
    let sourceMode: Bool
    var outlineVisible = true
    var codeHighlight = true
    var onOutlineVisibilityChange: (Bool) -> Void = { _ in }
    let onChange: (String) -> Void
    let onEditingBegan: () -> Void
    let onHeadingLevelChange: (Int) -> Void
    let onSourceModeChange: (Bool, String) -> Void
    let onPDFExport: (Result<URL, Error>) -> Void
    let onImageImport: (EditorImagePayload) -> Void

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(
            onChange: onChange,
            onPDFExport: onPDFExport,
            onImageImport: onImageImport
        )
        coordinator.onEditingBegan = onEditingBegan
        coordinator.onHeadingLevelChange = onHeadingLevelChange
        coordinator.onSourceModeChange = onSourceModeChange
        coordinator.onOutlineVisibilityChange = onOutlineVisibilityChange
        return coordinator
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        if let baseURL {
            configuration.setURLSchemeHandler(
                LocalImageSchemeHandler(rootURL: baseURL),
                forURLScheme: LocalImageSchemeHandler.scheme
            )
        }
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.shortcutDetectorJavaScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        configuration.userContentController.add(context.coordinator, name: "editorChanged")
        configuration.userContentController.add(context.coordinator, name: "editorEditingBegan")
        configuration.userContentController.add(context.coordinator, name: "editorHeadingChanged")
        configuration.userContentController.add(context.coordinator, name: "editorModeChanged")
        configuration.userContentController.add(context.coordinator, name: "imageImported")
        configuration.userContentController.add(context.coordinator, name: "outlineVisibility")
        configuration.userContentController.add(context.coordinator, name: "copyText")

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.loadHTMLString(Self.documentShell, baseURL: baseURL)
        context.coordinator.pending = .init(
            markdown: markdown,
            documentID: documentID,
            theme: theme.rawValue,
            fontSize: fontSize,
            focusMode: focusMode,
            typewriterMode: typewriterMode,
            language: language.rawValue,
            baseURL: baseURL,
            sourceMode: sourceMode,
            outlineVisible: outlineVisible,
            codeHighlight: codeHighlight
        )
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onEditingBegan = onEditingBegan
        context.coordinator.onHeadingLevelChange = onHeadingLevelChange
        context.coordinator.onSourceModeChange = onSourceModeChange
        context.coordinator.onOutlineVisibilityChange = onOutlineVisibilityChange
        context.coordinator.onPDFExport = onPDFExport
        context.coordinator.onImageImport = onImageImport
        let state = Coordinator.NativeState(
            markdown: markdown,
            documentID: documentID,
            theme: theme.rawValue,
            fontSize: fontSize,
            focusMode: focusMode,
            typewriterMode: typewriterMode,
            language: language.rawValue,
            baseURL: baseURL,
            sourceMode: sourceMode,
            outlineVisible: outlineVisible,
            codeHighlight: codeHighlight
        )
        context.coordinator.pending = state

        guard context.coordinator.isReady else { return }
        context.coordinator.apply(state, in: webView) {
            context.coordinator.execute(command, in: webView)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "editorChanged")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "editorEditingBegan")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "editorHeadingChanged")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "editorModeChanged")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "imageImported")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "outlineVisibility")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "copyText")
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        struct NativeState {
            let markdown: String
            let documentID: String
            let theme: String
            let fontSize: Double
            let focusMode: Bool
            let typewriterMode: Bool
            let language: String
            let baseURL: URL?
            var sourceMode = false
            var outlineVisible = true
            var codeHighlight = true
        }

        var isReady = false
        var pending: NativeState?
        var onChange: (String) -> Void
        var onEditingBegan: () -> Void = {}
        var onHeadingLevelChange: (Int) -> Void = { _ in }
        var onSourceModeChange: (Bool, String) -> Void = { _, _ in }
        var onOutlineVisibilityChange: (Bool) -> Void = { _ in }
        var onCopyText: (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        var onPDFExport: (Result<URL, Error>) -> Void
        var onImageImport: (EditorImagePayload) -> Void
        private var lastWebMarkdown: String?
        private var lastNativeMarkdown: String?
        private var lastDocumentID = ""
        private var lastCommandID: UUID?
        private var lastSourceMode = false

        init(
            onChange: @escaping (String) -> Void,
            onPDFExport: @escaping (Result<URL, Error>) -> Void,
            onImageImport: @escaping (EditorImagePayload) -> Void
        ) {
            self.onChange = onChange
            self.onPDFExport = onPDFExport
            self.onImageImport = onImageImport
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isReady = true
            if let pending {
                apply(pending, in: webView, force: true)
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "copyText", let text = message.body as? String {
                onCopyText(text)
                return
            }
            if message.name == "outlineVisibility", let visible = message.body as? Bool {
                onOutlineVisibilityChange(visible)
                return
            }
            if message.name == "editorEditingBegan" {
                onEditingBegan()
            } else if message.name == "editorHeadingChanged", let level = message.body as? Int {
                onHeadingLevelChange(level)
                return
            } else if message.name == "editorChanged", let markdown = message.body as? String {
                lastWebMarkdown = markdown
                onChange(markdown)
                return
            } else if message.name == "editorModeChanged",
                      let values = message.body as? [String: Any],
                      let source = values["source"] as? Bool,
                      let markdown = values["markdown"] as? String {
                lastWebMarkdown = markdown
                onSourceModeChange(source, markdown)
                return
            }

            guard message.name == "imageImported",
                  let values = message.body as? [String: Any] else { return }
            if values["error"] as? String == "tooLarge" {
                let language = AppLanguage(rawValue: pending?.language ?? "") ?? .english
                let alert = NSAlert()
                alert.messageText = language.text("Images larger than 25 MB are not supported.")
                alert.addButton(withTitle: language.text("OK"))
                alert.runModal()
                return
            }
            if let payload = MarkdownWebView.imagePayload(from: values) {
                onImageImport(payload)
            }
            return
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping @MainActor (String?) -> Void
        ) {
            let alert = NSAlert()
            let language = AppLanguage(rawValue: pending?.language ?? "") ?? .english
            alert.messageText = prompt
            alert.addButton(withTitle: language.text("Insert"))
            alert.addButton(withTitle: language.text("Cancel"))
            let field = NSTextField(string: defaultText ?? "https://")
            field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
            alert.accessoryView = field
            completionHandler(alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
        }

        func apply(
            _ state: NativeState,
            in webView: WKWebView,
            force: Bool = false,
            completion: (() -> Void)? = nil
        ) {
            let documentChanged = state.documentID != lastDocumentID
            let modeChanged = state.sourceMode != lastSourceMode
            let originatedOutsideEditor = state.markdown != lastWebMarkdown && state.markdown != lastNativeMarkdown
            webView.evaluateJavaScript("window.markvSetCodeHighlight(\(state.codeHighlight))")
            webView.evaluateJavaScript("window.markvSetOutlineVisible(\(state.outlineVisible))")

            if force || documentChanged || originatedOutsideEditor || modeChanged {
                let html = MarkdownRenderer.render(
                    state.markdown,
                    localImageBaseURL: state.baseURL
                )
                guard let payload = json([html, state.markdown, state.theme, state.focusMode, state.typewriterMode, state.language, state.fontSize, state.sourceMode, modeChanged && !documentChanged]) else { return }
                webView.evaluateJavaScript("window.markvSetContent(...\(payload))") { _, _ in
                    completion?()
                }
                lastNativeMarkdown = state.markdown
                lastWebMarkdown = nil
                lastDocumentID = state.documentID
                lastSourceMode = state.sourceMode
            } else if let payload = json([state.theme, state.focusMode, state.typewriterMode, state.language, state.fontSize]) {
                webView.evaluateJavaScript("window.markvSetPresentation(...\(payload))") { _, _ in
                    completion?()
                }
            }
        }

        func execute(_ command: EditorCommand?, in webView: WKWebView) {
            guard let command, command.id != lastCommandID else { return }
            lastCommandID = command.id

            if case .exportPDF(let destination) = command.action {
                exportPDF(from: webView, to: destination)
                return
            }

            let name: String
            let value: Any
            switch command.action {
            case .paragraph: (name, value) = ("block", "p")
            case .heading(let level): (name, value) = ("block", "h\(min(max(level, 1), 6))")
            case .bold: (name, value) = ("bold", "")
            case .italic: (name, value) = ("italic", "")
            case .strike: (name, value) = ("strike", "")
            case .inlineCode: (name, value) = ("inlineCode", "")
            case .codeBlock: (name, value) = ("block", "pre")
            case .quote: (name, value) = ("block", "blockquote")
            case .unorderedList: (name, value) = ("unorderedList", "")
            case .orderedList: (name, value) = ("orderedList", "")
            case .taskList: (name, value) = ("taskList", "")
            case .link: (name, value) = ("link", "")
            case .image: (name, value) = ("image", "")
            case .insertImage(let path): (name, value) = ("insertImage", path)
            case .table: (name, value) = ("table", "")
            case .horizontalRule: (name, value) = ("horizontalRule", "")
            case .jumpToHeading(let anchor): (name, value) = ("jump", anchor)
            case .focusEditor: (name, value) = ("focus", "")
            case .toggleSourceMode: (name, value) = ("sourceMode", "")
            case .exportPDF: return
            }
            guard let payload = json([name, value]) else { return }
            webView.evaluateJavaScript("window.markvCommand(...\(payload))")
        }

        private func exportPDF(from webView: WKWebView, to destination: URL) {
            guard lastSourceMode else {
                MarkvPDFExporter.export(webView, to: destination, completion: onPDFExport)
                return
            }
            Task { @MainActor in
                do {
                    let markdown = try await webView.evaluateJavaScript("document.getElementById('source').value") as? String ?? ""
                    let html = MarkdownRenderer.render(markdown, localImageBaseURL: pending?.baseURL)
                    guard let payload = json([html]) else { throw PDFExportError.failed }
                    _ = try await webView.evaluateJavaScript("window.markvSetRenderedHTML(...\(payload))")
                    MarkvPDFExporter.export(webView, to: destination, completion: onPDFExport)
                } catch {
                    onPDFExport(.failure(error))
                }
            }
        }

        private func json(_ value: Any) -> String? {
            guard let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }

    static let shortcutDetectorJavaScript = #"""
    globalThis.markvNormalizeShortcutText = function(value) {
      return String(value || '')
        .replace(/[\u200B\u2060\uFEFF]/g, '')
        .replace(/[\u00A0\u202F]/g, ' ')
        .replace(/[\r\n]/g, '');
    };

    globalThis.markvDetectShortcut = function(value) {
      const text = globalThis.markvNormalizeShortcutText(value);
      const heading = text.match(/^(#{1,6}) $/);
      if (heading) return {type:'heading', level:heading[1].length};
      if (/^- \[[ xX]\] $/.test(text)) return {type:'task', checked:/[xX]/.test(text)};
      if (/^> $/.test(text)) return {type:'quote'};
      if (/^[-*+] $/.test(text)) return {type:'unordered'};
      if (/^1\. $/.test(text)) return {type:'ordered'};
      const fence = text.trim().match(/^(```|~~~)([\w+-]*)$/);
      if (fence) return {type:'code', language:fence[2] || ''};
      return null;
    };

    globalThis.markvDetectTaskItem = function(value) {
      const text = globalThis.markvNormalizeShortcutText(value);
      if (/^\[[ xX]\] $/.test(text)) return {checked:/[xX]/.test(text)};
      return null;
    };
    """#

    static func imagePayload(from values: [String: Any]) -> EditorImagePayload? {
        guard let base64 = values["base64"] as? String,
              let data = Data(base64Encoded: base64) else { return nil }
        return EditorImagePayload(
            data: data,
            suggestedFilename: values["name"] as? String,
            mimeType: values["mimeType"] as? String
        )
    }

    static let documentShell = #"""
    <!doctype html>
    <html data-theme="khaki" data-language="en">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: file: https: http: markv-image:">
      <style>
        :root { color-scheme:light; --paper:#fbfaf6; --ink:#333330; --heading:#262624; --muted:#8c8c86; --accent:#4183c4; --line:#e6e4dc; --rule:#e2e0d8; --inline:#f1efe8; --code-bg:#f6f4ee; --code-line:#e6e3da; --zebra:#f6f4ee; --quote:#77776f; --quote-line:#dcd9cf; --selection:#cfe0f5; --mono:"SF Mono",Menlo,ui-monospace,monospace; }
        :root[data-theme="white"] { --paper:#ffffff; --ink:#333333; --heading:#222222; --muted:#999999; --line:#eeeeee; --rule:#e7e7e7; --inline:#f3f4f4; --code-bg:#f8f8f8; --code-line:#e7eaed; --zebra:#f8f8f8; --quote:#777777; --quote-line:#dfe2e5; --selection:#b5d6fc; }
        * { box-sizing:border-box; }
        html,body { margin:0; min-height:100%; background:var(--paper); }
        body { color:var(--ink); font-family:-apple-system,BlinkMacSystemFont,"Helvetica Neue","PingFang SC","Hiragino Sans GB",sans-serif; -webkit-font-smoothing:antialiased; transition:background .18s ease; }
        ::-webkit-scrollbar { width:6px; height:6px; }
        ::-webkit-scrollbar-track { background:transparent; }
        ::-webkit-scrollbar-thumb { background:transparent; border-radius:999px; }
        :hover::-webkit-scrollbar-thumb { background:rgba(0,0,0,.14); }
        ::-webkit-scrollbar-thumb:hover { background:rgba(0,0,0,.28); }
        #editor { max-width:860px; min-height:100vh; margin:0 auto; padding:36px 48px 45vh; font-size:var(--editor-font-size,17px); line-height:1.65; caret-color:var(--ink); outline:none; word-wrap:break-word; }
        [hidden] { display:none !important; }
        #source { display:block; width:100%; max-width:860px; min-height:100vh; margin:0 auto; padding:36px 48px 45vh; border:0; outline:none; resize:none; background:var(--paper); color:var(--ink); font-family:var(--mono); font-size:var(--editor-font-size,17px); line-height:1.7; tab-size:4; caret-color:var(--ink); }
        #editor:empty::before { content:"Start writing…"; color:var(--muted); opacity:.6; pointer-events:none; }
        :root[data-language="zh"] #editor:empty::before { content:"开始写作…"; }
        #editor > * { transition:opacity .16s ease; }
        body.focus-mode #editor > * { opacity:.28; }
        body.focus-mode #editor > .active-block { opacity:1; }
        body.pdf-export #editor { min-height:0; padding-bottom:24px; }
        body.pdf-export.focus-mode #editor > * { opacity:1; }
        body.pdf-export #editor:empty::before, body.pdf-export #editor:focus p:empty::after { content:none; }
        body.pdf-export .md-reveal::before, body.pdf-export .md-reveal::after { content:none !important; }
        body.pdf-export #editor { display:block !important; }
        body.pdf-export #source { display:none !important; }
        ::selection { background:var(--selection); }
        #editor > :first-child { margin-top:0; }
        h1,h2,h3,h4,h5,h6 { position:relative; color:var(--heading); font-weight:600; line-height:1.4; margin:1.4em 0 .7em; }
        h1 { font-size:2.1em; padding-bottom:.3em; border-bottom:1px solid var(--line); }
        h2 { font-size:1.6em; padding-bottom:.25em; border-bottom:1px solid var(--line); }
        h3 { font-size:1.3em; } h4 { font-size:1.12em; } h5 { font-size:1em; } h6 { font-size:1em; color:var(--muted); }
        p { margin:.85em 0; }
        a { color:var(--accent); text-decoration:none; }
        a:hover { text-decoration:underline; }
        strong { font-weight:650; } del { color:var(--muted); }
        blockquote { margin:1em 0; padding:0 1em; border-left:4px solid var(--quote-line); color:var(--quote); }
        blockquote p { margin:.5em 0; }
        ul,ol { padding-left:1.7em; margin:.85em 0; } li { margin:.2em 0; } li > p { margin:0; }
        .task-list { list-style:none; padding-left:.35em; } .task-item { padding-left:0; }
        .task-list > li:not(.task-item) { list-style:disc; margin-left:1.35em; }
        input[type=checkbox] { appearance:none; width:14px; height:14px; margin:0 8px 0 0; border:1px solid #b8b8b2; border-radius:3px; background:var(--paper); vertical-align:-2px; cursor:default; position:relative; }
        input[type=checkbox]:checked { background:var(--accent); border-color:var(--accent); }
        input[type=checkbox]:checked::after { content:""; position:absolute; left:4px; top:1px; width:4px; height:8px; border:solid #fff; border-width:0 2px 2px 0; transform:rotate(45deg); }
        .task-item:has(input:checked) { color:var(--muted); }
        code { font-family:var(--mono); font-size:.88em; background:var(--inline); border:1px solid var(--code-line); padding:0 .25em; border-radius:3px; }
        pre { overflow:auto; margin:1em 0; padding:10px 40px 10px 14px; background:var(--code-bg); color:var(--ink); border:1px solid var(--code-line); border-radius:4px; line-height:1.55; white-space:pre-wrap; font-size:.9em; }
        pre code { padding:0; border:0; color:inherit; background:transparent; font-size:1em; }
        hr { height:2px; padding:0; border:0; background:var(--rule); margin:1.6em 0; }
        img { display:block; max-width:100%; height:auto; margin:1em auto; }
        .table-wrap { overflow:auto; margin:1em 0; }
        table { border-collapse:collapse; font-size:.95em; }
        th,td { padding:6px 13px; text-align:left; border:1px solid var(--quote-line); }
        th[align="center"],td[align="center"] { text-align:center; }
        th[align="right"],td[align="right"] { text-align:right; }
        th { font-weight:600; }
        tbody tr:nth-child(2n) { background:var(--zebra); }
        #editor:focus p:empty::after { content:"Type Markdown naturally…"; color:var(--muted); opacity:.5; }
        :root[data-language="zh"] #editor:focus p:empty::after { content:"自然地输入 Markdown…"; }
        /* Show the Markdown markers of the element under the caret, like a live preview. */
        .md-reveal::before, .md-reveal::after { color:var(--muted); font-family:var(--mono); font-weight:400; font-style:normal; font-size:.86em; opacity:.85; }
        strong.md-reveal::before, strong.md-reveal::after, b.md-reveal::before, b.md-reveal::after { content:"**"; }
        em.md-reveal::before, em.md-reveal::after, i.md-reveal::before, i.md-reveal::after { content:"*"; }
        del.md-reveal::before, del.md-reveal::after, s.md-reveal::before, s.md-reveal::after { content:"~~"; }
        code.md-reveal::before, code.md-reveal::after { content:"`"; }
        a.md-reveal::before { content:"["; } a.md-reveal::after { content:"](" attr(href) ")"; }
        h1.md-reveal::before, h2.md-reveal::before, h3.md-reveal::before, h4.md-reveal::before, h5.md-reveal::before, h6.md-reveal::before { position:absolute; right:100%; top:50%; transform:translateY(-50%); margin-right:12px; font-size:12px; letter-spacing:.5px; opacity:.7; white-space:nowrap; }
        h1.md-reveal::before { content:"H1"; } h2.md-reveal::before { content:"H2"; } h3.md-reveal::before { content:"H3"; }
        h4.md-reveal::before { content:"H4"; } h5.md-reveal::before { content:"H5"; } h6.md-reveal::before { content:"H6"; }
        /* Outline: plain text in the page margin, fixed while the document scrolls. */
        #outline { position:fixed; top:36px; right:16px; z-index:20; width:204px; max-height:calc(100vh - 72px); display:flex; flex-direction:column; box-sizing:border-box; font-size:12.5px; line-height:1.45; color:var(--muted); user-select:none; -webkit-user-select:none; }
        #outline[hidden], body.source-mode #outline, body.pdf-export #outline { display:none !important; }
        #outline-header { display:flex; align-items:center; justify-content:space-between; padding:0 0 6px 6px; font-size:11px; color:var(--muted); }
        #outline-close { width:20px; height:20px; padding:0; border:0; background:transparent; color:var(--muted); font-size:14px; line-height:20px; cursor:default; opacity:.55; }
        #outline-close:hover { color:var(--ink); opacity:1; }
        #outline-list { overflow:auto; line-height:1.75; }
        #outline-list::-webkit-scrollbar { display:none; }
        #outline-list a { display:block; padding:3px 6px; color:var(--quote); text-decoration:none; white-space:nowrap; overflow:hidden; text-overflow:ellipsis; cursor:default; }
        #outline-list a:hover { color:var(--ink); }
        #outline-list a.current { color:var(--accent); }
        #outline-list a[data-level="2"] { padding-left:18px; } #outline-list a[data-level="3"] { padding-left:30px; }
        #outline-list a[data-level="4"] { padding-left:42px; } #outline-list a[data-level="5"] { padding-left:54px; } #outline-list a[data-level="6"] { padding-left:66px; }
        #outline-empty { padding:3px 6px; }
        /* Keep the page clear of the outline when the window is too narrow for both. */
        body.outline-open { padding-right:clamp(0px, calc(1300px - 100vw), 220px); }
        body.source-mode, body.pdf-export { padding-right:0 !important; }
        @media(max-width:620px) { #outline { display:none; } body.outline-open { padding-right:0; } }
        /* Controls for code blocks and tables. They live outside the document, so they are never saved. */
        #block-tools { position:absolute; top:0; left:0; width:0; height:0; z-index:10; user-select:none; -webkit-user-select:none; }
        body.source-mode #block-tools, body.pdf-export #block-tools { display:none !important; }
        #block-tools button { position:absolute; box-sizing:border-box; display:flex; align-items:center; justify-content:center; margin:0; padding:0; border:0; border-radius:4px; background:transparent; color:var(--muted); font:12px/1 -apple-system,sans-serif; cursor:default; }
        #block-tools button[hidden] { display:none; }
        .code-tools { position:absolute; display:flex; align-items:center; gap:2px; transform:translateX(-100%); }
        #block-tools .code-tools button { position:static; flex:none; }
        .code-language { height:22px; margin:0; padding:0 7px; border:0; border-radius:4px; outline:none; background:var(--code-bg); color:var(--muted); font:11px/22px -apple-system,sans-serif; text-align-last:right; -webkit-appearance:none; appearance:none; opacity:0; cursor:default; }
        .code-tools.active .code-language, .code-language:focus-visible { opacity:1; }
        .code-language:hover { color:var(--ink); background:var(--line); }
        ::highlight(code-comment) { color:#7b7f78; }
        ::highlight(code-string) { color:#2f7d32; }
        ::highlight(code-number) { color:#b25000; }
        ::highlight(code-keyword) { color:#9333a8; }
        ::highlight(code-type) { color:#0b7285; }
        ::highlight(code-function) { color:#2b62b8; }
        ::highlight(code-property) { color:#a0431d; }
        ::highlight(code-deleted) { color:#c0392b; }
        .copy-code { width:26px; height:26px; opacity:.7; }
        .copy-code:hover { opacity:1; color:var(--ink); background:var(--line) !important; }
        .copy-code.copied { opacity:1; color:var(--accent); }
        .table-tool { background:var(--inline) !important; opacity:.85; }
        .table-tool:hover, .table-tool.open { opacity:1; color:#fff !important; background:var(--accent) !important; }
        #table-target { position:absolute; box-sizing:border-box; border:2px solid var(--accent); border-radius:2px; pointer-events:none; }
        #table-target[hidden] { display:none; }
        /* Format menu opened by typing "/" at the start of a line. */
        #slash-menu, #table-menu { position:fixed; z-index:30; width:248px; max-height:316px; overflow:auto; box-sizing:border-box; padding:5px; background:var(--paper); border:1px solid var(--line); border-radius:9px; box-shadow:0 8px 26px rgba(0,0,0,.12); font-size:13px; line-height:1.4; color:var(--ink); user-select:none; -webkit-user-select:none; }
        #slash-menu[hidden], #table-menu[hidden], body.pdf-export #slash-menu, body.pdf-export #table-menu { display:none !important; }
        #table-menu { width:190px; }
        #table-menu button { display:block; width:100%; padding:5px 9px; border:0; border-radius:5px; background:transparent; color:var(--ink); font:inherit; text-align:left; cursor:default; }
        #table-menu button:hover, #table-menu button:focus-visible { background:var(--inline); outline:none; }
        #table-menu button.danger { color:#c0392b; }
        #table-menu button[aria-checked="true"]::after { content:"✓"; float:right; color:var(--accent); }
        #table-menu hr { height:1px; margin:5px 4px; background:var(--line); }
        .slash-item { display:flex; align-items:center; justify-content:space-between; gap:12px; padding:5px 9px; border-radius:5px; cursor:default; }
        .slash-item.selected { background:var(--inline); }
        .slash-item span:last-child { color:var(--muted); font-family:var(--mono); font-size:11px; }
        @media print {
          @page { size:A4 portrait; margin:0; }
          * { -webkit-print-color-adjust:exact; print-color-adjust:exact; }
          html,body { min-height:0; }
          #editor { max-width:none; min-height:0; padding:0; font-size:11pt; line-height:1.6; }
          #editor:empty::before, #editor:focus p:empty::after, .md-reveal::before, .md-reveal::after { content:none !important; }
          #outline, #slash-menu, #table-menu, #block-tools { display:none !important; } body { padding-right:0 !important; }
          h1,h2,h3,h4,h5,h6 { break-after:avoid-page; }
          pre,blockquote,.table-wrap,img { break-inside:avoid-page; }
        }
        @media(max-width:680px){ #editor,#source{ padding:22px 24px 40vh; } }
      </style>
    </head>
    <body>
      <main id="editor" contenteditable="true" spellcheck="true" role="textbox" aria-multiline="true"></main>
      <textarea id="source" hidden spellcheck="false" aria-label="Markdown source"></textarea>
      <nav id="outline" aria-label="Outline">
        <div id="outline-header"><span id="outline-title">Outline</span><button id="outline-close" type="button" title="Close Outline" aria-label="Close Outline">×</button></div>
        <div id="outline-list"></div>
      </nav>
      <div id="slash-menu" role="listbox" hidden></div>
      <div id="block-tools"></div>
      <div id="table-menu" role="menu" hidden></div>
      <script>
        const editor = document.getElementById('editor');
        const sourceEditor = document.getElementById('source');
        let sourceMode = false;
        let richTextEdited = false;
        let applyingNative = false;
        let lastMarkdown = '';
        let inputTimer = null;
        let composing = false;
        let lastReportedHeadingLevel = null;
        let typewriterMode = false;
        const maximumImportedImageBytes = 25 * 1024 * 1024;
        let pendingImageRange = null;

        function markvSetPresentation(theme, focus, typewriter, language, fontSize) {
          document.documentElement.dataset.theme = theme;
          document.documentElement.dataset.language = language || 'en';
          document.documentElement.style.setProperty('--editor-font-size', `${Math.min(30, Math.max(12, Number(fontSize) || 17))}px`);
          document.body.classList.toggle('focus-mode', !!focus);
          typewriterMode = !!typewriter;
          if (sourceMode) resizeSourceEditor();
          updateActiveBlock(false);
        }

        function markvSetContent(html, markdown, theme, focus, typewriter, language, fontSize, editingSource=false, focusOnModeChange=false) {
          applyingNative = true;
          closeSlashMenu();
          hideTableTools();
          tableUndo = [];
          clearTimeout(inputTimer);
          pendingImageRange = null;
          markvSetPresentation(theme, focus, typewriter, language, fontSize);
          editor.innerHTML = html || '<p><br></p>';
          sourceMode = !!editingSource;
          sourceEditor.value = markdown;
          sourceEditor.hidden = !sourceMode;
          editor.hidden = sourceMode;
          document.body.classList.toggle('source-mode', sourceMode);
          richTextEdited = false;
          resizeSourceEditor();
          lastReportedHeadingLevel = null;
          reportHeadingLevel(0);
          document.execCommand('defaultParagraphSeparator', false, 'p');
          document.execCommand('styleWithCSS', false, false);
          lastMarkdown = markdown;
          decorateDocument();
          applyingNative = false;
          if (focusOnModeChange) (sourceMode ? sourceEditor : editor).focus();
        }

        function resizeSourceEditor() {
          sourceEditor.style.height = 'auto';
          sourceEditor.style.height = `${sourceEditor.scrollHeight}px`;
        }

        sourceEditor.addEventListener('input', () => {
          resizeSourceEditor();
          lastMarkdown = sourceEditor.value;
          window.webkit.messageHandlers.editorEditingBegan.postMessage(true);
          window.webkit.messageHandlers.editorChanged.postMessage(lastMarkdown);
        });

        function markvSetRenderedHTML(html) {
          editor.innerHTML = html || '<p><br></p>';
          decorateDocument();
        }
        window.markvSetRenderedHTML = markvSetRenderedHTML;

        function decorateDocument() {
          editor.querySelectorAll('input[type=checkbox]').forEach(box => box.setAttribute('contenteditable','false'));
          refreshHeadingIDs();
          renderOutline();
          updateActiveBlock(false);
        }

        const outlinePanel = document.getElementById('outline');
        const outlineList = document.getElementById('outline-list');

        function markvSetOutlineVisible(visible) {
          outlinePanel.hidden = !visible;
          document.body.classList.toggle('outline-open', !!visible);
        }

        function renderOutline() {
          const zh = document.documentElement.dataset.language === 'zh';
          document.getElementById('outline-title').textContent = zh ? '大纲' : 'Outline';
          const close = document.getElementById('outline-close');
          close.title = zh ? '关闭大纲' : 'Close Outline';
          close.setAttribute('aria-label', close.title);
          const headings = Array.from(editor.querySelectorAll('h1,h2,h3,h4,h5,h6'))
            .filter(heading => heading.textContent.trim());
          outlineList.replaceChildren(...headings.map(heading => {
            const link = document.createElement('a');
            link.textContent = heading.textContent.replace(/\u200B/g, '').trim();
            link.title = link.textContent;
            link.dataset.level = heading.tagName.slice(1);
            link.dataset.target = heading.id;
            return link;
          }));
          if (!headings.length) {
            const empty = document.createElement('div');
            empty.id = 'outline-empty';
            empty.textContent = zh ? '添加标题后将在这里生成大纲。' : 'Add headings to build an outline.';
            outlineList.append(empty);
          }
          highlightOutline();
        }

        function highlightOutline() {
          const links = Array.from(outlineList.querySelectorAll('a'));
          let current = null;
          links.forEach(link => {
            const heading = document.getElementById(link.dataset.target);
            if (heading && heading.getBoundingClientRect().top <= 80) current = link;
          });
          if (!current) current = links[0] || null;
          links.forEach(link => link.classList.toggle('current', link === current));
        }

        outlineList.addEventListener('mousedown', event => event.preventDefault());
        outlineList.addEventListener('click', event => {
          const link = event.target.closest('a');
          if (!link) return;
          document.getElementById(link.dataset.target)?.scrollIntoView({behavior:'smooth', block:'start'});
        });
        document.getElementById('outline-close').addEventListener('mousedown', event => event.preventDefault());
        document.getElementById('outline-close').addEventListener('click', () => {
          markvSetOutlineVisible(false);
          window.webkit.messageHandlers.outlineVisibility?.postMessage(false);
        });
        window.addEventListener('scroll', highlightOutline, {passive:true});

        function normalizeEditorTypography() {
          // WebKit preserves a deleted block's computed font in inline spans.
          // Keep the DOM and selection intact; semantic elements own all typography.
          editor.querySelectorAll('[style],font').forEach(node => {
            node.removeAttribute('style');
            if (node.tagName === 'FONT') {
              ['face','size','color'].forEach(attribute => node.removeAttribute(attribute));
            }
          });
        }

        function cleanPastedHTML(html) {
          const source = document.createElement('template');
          source.innerHTML = html;
          const allowed = new Set(['P','DIV','H1','H2','H3','H4','H5','H6','STRONG','B','EM','I',
            'S','DEL','STRIKE','CODE','PRE','BLOCKQUOTE','UL','OL','LI','A','IMG','BR','HR',
            'TABLE','THEAD','TBODY','TR','TH','TD','INPUT']);
          function clean(node) {
            if (node.nodeType === Node.TEXT_NODE) return document.createTextNode(node.nodeValue);
            const fragment = document.createDocumentFragment();
            if (node.nodeType !== Node.ELEMENT_NODE) return fragment;
            if (['SCRIPT','STYLE','META','LINK','IFRAME','OBJECT'].includes(node.tagName)) return fragment;
            let children = document.createDocumentFragment();
            node.childNodes.forEach(child => children.appendChild(clean(child)));
            // Word, web pages and the macOS clipboard often encode emphasis as CSS.
            const weight = node.style.fontWeight;
            if (!['B','STRONG'].includes(node.tagName) && (weight === 'bold' || Number(weight) >= 600)) {
              const bold = document.createElement('strong'); bold.appendChild(children); children = bold;
            }
            if (!['I','EM'].includes(node.tagName) && node.style.fontStyle === 'italic') {
              const italic = document.createElement('em'); italic.appendChild(children); children = italic;
            }
            if (!['S','DEL','STRIKE'].includes(node.tagName) && node.style.textDecoration.includes('line-through')) {
              const strike = document.createElement('del'); strike.appendChild(children); children = strike;
            }
            if (!allowed.has(node.tagName)) return children;
            const result = document.createElement(node.tagName.toLowerCase());
            const attributes = {A:['href'], IMG:['src','alt','data-markv-src'], OL:['start'], CODE:['class'], TH:['align'], TD:['align']};
            (attributes[node.tagName] || []).forEach(attribute => {
              const value = node.getAttribute(attribute);
              if (value !== null) result.setAttribute(attribute, value);
            });
            if (node.tagName === 'INPUT') {
              if (node.type !== 'checkbox') return fragment;
              result.type = 'checkbox'; result.checked = node.checked;
              if (node.checked) result.setAttribute('checked', '');
              result.setAttribute('contenteditable', 'false');
            }
            if (node.tagName === 'UL' && node.querySelector('input[type=checkbox]')) result.className = 'task-list';
            if (node.tagName === 'LI' && node.querySelector('input[type=checkbox]')) result.className = 'task-item';
            if (node.tagName === 'DIV' && node.classList.contains('table-wrap')) result.className = 'table-wrap';
            result.appendChild(children);
            return result;
          }
          const output = document.createElement('div');
          source.content.childNodes.forEach(node => output.appendChild(clean(node)));
          return output.innerHTML;
        }

        function refreshHeadingIDs() {
          const used = {};
          editor.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(heading => {
            let base = slug(heading.textContent);
            let count = used[base] || 0;
            used[base] = count + 1;
            heading.id = count ? `${base}-${count}` : base;
          });
        }

        function slug(text) {
          const value = text.toLowerCase().trim().replace(/[^\p{L}\p{N}]+/gu,'-').replace(/^-+|-+$/g,'');
          return value || 'section';
        }

        function activeTopBlock() {
          const selection = window.getSelection();
          if (!selection || !selection.anchorNode) return null;
          let node = selection.anchorNode.nodeType === Node.ELEMENT_NODE ? selection.anchorNode : selection.anchorNode.parentElement;
          while (node && node.parentElement !== editor) node = node.parentElement;
          return node && node.parentElement === editor ? node : null;
        }

        let revealedNodes = [];
        function updateRevealedSyntax() {
          revealedNodes.forEach(node => {
            node.classList.remove('md-reveal');
            if (!node.classList.length) node.removeAttribute('class');
          });
          revealedNodes = [];
          if (sourceMode) return;
          const focus = window.getSelection()?.focusNode;
          if (!focus || !editor.contains(focus)) return;
          let node = focus.nodeType === Node.ELEMENT_NODE ? focus : focus.parentElement;
          while (node && node !== editor) {
            const inlineCode = node.tagName === 'CODE' && node.parentElement?.tagName !== 'PRE';
            if (inlineCode || /^(STRONG|B|EM|I|DEL|S|A|H[1-6])$/.test(node.tagName)) {
              node.classList.add('md-reveal');
              revealedNodes.push(node);
            }
            node = node.parentElement;
          }
        }

        function updateActiveBlock(scroll) {
          updateRevealedSyntax();
          updateActiveHeading();
          editor.querySelectorAll(':scope > .active-block').forEach(node => node.classList.remove('active-block'));
          const block = activeTopBlock();
          if (!block) return;
          block.classList.add('active-block');
          if ((scroll || typewriterMode) && document.activeElement === editor) {
            block.scrollIntoView({block:'center', behavior:scroll ? 'smooth' : 'auto'});
          }
        }

        function reportHeadingLevel(level) {
          if (level === lastReportedHeadingLevel) return;
          lastReportedHeadingLevel = level;
          window.webkit.messageHandlers.editorHeadingChanged?.postMessage(level);
        }

        function updateActiveHeading() {
          if (sourceMode) return;
          const selection = window.getSelection();
          const focus = selection?.focusNode;
          // Preserve the current label while a native toolbar menu has focus.
          if (!focus || !editor.contains(focus)) return;
          const element = focus.nodeType === Node.ELEMENT_NODE ? focus : focus.parentElement;
          const heading = element?.closest('h1,h2,h3,h4,h5,h6');
          reportHeadingLevel(heading && editor.contains(heading) ? Number(heading.tagName[1]) : 0);
        }

        function scheduleChange(immediate=false, edited=true) {
          if (applyingNative || sourceMode) return;
          if (edited) richTextEdited = true;
          window.webkit.messageHandlers.editorEditingBegan.postMessage(true);
          clearTimeout(inputTimer);
          const send = () => {
            if (composing) return;
            normalizeEditorTypography();
            decorateDocument();
            const markdown = richTextEdited ? toMarkdown() : lastMarkdown;
            richTextEdited = false;
            lastMarkdown = markdown;
            window.webkit.messageHandlers.editorChanged.postMessage(markdown);
          };
          if (immediate) send(); else inputTimer = setTimeout(send, 140);
        }

        function rememberImageInsertionPoint(range=null) {
          const selection = window.getSelection();
          const source = range || (selection && selection.rangeCount ? selection.getRangeAt(0) : null);
          pendingImageRange = source ? source.cloneRange() : null;
        }

        function caretRangeAtPoint(x, y) {
          if (document.caretRangeFromPoint) return document.caretRangeFromPoint(x, y);
          const position = document.caretPositionFromPoint?.(x, y);
          if (!position) return null;
          const range = document.createRange();
          range.setStart(position.offsetNode, position.offset);
          range.collapse(true);
          return range;
        }

        function transferImageFile(file) {
          if (!file || !String(file.type || '').startsWith('image/')) return false;
          if (file.size > maximumImportedImageBytes) {
            window.webkit.messageHandlers.imageImported.postMessage({error:'tooLarge'});
            return true;
          }
          const reader = new FileReader();
          reader.onload = () => {
            const result = String(reader.result || '');
            const comma = result.indexOf(',');
            if (comma < 0) return;
            window.webkit.messageHandlers.imageImported.postMessage({
              base64: result.slice(comma + 1),
              mimeType: file.type || '',
              name: file.name || ''
            });
          };
          reader.readAsDataURL(file);
          return true;
        }

        // MARK: "/" format menu

        // [id, English, Chinese, Markdown hint, search keywords]
        const slashItems = [
          ['h1', 'Heading 1', '一级标题', '#', 'h1 title'],
          ['h2', 'Heading 2', '二级标题', '##', 'h2 subtitle'],
          ['h3', 'Heading 3', '三级标题', '###', 'h3'],
          ['h4', 'Heading 4', '四级标题', '####', 'h4'],
          ['h5', 'Heading 5', '五级标题', '#####', 'h5'],
          ['h6', 'Heading 6', '六级标题', '######', 'h6'],
          ['bullet', 'Bullet List', '无序列表', '-', 'ul unordered list'],
          ['number', 'Numbered List', '有序列表', '1.', 'ol ordered list'],
          ['task', 'Task List', '任务列表', '- [ ]', 'todo checkbox list'],
          ['quote', 'Quote', '引用', '>', 'blockquote'],
          ['code', 'Code Block', '代码块', '```', 'pre fence'],
          ['table', 'Table', '表格', '| |', 'grid'],
          ['rule', 'Divider', '分隔线', '---', 'hr horizontal rule line'],
          ['link', 'Link', '链接', '[ ]( )', 'url'],
          ['image', 'Image', '图片', '![ ]( )', 'img picture photo'],
        ];
        const slashMenu = document.getElementById('slash-menu');
        let slashBlock = null;
        let slashMatches = [];
        let slashIndex = 0;

        // The text typed after "/" up to the caret, or null when this is not a slash command.
        function slashQuery(block) {
          const selection = window.getSelection();
          if (!block.isConnected || !selection?.isCollapsed || !block.contains(selection.anchorNode)) return null;
          const before = block.textContent.slice(0, caretOffsetIn(block)).replace(/\u200B/g, '');
          const match = before.match(/^[\/／]([^\s\/／]*)$/);
          return match ? match[1].toLowerCase() : null;
        }

        function updateSlashMenu(event) {
          if (!slashBlock) {
            if (event?.inputType !== 'insertText' || !/^[\/／]$/.test(event.data || '')) return;
            const block = activeTopBlock();
            if (!block || !['P','DIV'].includes(block.tagName)) return;
            if (block.querySelector('table,ul,ol,pre,blockquote,hr')) return;
            if (slashQuery(block) !== '') return;
            slashBlock = block;
          }
          const query = slashQuery(slashBlock);
          if (query === null) { closeSlashMenu(); return; }
          const score = ([, english, chinese, , keywords]) => {
            const words = `${english} ${keywords}`.toLowerCase().split(' ');
            if (words.some(word => word.startsWith(query)) || chinese.startsWith(query)) return 0;
            return english.toLowerCase().replace(/ /g, '').includes(query) || chinese.includes(query) ? 1 : 2;
          };
          slashMatches = [0, 1].flatMap(rank => slashItems.filter(item => score(item) === rank));
          slashIndex = 0;
          renderSlashMenu();
        }

        function renderSlashMenu() {
          slashMenu.setAttribute('aria-label', markvText('Insert format', '插入格式'));
          slashMenu.replaceChildren(...slashMatches.map(([id, english, chinese, hint]) => {
            const row = document.createElement('div');
            row.className = 'slash-item';
            row.id = `slash-${id}`;
            row.setAttribute('role', 'option');
            for (const text of [markvText(english, chinese), hint]) {
              const span = document.createElement('span');
              span.textContent = text;
              row.append(span);
            }
            return row;
          }));
          // With no match the text is just text; keep tracking so Backspace brings the menu back.
          slashMenu.hidden = !slashMatches.length;
          slashMenu.scrollTop = 0;
          selectSlashItem(0);
          positionSlashMenu();
        }

        function selectSlashItem(index, scroll=true) {
          slashIndex = index;
          Array.from(slashMenu.children).forEach((row, position) => {
            row.classList.toggle('selected', position === index);
            row.setAttribute('aria-selected', String(position === index));
            if (position !== index) return;
            editor.setAttribute('aria-activedescendant', row.id);
            if (!scroll) return;
            if (row.offsetTop < slashMenu.scrollTop) slashMenu.scrollTop = row.offsetTop - 5;
            const bottom = row.offsetTop + row.offsetHeight + 5;
            if (bottom > slashMenu.scrollTop + slashMenu.clientHeight) slashMenu.scrollTop = bottom - slashMenu.clientHeight;
          });
        }

        function positionSlashMenu() {
          if (!slashBlock || slashMenu.hidden) return;
          const range = document.createRange();
          range.selectNodeContents(slashBlock);
          const line = range.getClientRects()[0] || slashBlock.getBoundingClientRect();
          const height = slashMenu.offsetHeight;
          const below = line.bottom + 6;
          const top = below + height > window.innerHeight - 8 ? line.top - height - 6 : below;
          slashMenu.style.top = `${Math.max(8, top)}px`;
          slashMenu.style.left = `${Math.max(8, Math.min(line.left, window.innerWidth - slashMenu.offsetWidth - 8))}px`;
        }

        function closeSlashMenu() {
          slashBlock = null;
          slashMatches = [];
          slashMenu.hidden = true;
          editor.removeAttribute('aria-activedescendant');
        }

        function handleSlashKey(event) {
          if (!slashBlock || slashMenu.hidden || event.metaKey || event.ctrlKey || event.altKey) return false;
          const count = slashMatches.length;
          switch (event.key) {
            case 'ArrowDown': selectSlashItem((slashIndex + 1) % count); break;
            case 'ArrowUp': selectSlashItem((slashIndex + count - 1) % count); break;
            case 'Enter': case 'Tab': chooseSlashItem(slashIndex); break;
            case 'Escape': closeSlashMenu(); break;
            default: return false;
          }
          event.preventDefault();
          return true;
        }

        function chooseSlashItem(index) {
          const item = slashMatches[index];
          const block = slashBlock;
          if (!item || !block || slashQuery(block) === null) { closeSlashMenu(); return; }
          closeSlashMenu();
          // Remove "/query" and keep whatever already followed it on the line.
          const selection = window.getSelection();
          const range = document.createRange();
          range.selectNodeContents(block);
          range.setEnd(selection.anchorNode, selection.anchorOffset);
          range.deleteContents();
          applySlashFormat(item[0], block);
          scheduleChange(true);
        }

        function applySlashFormat(id, block) {
          const empty = !block.textContent.replace(/[\s\u200B]/g, '') && !block.querySelector('img');
          if (empty) block.innerHTML = '<br>';
          if (id === 'link' || id === 'image') {
            placeCaretAtStart(block);
            markvCommandForSlash(id);
            return;
          }
          const cells = tag => `<tr>${`<${tag}><br></${tag}>`.repeat(3)}</tr>`;
          const templates = {
            bullet: ['<ul><li></li></ul>', 'li'],
            number: ['<ol><li></li></ol>', 'li'],
            task: ['<ul class="task-list"><li class="task-item"><input type="checkbox" contenteditable="false"> </li></ul>', 'li'],
            quote: ['<blockquote><p></p></blockquote>', 'p'],
            code: ['<pre><code></code></pre>', 'code'],
            table: [`<div class="table-wrap"><table><thead>${cells('th')}</thead><tbody>${cells('td')}${cells('td')}</tbody></table></div>`, null],
            rule: ['<hr>', null],
          };
          const [html, selector] = templates[id] || [`<${id}></${id}>`, id];
          const template = document.createElement('template');
          template.innerHTML = html;
          const root = template.content.firstElementChild;
          if (!selector) {
            // Tables and dividers go above the line, which stays as the next paragraph.
            block.before(root);
            placeCaretAtStart(root.querySelector('th') || block);
            return;
          }
          const target = root.matches(selector) ? root : root.querySelector(selector);
          if (id === 'code') target.textContent = empty ? '' : block.textContent;
          else if (!empty) target.append(...block.childNodes);
          if (empty) target.append(id === 'task' ? document.createTextNode('\u200B') : document.createElement('br'));
          block.replaceWith(root);
          if (id === 'code' && !root.nextElementSibling) {
            const paragraph = document.createElement('p');
            paragraph.innerHTML = '<br>';
            root.after(paragraph);
          }
          if (id === 'task' && empty) placeCaretAtEnd(target);
          else placeCaretAtStart(target);
        }

        function markvCommandForSlash(id) {
          if (id === 'image') { window.markvCommand('image', ''); return; }
          const url = window.prompt(markvText('Insert link','插入链接'), 'https://');
          if (url) document.execCommand('insertHTML', false, `<a href="${escapeHTML(url)}">${escapeHTML(url)}</a>`);
        }

        function placeCaretAtStart(element) {
          const range = document.createRange();
          const box = element.querySelector(':scope > input[type=checkbox]');
          if (box) range.setStartAfter(box); else range.setStart(element, 0);
          range.collapse(true);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
          editor.focus();
        }

        // Keep the caret in the document while using the mouse.
        slashMenu.addEventListener('mousedown', event => event.preventDefault());
        slashMenu.addEventListener('mousemove', event => {
          const index = Array.from(slashMenu.children).indexOf(event.target.closest('.slash-item'));
          if (index >= 0 && index !== slashIndex) selectSlashItem(index, false);
        });
        slashMenu.addEventListener('click', event => {
          const index = Array.from(slashMenu.children).indexOf(event.target.closest('.slash-item'));
          if (index >= 0) chooseSlashItem(index);
        });

        // MARK: Code colors

        // Colors are painted with the CSS Custom Highlight API, so the document itself
        // is never changed and the caret, saving and copying are unaffected.
        const codeTokenKinds = ['comment', 'string', 'number', 'keyword', 'type', 'function', 'property', 'deleted'];
        const codeHighlights = window.Highlight && window.CSS?.highlights
          ? Object.fromEntries(codeTokenKinds.map(kind => [kind, new Highlight()])) : null;
        if (codeHighlights) codeTokenKinds.forEach(kind => CSS.highlights.set(`code-${kind}`, codeHighlights[kind]));
        let codeHighlightEnabled = true;
        let highlightedBlocks = new Map();

        const codeLanguages = (() => {
          const words = text => new Set(text.split(' '));
          const slash = String.raw`\/\/[^\n]*|\/\*[\s\S]*?(?:\*\/|$)`;
          const hash = String.raw`(?<!\S)#[^\n]*`;
          const double = String.raw`"(?:\\[\s\S]|[^"\\\n])*"?`;
          const single = String.raw`'(?:\\[\s\S]|[^'\\\n])*'?`;
          const triple = String.raw`"""[\s\S]*?(?:"""|$)|'''[\s\S]*?(?:'''|$)`;
          const backtick = '`(?:\\\\[\\s\\S]|[^`\\\\])*`?';
          const number = String.raw`(?<![\p{L}\p{N}_$])(?:0[xXbBoO][\da-fA-F_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+\-]?\d+)?)[\p{L}%]*`;
          const code = (names, keywords, {comment=slash, string=`${double}|${single}`, directive='', ignoreCase=false}={}) => ({
            names:names.split(' '), keywords:words(keywords), ignoreCase,
            pattern:new RegExp(`(?<comment>${comment})|(?<string>${string})|(?<number>${number})|${directive ? `(?<keyword>${directive})|` : ''}(?<word>[@$]?[\\p{L}_][\\p{L}\\p{N}_$]*)`, 'gmu'),
          });
          const custom = (names, pattern) => ({names:names.split(' '), keywords:new Set(), pattern});
          const cWords = 'auto break case char const continue default do double else enum extern float for goto if inline int long register return short signed sizeof static struct switch typedef union unsigned void volatile while bool';
          const jsWords = 'async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch this throw try typeof var void while with yield';
          return [
            code('javascript js jsx mjs', jsWords, {string:`${double}|${single}|${backtick}`}),
            code('typescript ts tsx', `${jsWords} abstract any as boolean declare enum implements interface is keyof namespace never number private protected public readonly string type unknown`, {string:`${double}|${single}|${backtick}`}),
            code('swift', 'actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough fileprivate final for func get guard if import in indirect init inout internal is lazy let mutating nonisolated open operator override private protocol public repeat rethrows return self Self set some static struct subscript super switch throw throws try typealias unowned var weak where while', {string:`${triple}|${double}`}),
            code('python py', 'and as assert async await break class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self try while with yield', {comment:hash, string:`${triple}|${double}|${single}`}),
            code('java', 'abstract assert boolean break byte case catch char class const continue default do double else enum extends final finally float for if implements import instanceof int interface long native new package private protected public record return short static super switch synchronized this throw throws transient try var void volatile while'),
            code('kotlin kt', 'abstract as break by catch class companion constructor continue data do else enum false finally for fun if import in init inline interface internal is lateinit object open out override package private protected public return sealed suspend super this throw try typealias val var when where while', {string:`${triple}|${double}|${single}`}),
            code('c h', cWords, {directive:String.raw`^[ \t]*#[ \t]*[a-z]+`}),
            code('cpp c++ cc hpp objc objective-c', `${cWords} catch class concept constexpr delete explicit final friend mutable namespace new noexcept operator override private protected public requires template this throw try typename using virtual`, {directive:String.raw`^[ \t]*#[ \t]*[a-z]+`}),
            code('csharp cs c#', 'abstract as async await base bool break byte case catch char class const continue decimal default delegate do double else enum event explicit extern finally fixed float for foreach get if implicit in int interface internal is lock long namespace new object operator out override params private protected public readonly record ref return sealed set short static string struct switch this throw try typeof using var virtual void while yield'),
            code('go golang', 'break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var string int int64 bool byte error float64', {string:`${double}|${single}|${backtick}`}),
            code('rust rs', 'as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while', {string:String.raw`${double}|'(?:\\[^\n]|[^'\\\n])'`}),
            code('php', 'abstract array as break case catch class const continue default do echo else elseif extends final finally fn for foreach function if implements interface match namespace new private protected public require return static switch this throw trait try use var while', {comment:`${slash}|${hash}`}),
            code('ruby rb', 'alias and begin break case class def defined do else elsif end ensure for if in module next not or private protected public raise require rescue return self super then unless until when while yield', {comment:hash}),
            code('shell bash sh zsh console', 'alias case cd do done echo elif else esac eval exec exit export fi for function if in local read return set shift source sudo then unset until while', {comment:hash}),
            code('sql', 'add all alter and as asc begin between by case column commit constraint create cross database default delete desc distinct drop else end exists foreign from full group having if in index inner insert into is join key left like limit not null offset on or order outer primary references right rollback select set table then transaction union unique update values view when where with int integer varchar text boolean date timestamp', {comment:String.raw`--[^\n]*|\/\*[\s\S]*?(?:\*\/|$)`, ignoreCase:true}),
            custom('json jsonc', new RegExp(String.raw`(?<comment>\/\/[^\n]*|\/\*[\s\S]*?(?:\*\/|$))|(?<property>"(?:\\[\s\S]|[^"\\\n])*"(?=\s*:))|(?<string>${double})|(?<number>-?${number})|(?<word>[a-z]+)`, 'gmu')),
            custom('yaml yml toml ini', new RegExp(String.raw`(?<comment>${hash})|(?<keyword>^\[+[^\]\n]*\]+)|(?<property>^[ \t\-]*[\p{L}\p{N}_.\-]+(?=\s*(?::(?:\s|$)|=)))|(?<string>${double}|${single})|(?<number>${number})|(?<word>[\p{L}_][\p{L}\p{N}_]*)`, 'gmu')),
            custom('html xml svg vue', /(?<comment><!--[\s\S]*?(?:-->|$))|(?<keyword><[\/!?]?[\p{L}][\p{L}\p{N}:\-]*|[\/?]?>)|(?<property>[\p{L}@:][\p{L}\p{N}:.\-]*(?==["']))|(?<string>(?<==)"[^"]*"?|(?<==)'[^']*'?)/gmu),
            custom('css scss less', new RegExp(String.raw`(?<comment>${slash})|(?<string>${double}|${single})|(?<keyword>@[\p{L}\-]+|![a-z]+)|(?<property>(?<=[{;]\s*)[\p{L}\-]+(?=\s*:)|^[ \t]+[\p{L}\-]+(?=\s*:))|(?<number>(?<=[:\s,(][^{};\n]*)#[\da-fA-F]{3,8}\b(?=[^{}\n]*[;}])|${number})|(?<type>[.#][\p{L}_][\p{L}\p{N}_\-]*)|(?<function>[\p{L}\-]+(?=\())`, 'gmu')),
            custom('diff patch', /(?<function>^(?:@@|diff |index |\+\+\+|---)[^\n]*)|(?<string>^\+[^\n]*)|(?<deleted>^-[^\n]*)/gmu),
          ];
        })();
        const codeLiterals = new Set('true false null nil undefined None True False NaN yes no'.split(' '));

        function codeTokens(text, language) {
          const name = language.trim().split(/\s/)[0].toLowerCase();
          const rules = codeLanguages.find(item => item.names.includes(name));
          if (!rules || text.length > 100000) return [];
          const tokens = [];
          for (const match of text.matchAll(rules.pattern)) {
            let kind = Object.keys(match.groups).find(key => match.groups[key] !== undefined);
            if (kind === 'word') {
              const word = match[0];
              if (rules.keywords.has(rules.ignoreCase ? word.toLowerCase() : word)) kind = 'keyword';
              else if (codeLiterals.has(word)) kind = 'number';
              else if (word[0] === '@') kind = 'keyword';
              else if (/^\s*\(/.test(text.slice(match.index + word.length, match.index + word.length + 4))) kind = 'function';
              else if (/^\p{Lu}/u.test(word)) kind = 'type';
              else continue;
            }
            if (match[0]) tokens.push({kind, start:match.index, end:match.index + match[0].length});
          }
          return tokens;
        }

        function highlightCode() {
          if (!codeHighlights) return;
          const current = new Map();
          const blocks = codeHighlightEnabled ? editor.querySelectorAll('pre > code') : [];
          for (const code of blocks) {
            const nodes = [];
            let text = '';
            const walker = document.createTreeWalker(code, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT);
            while (walker.nextNode()) {
              const node = walker.currentNode;
              if (node.nodeType === Node.TEXT_NODE) { nodes.push({node, start:text.length}); text += node.nodeValue; }
              else if (node.tagName === 'BR') text += '\n';
            }
            const old = highlightedBlocks.get(code);
            if (old && old.text === text && old.language === code.className && old.nodes.length === nodes.length
                && old.nodes.every((item, index) => item.node === nodes[index].node)) {
              current.set(code, old);
              continue;
            }
            const ranges = [];
            let first = 0;
            for (const token of codeTokens(text, code.className.replace(/^language-/, ''))) {
              while (first < nodes.length && nodes[first].start + nodes[first].node.length <= token.start) first++;
              for (let index = first; index < nodes.length && nodes[index].start < token.end; index++) {
                const {node, start} = nodes[index];
                const from = Math.max(0, token.start - start);
                const to = Math.min(node.length, token.end - start);
                if (from < to) ranges.push([token.kind, new StaticRange({startContainer:node, startOffset:from, endContainer:node, endOffset:to})]);
              }
            }
            current.set(code, {text, language:code.className, nodes, ranges});
          }
          for (const [code, old] of highlightedBlocks) {
            if (current.get(code) !== old) old.ranges.forEach(([kind, range]) => codeHighlights[kind].delete(range));
          }
          for (const [code, item] of current) {
            if (highlightedBlocks.get(code) !== item) item.ranges.forEach(([kind, range]) => codeHighlights[kind].add(range));
          }
          highlightedBlocks = current;
        }

        function markvSetCodeHighlight(enabled) {
          if (codeHighlightEnabled === !!enabled) return;
          codeHighlightEnabled = !!enabled;
          highlightCode();
        }

        const codeLanguageNames = [
          ['', 'Plain Text'], ['bash', 'Bash'], ['c', 'C'], ['cpp', 'C++'], ['csharp', 'C#'], ['css', 'CSS'], ['diff', 'Diff'], ['go', 'Go'],
          ['html', 'HTML'], ['java', 'Java'], ['javascript', 'JavaScript'], ['json', 'JSON'], ['kotlin', 'Kotlin'], ['php', 'PHP'], ['python', 'Python'],
          ['ruby', 'Ruby'], ['rust', 'Rust'], ['sql', 'SQL'], ['swift', 'Swift'], ['typescript', 'TypeScript'], ['xml', 'XML'], ['yaml', 'YAML'],
        ];

        function syncLanguagePicker(picker, block) {
          const language = (block.querySelector('code')?.className || '').replace(/^language-/, '');
          if (picker.options.length && picker.value === language && picker.dataset.ui === markvText('en', 'zh')) return;
          picker.dataset.ui = markvText('en', 'zh');
          const names = codeLanguageNames.some(([id]) => id === language) ? codeLanguageNames : [[language, language], ...codeLanguageNames];
          picker.replaceChildren(...names.map(([id, label]) => new Option(id ? label : markvText('Plain Text', '纯文本'), id)));
          picker.value = language;
          picker.title = markvText('Code language', '代码语言');
          picker.setAttribute('aria-label', picker.title);
        }

        function setCodeLanguage(block, language) {
          let code = block.querySelector('code');
          if (!code) {
            code = document.createElement('code');
            code.append(...block.childNodes);
            block.append(code);
          }
          if (language) code.className = `language-${language}`; else code.removeAttribute('class');
          syncBlockTools();
          scheduleChange(true);
        }

        // MARK: Code block and table controls

        const blockTools = document.getElementById('block-tools');
        const tableMenu = document.getElementById('table-menu');
        const copyIcon = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linejoin="round"><rect x="5.5" y="5.5" width="8" height="8.5" rx="1.5"/><path d="M10.5 5.5V3.5A1.5 1.5 0 0 0 9 2H4A1.5 1.5 0 0 0 2.5 3.5v5.5A1.5 1.5 0 0 0 4 10.5h1.5"/></svg>';
        const copiedIcon = '<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="M3 8.5l3.5 3.5L13 4.5"/></svg>';
        let copyButtons = [];

        function place(element, left, top, width, height) {
          element.style.left = `${left + window.scrollX}px`;
          element.style.top = `${top + window.scrollY}px`;
          if (width !== undefined) element.style.width = `${width}px`;
          if (height !== undefined) element.style.height = `${height}px`;
        }

        function syncBlockTools() {
          const blocks = Array.from(editor.querySelectorAll('pre'));
          highlightCode();
          while (copyButtons.length > blocks.length) copyButtons.pop().parentElement.remove();
          while (copyButtons.length < blocks.length) {
            const button = document.createElement('button');
            button.type = 'button';
            button.className = 'copy-code';
            button.innerHTML = copyIcon;
            button.addEventListener('click', () => copyCode(button));
            const picker = document.createElement('select');
            picker.className = 'code-language';
            picker.addEventListener('change', () => setCodeLanguage(button.codeBlock, picker.value));
            button.picker = picker;
            const group = document.createElement('div');
            group.className = 'code-tools';
            group.append(picker, button);
            blockTools.append(group);
            copyButtons.push(button);
          }
          copyButtons.forEach((button, index) => {
            button.codeBlock = blocks[index];
            button.title = markvText('Copy code', '复制代码');
            button.setAttribute('aria-label', button.title);
            const box = blocks[index].getBoundingClientRect();
            place(button.parentElement, box.right - 5, box.top + 5);
            syncLanguagePicker(button.picker, blocks[index]);
          });
          if (hoverTable) hoverTable.isConnected ? layoutTableTools() : hideTableTools();
        }

        function copyCode(button) {
          window.webkit.messageHandlers.copyText?.postMessage(codeText(button.codeBlock));
          button.innerHTML = copiedIcon;
          button.classList.add('copied');
          clearTimeout(button.resetTimer);
          button.resetTimer = setTimeout(() => {
            button.innerHTML = copyIcon;
            button.classList.remove('copied');
          }, 1400);
        }

        // Each entry undoes one table operation. The original nodes are kept, so
        // WebKit's own typing undo still works afterwards.
        let tableUndo = [];
        let hoverTable = null;
        let hoverRow = 0;
        let hoverColumn = 0;

        function makeTableTool(id, text, action) {
          const button = document.createElement('button');
          button.type = 'button';
          button.id = id;
          button.className = 'table-tool';
          button.textContent = text;
          button.hidden = true;
          button.addEventListener('click', action);
          blockTools.append(button);
          return button;
        }
        const rowHandle = makeTableTool('table-row-handle', '⋮', () => openTableMenu('row'));
        const columnHandle = makeTableTool('table-column-handle', '⋯', () => openTableMenu('column'));
        const addRowButton = makeTableTool('table-add-row', '+', () => insertTableRow(hoverTable.rows.length));
        const addColumnButton = makeTableTool('table-add-column', '+', () => insertTableColumn(tableWidth(hoverTable)));
        const tableTools = [rowHandle, columnHandle, addRowButton, addColumnButton];
        const tableTarget = document.createElement('div');
        tableTarget.id = 'table-target';
        tableTarget.hidden = true;
        blockTools.append(tableTarget);

        function tableWidth(table) {
          return Math.max(...Array.from(table.rows).map(row => row.cells.length));
        }

        // The part of the table on screen; a wide table scrolls inside its wrapper.
        function visibleTableBox() {
          const table = hoverTable.getBoundingClientRect();
          const wrapper = (hoverTable.closest('.table-wrap') || hoverTable).getBoundingClientRect();
          const left = Math.max(table.left, wrapper.left);
          const right = Math.min(table.right, wrapper.right);
          return {left, right, top:table.top, bottom:table.bottom, width:right - left, height:table.height};
        }

        function layoutTableTools() {
          hoverRow = Math.min(hoverRow, hoverTable.rows.length - 1);
          hoverColumn = Math.min(hoverColumn, tableWidth(hoverTable) - 1);
          if (hoverRow < 0 || hoverColumn < 0) { hideTableTools(); return; }
          const box = visibleTableBox();
          const row = hoverTable.rows[hoverRow].getBoundingClientRect();
          const cell = (hoverTable.rows[hoverRow].cells[hoverColumn] || hoverTable.rows[0].cells[hoverColumn]).getBoundingClientRect();
          const left = Math.max(cell.left, box.left);
          const right = Math.min(cell.right, box.right);
          tableTools.forEach(tool => { tool.hidden = false; });
          columnHandle.hidden = right - left < 8;
          place(rowHandle, box.left - 17, row.top + 1, 15, row.height - 2);
          place(columnHandle, left + 1, box.top - 16, right - left - 2, 14);
          place(addRowButton, box.left, box.bottom + 2, box.width, 14);
          place(addColumnButton, box.right + 2, box.top, 15, box.height);
          const labels = [
            [rowHandle, 'Row options', '行操作'], [columnHandle, 'Column options', '列操作'],
            [addRowButton, 'Add row', '添加行'], [addColumnButton, 'Add column', '添加列'],
          ];
          labels.forEach(([tool, english, chinese]) => {
            tool.title = markvText(english, chinese);
            tool.setAttribute('aria-label', tool.title);
          });
        }

        function hideTableTools() {
          closeTableMenu();
          hoverTable = null;
          tableTools.forEach(tool => { tool.hidden = true; });
        }

        function trackTable(event) {
          if (!tableMenu.hidden || sourceMode || event.buttons) return;
          const target = event.target instanceof Element ? event.target : null;
          const table = target && editor.contains(target) ? target.closest('table') : null;
          if (table) hoverTable = table;
          if (!hoverTable) return;
          const box = visibleTableBox();
          const x = event.clientX;
          const y = event.clientY;
          const near = x >= box.left - 22 && x <= box.right + 22 && y >= box.top - 20 && y <= box.bottom + 20;
          if (!near) { hideTableTools(); return; }
          const rows = Array.from(hoverTable.rows);
          const row = rows.findIndex(item => { const r = item.getBoundingClientRect(); return y >= r.top && y < r.bottom; });
          if (row >= 0) hoverRow = row;
          const column = Array.from(rows[0]?.cells || []).findIndex(item => { const r = item.getBoundingClientRect(); return x >= r.left && x < r.right; });
          if (column >= 0) hoverColumn = column;
          layoutTableTools();
        }

        function openTableMenu(kind) {
          const isRow = kind === 'row';
          const header = hoverRow === 0;
          const items = isRow ? [
            !header && ['row-above', 'Insert Row Above', '在上方插入行', () => insertTableRow(hoverRow)],
            ['row-below', 'Insert Row Below', '在下方插入行', () => insertTableRow(hoverRow + 1)],
            !header && ['row-delete', 'Delete Row', '删除行', deleteTableRow],
          ] : [
            ['column-left', 'Insert Column Left', '在左侧插入列', () => insertTableColumn(hoverColumn)],
            ['column-right', 'Insert Column Right', '在右侧插入列', () => insertTableColumn(hoverColumn + 1)],
            null,
            ...[['left', 'Align Left', '左对齐'], ['center', 'Align Center', '居中对齐'], ['right', 'Align Right', '右对齐']].map(([side, english, chinese]) => {
              // Choosing the active alignment again returns the column to the default.
              const active = columnAlignment(hoverTable, hoverColumn) === side;
              return [`align-${side}`, english, chinese, () => setColumnAlignment(active ? '' : side), active];
            }),
            tableWidth(hoverTable) > 1 && null,
            tableWidth(hoverTable) > 1 && ['column-delete', 'Delete Column', '删除列', deleteTableColumn],
          ];
          items.push(null, ['table-delete', 'Delete Table', '删除表格', deleteTable]);
          tableMenu.replaceChildren(...items.filter(item => item !== false).map(item => {
            if (!item) return document.createElement('hr');
            const [id, english, chinese, action, active] = item;
            const button = document.createElement('button');
            button.type = 'button';
            button.id = `table-menu-${id}`;
            button.setAttribute('role', 'menuitem');
            button.textContent = markvText(english, chinese);
            if (active !== undefined) {
              button.setAttribute('role', 'menuitemradio');
              button.setAttribute('aria-checked', String(active));
            }
            if (id.endsWith('delete')) button.className = 'danger';
            button.addEventListener('click', () => { closeTableMenu(); action(); });
            return button;
          }));
          tableMenu.hidden = false;
          const handle = isRow ? rowHandle : columnHandle;
          rowHandle.classList.toggle('open', isRow);
          columnHandle.classList.toggle('open', !isRow);
          const anchor = handle.getBoundingClientRect();
          const below = anchor.bottom + 4;
          const top = below + tableMenu.offsetHeight > window.innerHeight - 8 ? anchor.top - tableMenu.offsetHeight - 4 : below;
          tableMenu.style.top = `${Math.max(8, top)}px`;
          tableMenu.style.left = `${Math.max(8, Math.min(isRow ? anchor.left : anchor.right + 6, window.innerWidth - tableMenu.offsetWidth - 8))}px`;
          // Outline the row or column the menu acts on.
          const box = visibleTableBox();
          const row = hoverTable.rows[hoverRow].getBoundingClientRect();
          if (isRow) place(tableTarget, box.left, row.top, box.width, row.height);
          else place(tableTarget, anchor.left - 1, box.top, anchor.width + 2, box.height);
          tableTarget.hidden = false;
        }

        function closeTableMenu() {
          tableMenu.hidden = true;
          tableTarget.hidden = true;
          rowHandle.classList.remove('open');
          columnHandle.classList.remove('open');
        }

        // The header cell decides the alignment of its column, as in Markdown.
        function columnAlignment(table, column) {
          const value = (table.rows[0]?.cells[column]?.getAttribute('align') || '').toLowerCase();
          return ['left', 'center', 'right'].includes(value) ? value : '';
        }

        function setColumnAlignment(alignment) {
          const changed = Array.from(hoverTable.rows).filter(row => row.cells[hoverColumn])
            .map(row => ({cell:row.cells[hoverColumn], old:row.cells[hoverColumn].getAttribute('align')}));
          const apply = (cell, value) => value ? cell.setAttribute('align', value) : cell.removeAttribute('align');
          changed.forEach(({cell}) => apply(cell, alignment));
          finishTableChange(() => changed.forEach(({cell, old}) => apply(cell, old)), hoverTable.rows[hoverRow].cells[hoverColumn]);
        }

        function emptyCell(tag, alignment='') {
          const cell = document.createElement(tag);
          if (alignment) cell.setAttribute('align', alignment);
          cell.innerHTML = '<br>';
          return cell;
        }

        function finishTableChange(undo, cell) {
          tableUndo.push(undo);
          if (cell) placeCaretAtEnd(cell);
          syncBlockTools();
          scheduleChange(true);
        }

        function insertTableRow(index) {
          const table = hoverTable;
          const row = document.createElement('tr');
          for (let column = 0; column < tableWidth(table); column++) row.append(emptyCell('td', columnAlignment(table, column)));
          const next = table.rows[index];
          // The first row is the header; new rows always belong to the body.
          if (next) next.before(row);
          else if (table.tBodies.length) table.tBodies[table.tBodies.length - 1].append(row);
          else table.createTBody().append(row);
          hoverRow = index;
          finishTableChange(() => row.remove(), row.cells[0]);
        }

        function deleteTableRow() {
          const row = hoverTable.rows[hoverRow];
          const parent = row.parentNode;
          const next = row.nextSibling;
          const neighbor = hoverTable.rows[hoverRow + 1] || hoverTable.rows[hoverRow - 1];
          const column = hoverColumn;
          row.remove();
          finishTableChange(() => parent.insertBefore(row, next), neighbor.cells[column] || neighbor.cells[0]);
        }

        function insertTableColumn(index) {
          const added = Array.from(hoverTable.rows).map((row, position) => {
            const cell = emptyCell(position === 0 && row.cells[0]?.tagName !== 'TD' ? 'th' : 'td');
            row.insertBefore(cell, row.cells[index] || null);
            return cell;
          });
          hoverColumn = index;
          finishTableChange(() => added.forEach(cell => cell.remove()), added[0]);
        }

        function deleteTableColumn() {
          const row = hoverTable.rows[hoverRow];
          const removed = Array.from(hoverTable.rows).filter(item => item.cells[hoverColumn]).map(item => {
            const cell = item.cells[hoverColumn];
            const entry = {item, cell, next:cell.nextSibling};
            cell.remove();
            return entry;
          });
          finishTableChange(
            () => removed.forEach(({item, cell, next}) => item.insertBefore(cell, next)),
            row.cells[Math.min(hoverColumn, row.cells.length - 1)]
          );
        }

        function deleteTable() {
          const root = hoverTable.closest('.table-wrap') || hoverTable;
          const paragraph = document.createElement('p');
          paragraph.innerHTML = '<br>';
          root.replaceWith(paragraph);
          hideTableTools();
          finishTableChange(() => paragraph.replaceWith(root), paragraph);
        }

        document.addEventListener('mousemove', trackTable);
        document.addEventListener('mousemove', event => {
          const target = event.target instanceof Element ? event.target : null;
          const block = target?.closest('pre');
          const group = target?.closest('.code-tools');
          copyButtons.forEach(button => button.parentElement.classList.toggle('active', button.codeBlock === block || button.parentElement === group));
        });
        document.documentElement.addEventListener('mouseleave', () => { if (tableMenu.hidden) hideTableTools(); });
        for (const layer of [blockTools, tableMenu]) layer.addEventListener('mousedown', event => {
          if (!event.target.closest('select')) event.preventDefault();
        });
        document.addEventListener('mousedown', event => {
          if (!tableMenu.hidden && !tableMenu.contains(event.target)) closeTableMenu();
        }, true);
        document.addEventListener('scroll', () => { if (!tableMenu.hidden) closeTableMenu(); }, {passive:true, capture:true});
        document.addEventListener('keydown', event => {
          if (event.key === 'Escape' && !tableMenu.hidden) { closeTableMenu(); event.preventDefault(); return; }
          if (event.key.toLowerCase() === 'z' && event.metaKey && !event.shiftKey && tableUndo.length && !sourceMode) {
            event.preventDefault();
            event.stopPropagation();
            closeTableMenu();
            tableUndo.pop()();
            syncBlockTools();
            scheduleChange(true);
          }
        }, true);
        // Once the user types again, Undo belongs to WebKit.
        editor.addEventListener('input', () => { tableUndo = []; closeTableMenu(); });
        new MutationObserver(syncBlockTools).observe(editor, {childList:true, characterData:true, subtree:true});
        new ResizeObserver(syncBlockTools).observe(editor);
        window.addEventListener('resize', () => { closeTableMenu(); syncBlockTools(); });

        editor.addEventListener('paste', event => {
          const item = Array.from(event.clipboardData?.items || []).find(candidate =>
            candidate.kind === 'file' && String(candidate.type || '').startsWith('image/')
          );
          const file = item?.getAsFile();
          event.preventDefault();
          if (file) {
            rememberImageInsertionPoint();
            transferImageFile(file);
            return;
          }
          const html = event.clipboardData?.getData('text/html');
          const text = event.clipboardData?.getData('text/plain') || '';
          // Code is plain text; rich paste or insertText would break its lines apart.
          if (activeCodeBlock()) document.execCommand('insertHTML', false, escapeHTML(text.replace(/\r\n?/g, '\n')));
          else if (html) document.execCommand('insertHTML', false, cleanPastedHTML(html));
          else document.execCommand('insertText', false, text);
          normalizeEditorTypography();
          scheduleChange(true);
        });

        editor.addEventListener('dragover', event => {
          const hasImage = Array.from(event.dataTransfer?.items || []).some(item =>
            item.kind === 'file' && String(item.type || '').startsWith('image/')
          );
          if (!hasImage) return;
          event.preventDefault();
          event.dataTransfer.dropEffect = 'copy';
        });

        editor.addEventListener('drop', event => {
          const file = Array.from(event.dataTransfer?.files || []).find(candidate =>
            String(candidate.type || '').startsWith('image/')
          );
          if (!file) return;
          event.preventDefault();
          rememberImageInsertionPoint(caretRangeAtPoint(event.clientX, event.clientY));
          transferImageFile(file);
        });

        editor.addEventListener('compositionstart', () => {
          composing = true;
          clearTimeout(inputTimer);
          window.webkit.messageHandlers.editorEditingBegan.postMessage(true);
        });
        editor.addEventListener('compositionend', event => {
          composing = false;
          wrapLooseInlineContent();
          normalizeEditorTypography();
          const converted = applyMarkdownShortcut() || applyInlineShortcut({inputType:'insertText', data:event.data});
          updateSlashMenu({inputType:'insertText', data:event.data});
          scheduleChange(converted);
        });
        editor.addEventListener('input', event => {
          if (composing || event.isComposing) return;
          wrapLooseInlineContent();
          normalizeEditorTypography();
          const converted = applyMarkdownShortcut(event) || applyInlineShortcut(event) || continueTaskList(event);
          updateSlashMenu(event);
          scheduleChange(converted);
        });
        editor.addEventListener('change', () => scheduleChange(true));
        editor.addEventListener('blur', () => scheduleChange(true, false));
        editor.addEventListener('beforeinput', event => {
          if (composing || event.isComposing) return;
          if (event.inputType !== 'insertParagraph') return;
          if (handleEnterShortcut()) {
            event.preventDefault();
            scheduleChange(true);
          }
        });
        editor.addEventListener('keydown', event => {
          if (composing || event.isComposing || event.keyCode === 229) return;
          if (handleSlashKey(event)) return;
          if (event.key === 'Enter' && event.metaKey && leaveCodeBlock()) {
            event.preventDefault();
            scheduleChange(true);
            return;
          }
          if (event.key === 'Enter' && !event.shiftKey && handleEnterShortcut()) {
            event.preventDefault();
            scheduleChange(true);
          }
        });
        document.addEventListener('selectionchange', () => {
          updateActiveBlock(false);
          if (slashBlock && !composing && slashQuery(slashBlock) === null) closeSlashMenu();
        });
        editor.addEventListener('blur', closeSlashMenu);
        window.addEventListener('scroll', positionSlashMenu, {passive:true});
        window.addEventListener('resize', positionSlashMenu);

        // Deleting everything can remove the last paragraph, so WebKit then types
        // straight into the editor. Wrap loose text in a paragraph so Markdown
        // shortcuts and the toolbar keep working, and keep the caret where it was.
        function wrapLooseInlineContent() {
          const blockTags = /^(P|DIV|H[1-6]|UL|OL|BLOCKQUOTE|PRE|TABLE|HR)$/;
          const isLoose = node => node.nodeType === Node.TEXT_NODE
            ? !/^[\n\r\t ]*$/.test(node.nodeValue)
            : node.nodeType === Node.ELEMENT_NODE && !blockTags.test(node.tagName);
          const children = Array.from(editor.childNodes);
          if (!children.some(isLoose)) return false;
          const selection = window.getSelection();
          const range = selection && selection.rangeCount ? selection.getRangeAt(0) : null;
          const points = range ? [range.startContainer, range.startOffset, range.endContainer, range.endOffset] : null;
          let paragraph = null;
          let lastParagraph = null;
          children.forEach(node => {
            if (isLoose(node) || (paragraph && node.nodeType === Node.TEXT_NODE)) {
              if (!paragraph) {
                paragraph = document.createElement('p');
                editor.insertBefore(paragraph, node);
                lastParagraph = paragraph;
              }
              paragraph.appendChild(node);
            } else {
              paragraph = null;
            }
          });
          if (points && points[0] !== editor && points[0].isConnected && points[2].isConnected) {
            const restored = document.createRange();
            restored.setStart(points[0], points[1]);
            restored.setEnd(points[2], points[3]);
            selection.removeAllRanges();
            selection.addRange(restored);
          } else if (lastParagraph) {
            placeCaretAtEnd(lastParagraph);
          }
          return true;
        }

        function escapeHTML(value) {
          return String(value).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
        }

        function caretOffsetIn(element) {
          const selection = window.getSelection();
          if (!selection || !selection.rangeCount) return -1;
          const range = document.createRange();
          range.selectNodeContents(element);
          range.setEnd(selection.anchorNode, selection.anchorOffset);
          return range.toString().length;
        }

        function activeCodeBlock() {
          const node = window.getSelection()?.anchorNode;
          const block = (node?.nodeType === Node.ELEMENT_NODE ? node : node?.parentElement)?.closest('pre');
          return block && editor.contains(block) ? block : null;
        }

        // WebKit would split a code block in two on Enter; a new line belongs to the same block.
        function insertCodeLineBreak() {
          return !!activeCodeBlock() && document.execCommand('insertLineBreak');
        }

        // Command-Enter continues below the code block, even when it is the last thing in the document.
        function leaveCodeBlock() {
          const block = activeCodeBlock();
          if (!block) return false;
          const paragraph = document.createElement('p');
          paragraph.innerHTML = '<br>';
          block.after(paragraph);
          placeCaretAtEnd(paragraph);
          return true;
        }

        function codeText(block) {
          const copy = block.cloneNode(true);
          copy.querySelectorAll('br').forEach(line => line.replaceWith('\n'));
          return copy.textContent.replace(/\u200B/g, '').replace(/\n$/, '');
        }

        function handleEnterShortcut() {
          return insertCodeLineBreak() || applyCodeFenceShortcut() || applyBlockEnterShortcut() || exitEmptyTaskItem() || exitBlockquoteOnEmptyLine();
        }

        // Typing "#" before existing text and then the space still makes a heading.
        function applyHeadingBeforeTextShortcut(block, event) {
          if (!event || event.inputType !== 'insertText' || event.data !== ' ') return false;
          if (Array.from(block.childNodes).some(node => node.nodeType === Node.ELEMENT_NODE && node.tagName !== 'BR')) return false;
          const text = globalThis.markvNormalizeShortcutText(block.textContent);
          const match = text.match(/^(#{1,6}) (\S.*)$/);
          if (!match || caretOffsetIn(block) !== match[1].length + 1) return false;
          const heading = document.createElement(`h${match[1].length}`);
          heading.textContent = match[2];
          block.replaceWith(heading);
          const range = document.createRange();
          range.setStart(heading.firstChild, 0);
          range.collapse(true);
          window.getSelection().removeAllRanges();
          window.getSelection().addRange(range);
          return true;
        }

        // **bold**, *italic*, _italic_, ~~strike~~ and `code` convert when the closing marker is typed.
        function applyInlineShortcut(event) {
          // Only a marker typed just now converts; pasted or committed text stays literal.
          if (!event || event.inputType !== 'insertText' || String(event.data || '').length !== 1) return false;
          const selection = window.getSelection();
          if (!selection || !selection.isCollapsed || !selection.anchorNode) return false;
          const node = selection.anchorNode;
          if (node.nodeType !== Node.TEXT_NODE || !editor.contains(node)) return false;
          if (node.parentElement.closest('pre,code')) return false;
          const offset = selection.anchorOffset;
          const before = node.nodeValue.slice(0, offset);
          const patterns = [
            [/(\*\*|__)(?=\S)([^*_\n]*?\S)\1$/, 'strong', 2],
            [/~~(?=\S)([^~\n]*?\S)~~$/, 'del', 1],
            [/(?<!`)`([^`\n]+)`$/, 'code', 1],
            [/(?<![*\\\p{L}\p{N}])\*(?=[^\s*])([^*\n]*?[^\s*\\])\*$/u, 'em', 1],
            [/(?<![_\\\p{L}\p{N}])_(?=[^\s_])([^_\n]*?[^\s_\\])_$/u, 'em', 1],
          ];
          for (const [pattern, tag, group] of patterns) {
            const match = before.match(pattern);
            if (!match) continue;
            const range = document.createRange();
            range.setStart(node, offset - match[0].length);
            range.setEnd(node, offset);
            selection.removeAllRanges();
            selection.addRange(range);
            document.execCommand('insertHTML', false, `<${tag}>${escapeHTML(match[group])}</${tag}>\u200B`);
            return true;
          }
          return false;
        }

        // "---" + Enter makes a rule; "| a | b |" + Enter makes a table.
        function applyBlockEnterShortcut() {
          const block = activeTopBlock();
          if (!block || block.tagName !== 'P') return false;
          const text = globalThis.markvNormalizeShortcutText(block.textContent).trim();
          let html = null;
          if (/^(\*\s*){3,}$|^(-\s*){3,}$|^(_\s*){3,}$/.test(text)) {
            html = '<hr><p><br></p>';
          } else {
            const row = text.match(/^\|(.+)\|$/);
            if (!row) return false;
            const cells = row[1].split('|').map(cell => cell.trim());
            const head = cells.map(cell => `<th>${escapeHTML(cell) || '<br>'}</th>`).join('');
            const body = cells.map(() => '<td><br></td>').join('');
            html = `<div class="table-wrap"><table><thead><tr>${head}</tr></thead><tbody><tr>${body}</tr></tbody></table></div><p><br></p>`;
          }
          const template = document.createElement('template');
          template.innerHTML = html;
          const nodes = Array.from(template.content.childNodes);
          block.replaceWith(template.content);
          placeCaretAtEnd(nodes[0].querySelector?.('td') || nodes[nodes.length - 1]);
          return true;
        }

        function activeTaskItem() {
          const selection = window.getSelection();
          if (!selection || !selection.anchorNode) return null;
          const element = selection.anchorNode.nodeType === Node.ELEMENT_NODE ? selection.anchorNode : selection.anchorNode.parentElement;
          const item = element?.closest('li');
          return item && editor.contains(item) && item.parentElement?.classList.contains('task-list') ? item : null;
        }

        // Enter on an empty task leaves the list instead of adding another empty task.
        function exitEmptyTaskItem() {
          const item = activeTaskItem();
          if (!item || item.textContent.replace(/[\s\u200B]/g,'') || item.querySelector('ul,ol,img')) return false;
          const list = item.parentElement;
          if (item !== list.lastElementChild || list.parentElement !== editor) return false;
          const paragraph = document.createElement('p');
          paragraph.innerHTML = '<br>';
          list.after(paragraph);
          item.remove();
          if (!list.children.length) list.remove();
          placeCaretAtEnd(paragraph);
          return true;
        }

        // A new item in a task list starts with its own unchecked box.
        function continueTaskList(event) {
          if (!event || event.inputType !== 'insertParagraph') return false;
          const item = activeTaskItem();
          if (!item || item.querySelector(':scope > input[type=checkbox]')) return false;
          item.classList.add('task-item');
          const selection = window.getSelection();
          const anchor = selection.anchorNode;
          const anchorOffset = selection.anchorOffset;
          const box = document.createElement('input');
          box.type = 'checkbox';
          box.setAttribute('contenteditable', 'false');
          const onlyBreak = !item.textContent.replace(/\u200B/g,'');
          if (onlyBreak) {
            item.replaceChildren(box, document.createTextNode(' \u200B'));
            placeCaretAtEnd(item);
          } else {
            item.insertBefore(document.createTextNode(' '), item.firstChild);
            item.insertBefore(box, item.firstChild);
            if (anchor && anchor.isConnected && anchor !== item) {
              const range = document.createRange();
              range.setStart(anchor, anchorOffset);
              range.collapse(true);
              selection.removeAllRanges();
              selection.addRange(range);
            }
          }
          return true;
        }

        function applyMarkdownShortcut(event=null) {
          if (applyTaskItemShortcut()) return true;
          const block = activeTopBlock();
          if (!block || !['P','DIV'].includes(block.tagName)) return false;
          if (applyHeadingBeforeTextShortcut(block, event)) return true;
          const shortcut = globalThis.markvDetectShortcut(block.textContent);
          if (!shortcut || shortcut.type === 'code') return false;
          let html = null;
          let focusSelector = null;
          switch (shortcut.type) {
            case 'heading': html = `<h${shortcut.level}><br></h${shortcut.level}>`; break;
            case 'quote': html = '<blockquote><p><br></p></blockquote>'; focusSelector = 'p'; break;
            case 'unordered': html = '<ul><li><br></li></ul>'; focusSelector = 'li'; break;
            case 'ordered': html = '<ol><li><br></li></ol>'; focusSelector = 'li'; break;
            case 'task':
              html = `<ul class="task-list"><li class="task-item"><input type="checkbox" contenteditable="false" ${shortcut.checked ? 'checked' : ''}> <br></li></ul>`;
              focusSelector = 'li';
              break;
          }
          if (!html) return false;
          replaceBlock(block, html, focusSelector);
          return true;
        }

        function applyTaskItemShortcut() {
          const selection = window.getSelection();
          if (!selection || !selection.anchorNode) return false;
          let node = selection.anchorNode.nodeType === Node.ELEMENT_NODE ? selection.anchorNode : selection.anchorNode.parentElement;
          while (node && node !== editor && node.tagName !== 'LI') node = node.parentElement;
          if (!node || node === editor || node.tagName !== 'LI') return false;
          const task = globalThis.markvDetectTaskItem(node.textContent);
          if (!task) return false;

          const list = node.closest('ul');
          if (!list) return false;
          list.classList.add('task-list');
          node.classList.add('task-item');
          node.innerHTML = `<input type="checkbox" contenteditable="false" ${task.checked ? 'checked' : ''}> \u200B`;
          placeCaretAtEnd(node);
          return true;
        }

        // Enter on an empty last line of a quote leaves the quote, like lists do.
        function exitBlockquoteOnEmptyLine() {
          const selection = window.getSelection();
          if (!selection || !selection.isCollapsed || !selection.anchorNode) return false;
          const element = selection.anchorNode.nodeType === Node.ELEMENT_NODE ? selection.anchorNode : selection.anchorNode.parentElement;
          const line = element?.closest('p,div');
          const quote = line?.parentElement;
          if (!line || !quote || quote.tagName !== 'BLOCKQUOTE' || quote.parentElement !== editor) return false;
          if (line !== quote.lastElementChild || line.textContent.replace(/[\s\u200B]/g,'') || line.querySelector('img')) return false;
          const paragraph = document.createElement('p');
          paragraph.innerHTML = '<br>';
          quote.after(paragraph);
          line.remove();
          if (!quote.textContent.replace(/[\s\u200B]/g,'') && !quote.querySelector('img')) quote.remove();
          placeCaretAtEnd(paragraph);
          return true;
        }

        function applyCodeFenceShortcut() {
          const block = activeTopBlock();
          if (!block || !['P','DIV'].includes(block.tagName)) return false;
          const shortcut = globalThis.markvDetectShortcut(block.textContent);
          if (!shortcut || shortcut.type !== 'code') return false;
          replaceBlock(block, `<pre><code class="language-${shortcut.language}"><br></code></pre><p><br></p>`, 'code');
          return true;
        }

        function replaceBlock(block, html, focusSelector) {
          const template = document.createElement('template');
          template.innerHTML = html;
          const nodes = Array.from(template.content.childNodes);
          block.replaceWith(template.content);
          const targetRoot = nodes[0];
          const target = focusSelector ? targetRoot.querySelector(focusSelector) : targetRoot;
          placeCaretAtEnd(target);
        }

        function placeCaretAtEnd(element) {
          if (!element) return;
          const range = document.createRange();
          range.selectNodeContents(element);
          range.collapse(false);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
          editor.focus();
        }

        function markvText(english, chinese) {
          return document.documentElement.dataset.language === 'zh' ? chinese : english;
        }

        function normalizedMarkdownImageSource(value) {
          return String(value || '')
            .replace(/&(?:#x20|#32);/gi, ' ')
            .replace(/ /g, '%20');
        }

        function insertImageSource(value) {
          const source = normalizedMarkdownImageSource(value);
          if (!source) return;
          const image = document.createElement('img');
          const isRelative = !/^[a-z][a-z0-9+.-]*:/i.test(source) && !source.startsWith('/');
          if (isRelative) {
            image.src = `markv-image:///${source.replace(/^\/+/, '')}`;
            image.setAttribute('data-markv-src', source);
          } else {
            image.src = source;
          }
          document.execCommand('insertHTML', false, image.outerHTML);
        }

        window.markvCommand = function(command, value) {
          if (command === 'sourceMode') {
            clearTimeout(inputTimer);
            const markdown = sourceMode ? sourceEditor.value : (richTextEdited ? toMarkdown() : lastMarkdown);
            window.webkit.messageHandlers.editorModeChanged.postMessage({source:!sourceMode, markdown});
            return;
          }
          if (sourceMode) {
            if (command === 'focus') sourceEditor.focus();
            return;
          }
          if (command === 'jump') {
            document.getElementById(value)?.scrollIntoView({behavior:'smooth',block:'start'});
            return;
          }
          editor.focus();
          if (command === 'insertImage' && pendingImageRange) {
            const selection = window.getSelection();
            selection.removeAllRanges();
            selection.addRange(pendingImageRange);
            pendingImageRange = null;
          }
          switch (command) {
            case 'focus': break;
            case 'block': document.execCommand('formatBlock', false, value); break;
            case 'bold': document.execCommand('bold'); break;
            case 'italic': document.execCommand('italic'); break;
            case 'strike': document.execCommand('strikeThrough'); break;
            case 'unorderedList': document.execCommand('insertUnorderedList'); liftBlocksOutOfParagraphs(); break;
            case 'orderedList': document.execCommand('insertOrderedList'); liftBlocksOutOfParagraphs(); break;
            case 'horizontalRule': document.execCommand('insertHorizontalRule'); break;
            case 'inlineCode': wrapSelection('code'); break;
            case 'taskList': document.execCommand('insertHTML',false,`<ul class="task-list"><li class="task-item"><input type="checkbox" contenteditable="false"> ${markvText('Task','任务')}</li></ul><p><br></p>`); break;
            case 'table': {
              const column = markvText('Column','列');
              const value = markvText('Value','内容');
              document.execCommand('insertHTML',false,`<div class="table-wrap"><table><thead><tr><th>${column} 1</th><th>${column} 2</th><th>${column} 3</th></tr></thead><tbody><tr><td>${value}</td><td>${value}</td><td>${value}</td></tr><tr><td>${value}</td><td>${value}</td><td>${value}</td></tr></tbody></table></div><p><br></p>`);
              break;
            }
            case 'link': {
              const url = window.prompt(markvText('Insert link','插入链接'), 'https://');
              if (url) document.execCommand('createLink',false,url);
              break;
            }
            case 'image': {
              const url = window.prompt(markvText('Insert image URL or relative path','插入图片网址或相对路径'), 'images/example.png');
              if (url) insertImageSource(url);
              break;
            }
            case 'insertImage': insertImageSource(value); break;
          }
          scheduleChange(true, command !== 'focus');
        };

        // WebKit's list commands can nest a list inside the paragraph it converted,
        // which is invalid HTML and would serialize as plain text. Move such blocks out.
        function liftBlocksOutOfParagraphs() {
          const selection = window.getSelection();
          const saved = selection && selection.rangeCount ? selection.getRangeAt(0).cloneRange() : null;
          const savedPoints = saved ? [saved.startContainer, saved.startOffset, saved.endContainer, saved.endOffset] : null;
          editor.querySelectorAll(':scope > p').forEach(paragraph => {
            const isBlock = child => child.nodeType === Node.ELEMENT_NODE && /^(UL|OL|BLOCKQUOTE|PRE|TABLE|H[1-6]|DIV|HR)$/.test(child.tagName);
            if (!Array.from(paragraph.childNodes).some(isBlock)) return;
            let run = null;
            Array.from(paragraph.childNodes).forEach(child => {
              if (isBlock(child)) {
                editor.insertBefore(child, paragraph);
                run = null;
              } else {
                if (!run) { run = document.createElement('p'); editor.insertBefore(run, paragraph); }
                run.appendChild(child);
              }
            });
            paragraph.remove();
          });
          editor.querySelectorAll(':scope > p').forEach(paragraph => {
            if (!paragraph.textContent.replace(/[\s\u200B]/g,'') && !paragraph.querySelector('img,br') && paragraph.childNodes.length) paragraph.remove();
          });
          editor.querySelectorAll(':scope > p').forEach(paragraph => {
            const onlyBreak = paragraph.childNodes.length === 1 && paragraph.firstChild.nodeName === 'BR';
            if (onlyBreak && paragraph.previousElementSibling && /^(UL|OL)$/.test(paragraph.previousElementSibling.tagName)) paragraph.remove();
          });
          if (savedPoints && savedPoints[0].isConnected && savedPoints[2].isConnected) {
            try {
              const range = document.createRange();
              range.setStart(savedPoints[0], savedPoints[1]);
              range.setEnd(savedPoints[2], savedPoints[3]);
              selection.removeAllRanges();
              selection.addRange(range);
            } catch (_) {}
          }
        }

        // Escape characters typed as text so they do not turn into Markdown syntax on reload.
        function escapeMarkdownText(text) {
          const wordCharacter = /[\p{L}\p{N}]/u;
          return text
            .replace(/\\(?=[!-\/:-@\[-`{-~])/g, '\\\\')
            .replace(/[*`\[\]]/g, '\\$&')
            .replace(/~~/g, '\\~\\~')
            .replace(/_/g, (match, offset, source) =>
              wordCharacter.test(source[offset - 1] || '') && wordCharacter.test(source[offset + 1] || '') ? '_' : '\\_');
        }

        // Escape a paragraph that starts like a block so it stays a paragraph.
        function escapeBlockStart(text) {
          return text
            .replace(/^(#{1,6}(?=\s|$)|>|[-+](?=\s|$)|-{3,}\s*$)/, '\\$1')
            .replace(/^(\d+)\.(?=\s)/, '$1\\.');
        }

        function wrapSelection(tagName) {
          const selection = window.getSelection();
          if (!selection || !selection.rangeCount || selection.isCollapsed) return;
          const range = selection.getRangeAt(0);
          const wrapper = document.createElement(tagName);
          try { range.surroundContents(wrapper); selection.removeAllRanges(); selection.selectAllChildren(wrapper); }
          catch (_) { document.execCommand('insertHTML',false,`<${tagName}>${selection.toString()}</${tagName}>`); }
        }

        function inline(node) {
          if (!node) return '';
          if (node.nodeType === Node.TEXT_NODE) return escapeMarkdownText(node.nodeValue.replace(/\u200B/g,'').replace(/\u00A0/g,' '));
          if (node.nodeType !== Node.ELEMENT_NODE) return '';
          const tag = node.tagName.toLowerCase();
          if (tag === 'code') {
            const text = node.textContent.replace(/\u200B/g,'');
            return node.parentElement?.tagName.toLowerCase() === 'pre' ? text : `\`${text.replace(/\u00A0/g,' ')}\``;
          }
          const content = Array.from(node.childNodes).map(inline).join('');
          switch (tag) {
            case 'strong': case 'b': return `**${content}**`;
            case 'em': case 'i': return `*${content}*`;
            case 's': case 'del': case 'strike': return `~~${content}~~`;
            case 'a': return `[${content}](${node.getAttribute('href') || ''})`;
            case 'img': {
              const source = node.getAttribute('data-markv-src') || node.getAttribute('src') || '';
              return `![${node.getAttribute('alt') || ''}](${normalizedMarkdownImageSource(source)})`;
            }
            case 'br': return '\n';
            case 'input': return node.type === 'checkbox' ? (node.checked ? '[x] ' : '[ ] ') : '';
            default: return content;
          }
        }

        function block(node, depth=0) {
          if (!node) return '';
          if (node.nodeType === Node.TEXT_NODE) {
            const text = inline(node).trim();
            return text ? `${escapeBlockStart(text)}\n\n` : '';
          }
          if (node.nodeType !== Node.ELEMENT_NODE) return '';
          const tag = node.tagName.toLowerCase();
          if (/^h[1-6]$/.test(tag)) return `${'#'.repeat(Number(tag[1]))} ${inline(node).trim()}\n\n`;
          if (tag === 'div' && node.classList.contains('table-wrap')) return block(node.querySelector('table'), depth);
          const hasBlockChildren = Array.from(node.children).some(child => /^(P|DIV|H[1-6]|UL|OL|BLOCKQUOTE|PRE|TABLE|HR)$/.test(child.tagName));
          if (tag === 'p' && !hasBlockChildren) {
            const text = inline(node).replace(/\n+$/,'').trim().replace(/[ \t]*\n[ \t]*/g, '  \n');
            return text ? `${escapeBlockStart(text)}\n\n` : '';
          }
          if (tag === 'p' || tag === 'div') {
            if (hasBlockChildren) {
              return Array.from(node.childNodes).map(child => block(child, depth)).join('');
            }
            return `${inline(node).trimEnd()}\n\n`;
          }
          if (tag === 'blockquote') {
            const content = Array.from(node.childNodes).map(child => block(child,depth+1)).join('').trimEnd();
            return content.split('\n').map(line => line ? `> ${line}` : '>').join('\n') + '\n\n';
          }
          if (tag === 'ul' || tag === 'ol') {
            const ordered = tag === 'ol';
            const start = Number(node.getAttribute('start')) || 1;
            return Array.from(node.children).filter(child => child.tagName.toLowerCase() === 'li').map((li,index) => {
              const direct = Array.from(li.childNodes).filter(child => !(child.nodeType === Node.ELEMENT_NODE && ['ul','ol'].includes(child.tagName.toLowerCase()))).map(inline).join('').trim().replace(/^(\[[ x]\])\s+/, '$1 ');
              const prefix = ordered ? `${start+index}. ` : '- ';
              const nested = Array.from(li.children).filter(child => ['ul','ol'].includes(child.tagName.toLowerCase())).map(child => block(child,depth+1).trimEnd().split('\n').map(line => `${' '.repeat(prefix.length)}${line}`).join('\n')).join('\n');
              return prefix + direct + (nested ? `\n${nested}` : '');
            }).join('\n') + '\n\n';
          }
          if (tag === 'pre') {
            const code = node.querySelector('code');
            const language = (code?.className || '').replace(/^language-/,'');
            return `\`\`\`${language}\n${codeText(node)}\n\`\`\`\n\n`;
          }
          if (tag === 'hr') return '---\n\n';
          if (tag === 'table') return tableMarkdown(node);
          if (tag === 'br') return '\n';
          return `${inline(node).trimEnd()}\n\n`;
        }

        function tableMarkdown(table) {
          const rows = Array.from(table.querySelectorAll('tr')).map(row => Array.from(row.children).map(cell => inline(cell).trim().replace(/\|/g,'\\|')));
          if (!rows.length) return '';
          const width = Math.max(...rows.map(row => row.length));
          const marker = {'':'---', left:':---', center:':---:', right:'---:'};
          const normalized = rows.map(row => Array.from({length:width},(_,i) => row[i] || ''));
          const lines = [`| ${normalized[0].join(' | ')} |`, `| ${Array.from({length:width}, (_, i) => marker[columnAlignment(table, i)]).join(' | ')} |`];
          normalized.slice(1).forEach(row => lines.push(`| ${row.join(' | ')} |`));
          return lines.join('\n') + '\n\n';
        }

        function toMarkdown() {
          return Array.from(editor.childNodes).map(node => block(node)).join('').replace(/\n{3,}/g,'\n\n').trimEnd() + '\n';
        }

        window.markvSetContent = markvSetContent;
        window.markvSetPresentation = markvSetPresentation;
      </script>
    </body>
    </html>
    """#
}
