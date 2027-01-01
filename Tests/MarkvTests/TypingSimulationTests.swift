import AppKit
import Foundation
import Testing
import WebKit
@testable import Markv

// Simulates writing with real macOS key events sent to the web view, so WebKit's
// own editing behavior (not just execCommand) is exercised.

@MainActor
private func press(_ characters: String, keyCode: UInt16, in harness: EditingHarness) async throws {
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: harness.window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
        if type == .keyDown { harness.webView.keyDown(with: event) } else { harness.webView.keyUp(with: event) }
    }
    try await Task.sleep(for: .milliseconds(25))
}

@MainActor
private func type(_ text: String, in harness: EditingHarness) async throws {
    for character in text {
        let string = String(character)
        try await press(string, keyCode: string == "\r" ? 36 : 0, in: harness)
    }
    // Let WebKit finish handling the last keystrokes before inspecting the document.
    _ = try await harness.evaluate("'settled';")
    try await Task.sleep(for: .milliseconds(100))
}

@MainActor
private func backspace(_ count: Int, in harness: EditingHarness) async throws {
    for _ in 0..<count { try await press("\u{7F}", keyCode: 51, in: harness) }
}

enum TypingStart: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case newEmptyDocument
    case backspaceEverything
    case selectAllAndDelete
    case caretAfterLastBlock

    var testDescription: String { rawValue }
}

@MainActor
private func prepare(_ start: TypingStart) async throws -> EditingHarness {
    let harness = EditingHarness()
    harness.window.makeKeyAndOrderFront(nil)
    switch start {
    case .newEmptyDocument:
        try await harness.load("")
        _ = try await harness.evaluate("placeCaretAtEnd(editor.querySelector('p')); 'done';")
    case .backspaceEverything:
        try await harness.load("Old text\n\n- old item")
        _ = try await harness.evaluate("placeCaretAtEnd(editor.lastElementChild); 'done';")
        try await backspace(30, in: harness)
        #expect(try await harness.evaluate("String(editor.querySelectorAll('p,li').length <= 1);") == "true")
    case .selectAllAndDelete:
        try await harness.load("Old text\n\n- old item")
        _ = try await harness.evaluate("editor.focus(); document.execCommand('selectAll'); 'done';")
        try await backspace(1, in: harness)
    case .caretAfterLastBlock:
        try await harness.load("")
        _ = try await harness.evaluate("""
            const range = document.createRange(); range.setStart(editor, editor.childNodes.length); range.collapse(true);
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); editor.focus(); 'done';
            """)
    }
    return harness
}

@Suite(.serialized) @MainActor struct TypingSimulationTests {
    @Test(arguments: TypingStart.allCases)
    func typingHeadingAndListConvertsFromAnyEmptyState(_ start: TypingStart) async throws {
        let harness = try await prepare(start)
        defer { harness.window.orderOut(nil) }
        try await type("# hello\r- Good\rLi", in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("editor.querySelector('h1')?.textContent || '';") == "hello", "html: \(html)")
        #expect(try await harness.evaluate("String(editor.querySelectorAll('ul > li').length);") == "2", "html: \(html)")
        #expect(try await harness.evaluate("toMarkdown();") == "# hello\n\n- Good\n- Li\n")
    }

    @Test(arguments: TypingStart.allCases)
    func typingPlainTextFromAnyEmptyStateStaysInParagraph(_ start: TypingStart) async throws {
        let harness = try await prepare(start)
        defer { harness.window.orderOut(nil) }
        try await type("Hello world", in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("editor.querySelector('p')?.textContent || '';") == "Hello world", "html: \(html)")
        #expect(try await harness.evaluate("toMarkdown();") == "Hello world\n")
    }

    @Test func typingAFullDocumentWithKeystrokes() async throws {
        let harness = try await prepare(.backspaceEverything)
        defer { harness.window.orderOut(nil) }
        try await type("# Title\rIntro text\r## Part\r> Quote\r\r1. One\rTwo\r\r- [ ] Task", in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("toMarkdown();") == "# Title\n\nIntro text\n\n## Part\n\n> Quote\n\n1. One\n2. Two\n\n- [ ] Task\n", "html: \(html)")
    }

