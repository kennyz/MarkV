import AppKit
import Foundation
import Testing
@testable import Markv

/// The copy button on code blocks and the row/column controls on tables.
@Suite(.serialized) @MainActor struct BlockToolsTests {
    private static let table = "| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |\n"

    private func hover(row: Int, column: Int, in harness: EditingHarness) async throws {
        _ = try await harness.evaluate("""
            (() => {
              const cell = editor.querySelector('table').rows[\(row)].cells[\(column)];
              const box = cell.getBoundingClientRect();
              cell.dispatchEvent(new MouseEvent('mousemove', {bubbles:true, clientX:box.left + 5, clientY:box.top + 5}));
              return 'done';
            })();
            """)
    }

    private func click(_ id: String, in harness: EditingHarness) async throws {
        #expect(try await harness.evaluate("String(!!document.getElementById('\(id)')?.offsetParent || !!document.getElementById('\(id)')?.getClientRects().length);") == "true", "\(id) is not visible")
        _ = try await harness.evaluate("document.getElementById('\(id)').click(); 'done';")
    }

    private func markdown(_ harness: EditingHarness) async throws -> String {
        try await harness.evaluate("toMarkdown();")
    }

    @Test func copyButtonSitsInTheCornerAndCopiesOnlyTheCode() async throws {
        let harness = EditingHarness()
        var copied: [String] = []
        harness.coordinator.onCopyText = { copied.append($0) }
        let source = "```swift\nlet a = \"<1>\"\n\n  indented()\n```\n\nText\n\n```\nsecond\n```\n"
        try await harness.load(source)
        try await harness.waitForJavaScript("document.querySelectorAll('.copy-code').length === 2")
        let corner = try await harness.evaluate("""
            (() => {
              const code = editor.querySelector('pre').getBoundingClientRect();
              const button = document.querySelector('.copy-code').getBoundingClientRect();
              return String(button.top > code.top && button.top - code.top < 10 && code.right - button.right > 0 && code.right - button.right < 10);
            })();
            """)
        #expect(corner == "true")
        try await harness.snapshot("copy-code")
        _ = try await harness.evaluate("document.querySelectorAll('.copy-code').forEach(button => button.click()); 'done';")
        #expect(try await harness.evaluate("String(document.querySelectorAll('.copied').length);") == "2")
        for _ in 0..<50 where copied.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(copied == ["let a = \"<1>\"\n\n  indented()", "second"])
        #expect(try await markdown(harness) == source)
        // The button goes away with its block.
        _ = try await harness.evaluate("editor.querySelector('pre').remove(); 'done';")
        try await harness.waitForJavaScript("document.querySelectorAll('.copy-code').length === 1")
    }

    nonisolated static let operations: [(row: Int, column: Int, clicks: [String], expected: String)] = [
        (1, 0, ["table-add-row"], "| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |\n|  |  |\n"),
        (1, 0, ["table-add-column"], "| A | B |  |\n| --- | --- | --- |\n| 1 | 2 |  |\n| 3 | 4 |  |\n"),
        (2, 0, ["table-row-handle", "table-menu-row-above"], "| A | B |\n| --- | --- |\n| 1 | 2 |\n|  |  |\n| 3 | 4 |\n"),
        (1, 0, ["table-row-handle", "table-menu-row-below"], "| A | B |\n| --- | --- |\n| 1 | 2 |\n|  |  |\n| 3 | 4 |\n"),
        (0, 0, ["table-row-handle", "table-menu-row-below"], "| A | B |\n| --- | --- |\n|  |  |\n| 1 | 2 |\n| 3 | 4 |\n"),
        (1, 1, ["table-row-handle", "table-menu-row-delete"], "| A | B |\n| --- | --- |\n| 3 | 4 |\n"),
        (1, 1, ["table-column-handle", "table-menu-column-left"], "| A |  | B |\n| --- | --- | --- |\n| 1 |  | 2 |\n| 3 |  | 4 |\n"),
        (1, 0, ["table-column-handle", "table-menu-column-right"], "| A |  | B |\n| --- | --- | --- |\n| 1 |  | 2 |\n| 3 |  | 4 |\n"),
        (1, 0, ["table-column-handle", "table-menu-column-delete"], "| B |\n| --- |\n| 2 |\n| 4 |\n"),
        (1, 1, ["table-column-handle", "table-menu-align-left"], "| A | B |\n| --- | :--- |\n| 1 | 2 |\n| 3 | 4 |\n"),
        (1, 1, ["table-column-handle", "table-menu-align-center"], "| A | B |\n| --- | :---: |\n| 1 | 2 |\n| 3 | 4 |\n"),
        (1, 0, ["table-column-handle", "table-menu-align-right"], "| A | B |\n| ---: | --- |\n| 1 | 2 |\n| 3 | 4 |\n"),
        (1, 0, ["table-row-handle", "table-menu-table-delete"], "\n"),
    ]