    // MARK: Typora-style live conversion

    nonisolated static let inlineCases: [(typed: String, markdown: String, selector: String)] = [
        ("Say **bold** now", "Say **bold** now\n", "p > strong"),
        ("Say __bold__ now", "Say **bold** now\n", "p > strong"),
        ("Say *soft* now", "Say *soft* now\n", "p > em"),
        ("Say _soft_ now", "Say *soft* now\n", "p > em"),
        ("Say ~~gone~~ now", "Say ~~gone~~ now\n", "p > del"),
        ("Run `make` now", "Run `make` now\n", "p > code"),
        ("2 * 3 * 4", "2 \\* 3 \\* 4\n", "p"),
        ("snake_case_name", "snake_case_name\n", "p"),
    ]

    @Test(arguments: 0..<inlineCases.count)
    func typingInlineMarkdownConvertsWhenClosed(_ index: Int) async throws {
        let testCase = Self.inlineCases[index]
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type(testCase.typed, in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("String(!!editor.querySelector('\(testCase.selector)'));") == "true", "html: \(html)")
        #expect(try await harness.evaluate("toMarkdown();") == testCase.markdown, "html: \(html)")
    }

    @Test func typingThreeDashesThenEnterMakesARule() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("Above\r---\rBelow", in: harness)
        #expect(try await harness.evaluate("toMarkdown();") == "Above\n\n---\n\nBelow\n")
    }

    @Test func typingATableRowThenEnterMakesATable() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("| Name | Kind |\rMarkV", in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("toMarkdown();") == "| Name | Kind |\n| --- | --- |\n| MarkV |  |\n", "html: \(html)")
    }

    @Test func enterInTaskListContinuesTasksAndEmptyTaskLeavesList() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("- [ ] One\rTwo\r\rAfter", in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("toMarkdown();") == "- [ ] One\n- [ ] Two\n\nAfter\n", "html: \(html)")
    }

    @Test func addingSpaceAfterHashBeforeTextMakesAHeading() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("##hello", in: harness)
        _ = try await harness.evaluate("""
            const range = document.createRange(); range.setStart(editor.querySelector('p').firstChild, 2); range.collapse(true);
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); 'done';
            """)
        try await type(" ", in: harness)
        #expect(try await harness.evaluate("editor.querySelector('h2')?.textContent || '';") == "hello")
        try await type("Say ", in: harness)
        #expect(try await harness.evaluate("toMarkdown();") == "## Say hello\n")
    }

    @Test func caretInsideFormattingRevealsMarkersWithoutChangingMarkdown() async throws {
        let harness = EditingHarness()
        try await harness.load("## Title\n\nA **bold** and [link](https://example.com) word")
        _ = try await harness.evaluate("placeCaretAtEnd(editor.querySelector('strong').firstChild); 'done';")
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await harness.evaluate("String(editor.querySelector('strong').classList.contains('md-reveal'));") == "true")
        #expect(try await harness.evaluate("getComputedStyle(editor.querySelector('strong'), '::before').content;") == "\"**\"")
        _ = try await harness.evaluate("placeCaretAtEnd(editor.querySelector('a').firstChild); 'done';")
        try await Task.sleep(for: .milliseconds(50))
        #expect(try await harness.evaluate("String(editor.querySelector('strong').hasAttribute('class'));") == "false")
        #expect(try await harness.evaluate("String(editor.querySelector('a').classList.contains('md-reveal'));") == "true")
        #expect(try await harness.evaluate("toMarkdown();") == "## Title\n\nA **bold** and [link](https://example.com) word\n")
    }
}

// MARK: "/" format menu

@MainActor
private func menuState(_ harness: EditingHarness) async throws -> String {
    try await harness.evaluate("""
        slashMenu.hidden ? 'hidden' : Array.from(slashMenu.children).map(row => row.id.replace('slash-', '')).join(' ');
        """)
}

extension TypingSimulationTests {
    nonisolated static let slashCases: [(query: String, then: String, markdown: String)] = [
        ("h1", "Title", "# Title\n"),
        ("h3", "Part", "### Part\n"),
        ("bullet", "One\rTwo", "- One\n- Two\n"),
        ("number", "One\rTwo", "1. One\n2. Two\n"),
        ("task", "Do it", "- [ ] Do it\n"),
        ("quote", "Wise", "> Wise\n"),
        ("code", "let a = 1", "```\nlet a = 1\n```\n"),
        ("code", "a\rb\r\rc", "```\na\nb\n\nc\n```\n"),
        ("table", "Name", "| Name |  |  |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |\n"),
        ("divider", "After", "---\n\nAfter\n"),
        ("引用", "Wise", "> Wise\n"),
    ]

    @Test(arguments: slashCases)
    func slashMenuInsertsFormat(_ testCase: (query: String, then: String, markdown: String)) async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("/" + testCase.query, in: harness)
        #expect(try await menuState(harness) != "hidden")
        try await type("\r" + testCase.then, in: harness)
        let html = try await harness.evaluate("editor.innerHTML;")
        #expect(try await harness.evaluate("toMarkdown();") == testCase.markdown, "html: \(html)")
        #expect(try await menuState(harness) == "hidden")
    }

    @Test(arguments: TypingStart.allCases)
    func slashMenuOpensFromAnyEmptyState(_ start: TypingStart) async throws {
        let harness = try await prepare(start)
        defer { harness.window.orderOut(nil) }
        try await type("/", in: harness)
        #expect(try await menuState(harness).hasPrefix("h1 h2 h3"))
        try await harness.snapshot("slash-menu")
    }

    @Test func slashMenuKeyboardNavigationAndDismissal() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("/", in: harness)
        try await press("\u{F701}", keyCode: 125, in: harness)
        #expect(try await harness.evaluate("slashMenu.querySelector('.selected').id;") == "slash-h2")
        try await press("\u{F700}", keyCode: 126, in: harness)
        try await press("\u{F700}", keyCode: 126, in: harness)
        #expect(try await harness.evaluate("slashMenu.querySelector('.selected').id;") == "slash-image")
        // No match hides the menu; Backspace brings it back; Escape keeps the text.
        try await type("zz", in: harness)
        #expect(try await menuState(harness) == "hidden")
        try await backspace(2, in: harness)
        #expect(try await menuState(harness) != "hidden")
        try await press("\u{1B}", keyCode: 53, in: harness)
        try await type("x\rnext", in: harness)
        #expect(try await menuState(harness) == "hidden")
        #expect(try await harness.evaluate("toMarkdown();") == "/x\n\nnext\n")
    }

    @Test func slashMenuOnlyOpensAtTheStartOfALine() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("and/", in: harness)
        #expect(try await menuState(harness) == "hidden")
        // The first table cell is the start of a block too, but not of a line.
        try await harness.load("| a | b |\n| --- | --- |\n| c | d |")
        _ = try await harness.evaluate("placeCaretAtStart(editor.querySelector('th')); 'done';")
        try await type("/", in: harness)
        #expect(try await menuState(harness) == "hidden")
    }

    @Test func slashMenuKeepsTextAlreadyOnTheLine() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        for (query, expected) in [("h2", "## Keep **this**\n"), ("quote", "> Keep **this**\n"), ("task", "- [ ] Keep **this**\n")] {
            try await harness.load("Keep **this**")
            _ = try await harness.evaluate("placeCaretAtStart(editor.querySelector('p')); 'done';")
            try await type("/\(query)\r", in: harness)
            #expect(try await harness.evaluate("toMarkdown();") == expected)
        }
    }

    @Test func slashMenuWorksWithTheMouse() async throws {
        let harness = try await prepare(.newEmptyDocument)
        defer { harness.window.orderOut(nil) }
        try await type("/", in: harness)
        _ = try await harness.evaluate("document.getElementById('slash-h2').click(); 'done';")
        try await type("Clicked", in: harness)
        #expect(try await harness.evaluate("toMarkdown();") == "## Clicked\n")
    }
}