    @Test func tableOperationsEditSaveReloadAndUndo() async throws {
        let harness = EditingHarness()
        harness.window.makeKeyAndOrderFront(nil)
        defer { harness.window.orderOut(nil) }
        for operation in Self.operations {
            try await harness.load(Self.table)
            try await hover(row: operation.row, column: operation.column, in: harness)
            for id in operation.clicks { try await click(id, in: harness) }
            let edited = try await markdown(harness)
            #expect(edited == operation.expected, "\(operation.clicks)")
            #expect(try await harness.evaluate("String(tableMenu.hidden);") == "true")
            // A real Command-Z restores the table.
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: harness.window.windowNumber, context: nil,
                characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6
            ))
            if !harness.webView.performKeyEquivalent(with: event) { harness.webView.keyDown(with: event) }
            try await harness.waitForJavaScript("tableUndo.length === 0")
            #expect(try await markdown(harness) == Self.table, "undo \(operation.clicks)")
            if operation.expected != "\n" {
                try await harness.load(edited)
                #expect(try await markdown(harness) == edited)
            }
        }
    }

    @Test func tableControlsFollowTheMouse() async throws {
        let harness = EditingHarness()
        try await harness.load("Intro\n\n" + Self.table + "\nOutro")
        #expect(try await harness.evaluate("String(rowHandle.hidden);") == "true")
        try await hover(row: 0, column: 0, in: harness)
        try await click("table-row-handle", in: harness)
        // Markdown tables need their header row.
        #expect(try await harness.evaluate("String(!document.getElementById('table-menu-row-delete'));") == "true")
        _ = try await harness.evaluate("closeTableMenu(); 'done';")
        try await hover(row: 1, column: 1, in: harness)
        try await click("table-column-handle", in: harness)
        try await harness.snapshot("table-menu")
        _ = try await harness.evaluate("""
            editor.querySelector('p').dispatchEvent(new MouseEvent('mousedown', {bubbles:true}));
            editor.dispatchEvent(new MouseEvent('mousemove', {bubbles:true, clientX:5, clientY:600})); 'done';
            """)
        #expect(try await harness.evaluate("String(tableMenu.hidden && tableTools.every(tool => tool.hidden));") == "true")
    }

    @Test func columnAlignmentSurvivesEditingAndReachesNewCells() async throws {
        let harness = EditingHarness()
        let source = "| L | C | R | D |\n| :--- | :---: | ---: | --- |\n| 1 | 2 | 3 | 4 |\n"
        try await harness.load(source)
        #expect(try await markdown(harness) == source)
        let shown = "Array.from(editor.querySelector('table').rows[2 - OFFSET].cells).map(cell => getComputedStyle(cell).textAlign).join(' ');"
        #expect(try await harness.evaluate(shown.replacingOccurrences(of: "OFFSET", with: "1")) == "left center right left")
        try await hover(row: 1, column: 1, in: harness)
        try await click("table-add-row", in: harness)
        #expect(try await harness.evaluate(shown.replacingOccurrences(of: "OFFSET", with: "0")) == "left center right left")
        // The active choice is checked, and choosing it again clears it.
        try await hover(row: 1, column: 1, in: harness)
        try await click("table-column-handle", in: harness)
        #expect(try await harness.evaluate("tableMenu.querySelector('[aria-checked=true]').id;") == "table-menu-align-center")
        try await harness.snapshot("align-menu")
        try await click("table-menu-align-center", in: harness)
        #expect(try await markdown(harness).contains("| :--- | --- | ---: | --- |"))
    }

    private func tokens(_ code: String, _ language: String, in harness: EditingHarness) async throws -> String {
        let payload = String(decoding: try JSONEncoder().encode([code, language]), as: UTF8.self)
        return try await harness.evaluate("""
            (([text, language]) => codeTokens(text, language).map(t => t.kind + ':' + text.slice(t.start, t.end)).join('|'))(\(payload));
            """)
    }

    @Test func codeTokensMatchTheLanguage() async throws {
        let harness = EditingHarness()
        try await harness.load("x")
        let cases: [(String, String, String)] = [
            ("let n = 42 // if", "swift", "keyword:let|number:42|comment:// if"),
            ("func go(a: Int) { \"let\" }", "swift", "keyword:func|function:go|type:Int|string:\"let\""),
            ("def f(): # no\n  return None", "python", "keyword:def|function:f|comment:# no|keyword:return|number:None"),
            ("SELECT id FROM t -- x", "sql", "keyword:SELECT|keyword:FROM|comment:-- x"),
            ("{\"a\": \"b\", \"c\": true}", "json", "property:\"a\"|string:\"b\"|property:\"c\"|number:true"),
            ("<a href=\"x\">it's</a>", "html", "keyword:<a|property:href|string:\"x\"|keyword:>|keyword:</a|keyword:>"),
            (".a { color: #fff; }", "css", "type:.a|property:color|number:#fff"),
            ("name: 3 # c", "yaml", "property:name|number:3|comment:# c"),
            ("echo $#", "bash", "keyword:echo"),
            ("+a\n-b\n c", "diff", "string:+a|deleted:-b"),
            ("let a = 1", "", ""),
            ("let a = 1", "unknown", ""),
        ]
        for (code, language, expected) in cases {
            #expect(try await tokens(code, language, in: harness) == expected, "\(language)")
        }
    }

    private let painted = "String(codeTokenKinds.reduce((sum, kind) => sum + codeHighlights[kind].size, 0));"

    @Test func codeColorsSwitchWithoutTouchingTheDocument() async throws {
        let harness = EditingHarness()
        let source = "```swift\nstruct Greeting {\n    let name: String // who\n    func message() -> String { \"Hello, \\(name)!\" }\n    let count = 42\n}\n```\n"
        try await harness.load(source)
        let html = try await harness.evaluate("editor.innerHTML;")
        try await harness.waitForJavaScript("codeHighlights.keyword.size === 4")
        _ = try await harness.evaluate("markvSetCodeHighlight(false); 'done';")
        #expect(try await harness.evaluate(painted) == "0")
        _ = try await harness.evaluate("markvSetCodeHighlight(true); 'done';")
        #expect(try await harness.evaluate("String(codeHighlights.keyword.size);") == "4")
        #expect(try await harness.evaluate("editor.innerHTML;") == html)
        #expect(try await markdown(harness) == source)
        // The language picker rewrites the fence and recolors.
        _ = try await harness.evaluate("""
            (() => { const picker = document.querySelector('.code-language'); picker.value = ''; picker.dispatchEvent(new Event('change')); return 'done'; })();
            """)
        #expect(try await harness.evaluate(painted) == "0")
        #expect(try await markdown(harness) == source.replacingOccurrences(of: "```swift", with: "```"))
    }

    /// Counts clearly colored pixels in an exported PDF.
    private func coloredPixels(_ harness: EditingHarness) async throws -> Int {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let result: Result<URL, Error> = await withCheckedContinuation { continuation in
            MarkvPDFExporter.export(harness.webView, to: url) { continuation.resume(returning: $0) }
        }
        _ = try result.get()
        let image = try #require(NSImage(contentsOf: url))
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        var count = 0
        for x in 0..<bitmap.pixelsWide { for y in 0..<min(300, bitmap.pixelsHigh) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            let parts = [color.redComponent, color.greenComponent, color.blueComponent]
            if parts.max()! - parts.min()! > 0.25 { count += 1 }
        } }
        return count
    }

    @Test func exportedPDFFollowsTheSwitch() async throws {
        let harness = EditingHarness()
        harness.window.orderFront(nil)
        defer { harness.window.orderOut(nil) }
        try await harness.load("```swift\nstruct Greeting { let name: String }\nfunc message() { \"Hello\" }\n```\n")
        try await harness.waitForJavaScript("codeHighlights.keyword.size > 0")
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await coloredPixels(harness) > 20)
        _ = try await harness.evaluate("markvSetCodeHighlight(false); 'done';")
        #expect(try await coloredPixels(harness) == 0)
    }

    @Test func pastingIntoCodeKeepsLinesAsPlainText() async throws {
        let harness = EditingHarness()
        try await harness.load("```swift\nlet a = 1\nlet b = 2\n```\n")
        _ = try await harness.evaluate(#"""
            (() => {
              const range = document.createRange(); range.setStart(editor.querySelector('code').firstChild, 9); range.collapse(true);
              getSelection().removeAllRanges(); getSelection().addRange(range); editor.focus();
              const data = new DataTransfer();
              data.setData('text/plain', '\nx <b>\n\n  y');
              data.setData('text/html', '<p>x</p><p>y</p>');
              editor.querySelector('code').dispatchEvent(new ClipboardEvent('paste', {bubbles:true, cancelable:true, clipboardData:data}));
              return 'done';
            })();
            """#)
        #expect(try await markdown(harness) == "```swift\nlet a = 1\nx <b>\n\n  y\nlet b = 2\n```\n")
    }

    @Test func commandEnterLeavesACodeBlockAtTheEnd() async throws {
        let harness = EditingHarness()
        try await harness.load("```\na\n```\n")
        _ = try await harness.evaluate("""
            placeCaretAtEnd(editor.querySelector('code'));
            editor.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', metaKey:true, bubbles:true, cancelable:true}));
            document.execCommand('insertText', false, 'after'); 'done';
            """)
        #expect(try await markdown(harness) == "```\na\n```\n\nafter\n")
    }

    /// Counts clearly colored pixels on screen, in the top-left where the code is.
    private func screenColors(_ harness: EditingHarness) async throws -> Int {
        let image = try await harness.webView.takeSnapshot(configuration: nil)
        let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let scale = bitmap.pixelsWide / Int(harness.webView.bounds.width)
        var count = 0
        for x in 0..<(600 * scale) { for y in 0..<(170 * scale) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            let parts = [color.redComponent, color.greenComponent, color.blueComponent]
            if parts.max()! - parts.min()! > 0.25 { count += 1 }
        } }
        return count
    }

    private func waitForColors(_ harness: EditingHarness, _ matches: (Int) -> Bool) async throws -> Int {
        var count = 0
        for _ in 0..<20 {
            count = try await screenColors(harness)
            if matches(count) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        return count
    }

    @Test func colorsRepaintOnScreen() async throws {
        let harness = EditingHarness()
        harness.window.makeKeyAndOrderFront(nil)
        defer { harness.window.orderOut(nil) }
        try await harness.load("```swift\nstruct Greeting {\n    let name: String // who\n    func message() -> String { \"Hello\" }\n}\n```\n")
        let loaded = try await waitForColors(harness) { $0 > 100 }
        #expect(loaded > 100)
        try await harness.snapshot("code-colors")
        _ = try await harness.evaluate("markvSetCodeHighlight(false); 'done';")
        #expect(try await waitForColors(harness) { $0 == 0 } == 0)
        _ = try await harness.evaluate("markvSetCodeHighlight(true); 'done';")
        #expect(try await waitForColors(harness) { $0 > 100 } > 100)
        // Editing keeps the colors.
        _ = try await harness.evaluate("""
            placeCaretAtEnd(editor.querySelector('code')); document.execCommand('insertText', false, ' let x = 1'); 'done';
            """)
        #expect(try await waitForColors(harness) { $0 > loaded } > loaded)
    }
}
