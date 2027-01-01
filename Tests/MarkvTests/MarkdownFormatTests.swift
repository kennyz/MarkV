import Foundation
import Testing
@testable import Markv

// A corpus of Markdown formats the editor supports. Each case is written in the
// canonical form the editor saves, so loading it into the WYSIWYG editor and
// serializing it again must reproduce the source byte for byte.
struct MarkdownFormatCase: CustomTestStringConvertible, Sendable {
    let name: String
    let markdown: String
    /// A CSS selector that must exist in the editor after loading.
    let selector: String

    var testDescription: String { name }

    static let corpus: [MarkdownFormatCase] = [
        .init(name: "heading 1", markdown: "# Title\n", selector: "h1"),
        .init(name: "heading 2", markdown: "## Section\n", selector: "h2"),
        .init(name: "heading 3", markdown: "### Subsection\n", selector: "h3"),
        .init(name: "heading 4", markdown: "#### Level four\n", selector: "h4"),
        .init(name: "heading 5", markdown: "##### Level five\n", selector: "h5"),
        .init(name: "heading 6", markdown: "###### Level six\n", selector: "h6"),
        .init(name: "heading with inline", markdown: "## Hello **bold** and `code`\n", selector: "h2 strong + code"),
        .init(name: "paragraph", markdown: "Plain paragraph text.\n", selector: "p"),
        .init(name: "two paragraphs", markdown: "First paragraph.\n\nSecond paragraph.\n", selector: "p + p"),
        .init(name: "bold", markdown: "Some **bold** text.\n", selector: "p strong"),
        .init(name: "italic", markdown: "Some *italic* text.\n", selector: "p em"),
        .init(name: "bold italic", markdown: "Some ***both*** text.\n", selector: "strong em, em strong"),
        .init(name: "strikethrough", markdown: "Some ~~removed~~ text.\n", selector: "p del"),
        .init(name: "inline code", markdown: "Run `swift test` now.\n", selector: "p code"),
        .init(name: "inline code with markup", markdown: "Literal `**not bold**` here.\n", selector: "p code"),
        .init(name: "link", markdown: "Visit [Example](https://example.com) today.\n", selector: "a[href='https://example.com']"),
        .init(name: "link with query", markdown: "See [docs](https://example.com/a?b=1&c=2).\n", selector: "a"),
        .init(name: "bold link", markdown: "Go to **[Home](https://example.com)**.\n", selector: "strong a"),
        .init(name: "image", markdown: "![Diagram](images/diagram.png)\n", selector: "img[alt='Diagram']"),
        .init(name: "remote image", markdown: "![Logo](https://example.com/logo.png)\n", selector: "img"),
        .init(name: "image with space", markdown: "![](images/my%20image.png)\n", selector: "img"),
        .init(name: "blockquote", markdown: "> A useful note.\n", selector: "blockquote p"),
        .init(name: "blockquote two paragraphs", markdown: "> First line.\n>\n> Second line.\n", selector: "blockquote p + p"),
        .init(name: "blockquote with list", markdown: "> - One\n> - Two\n", selector: "blockquote ul li + li"),
        .init(name: "unordered list", markdown: "- Apple\n- Banana\n- Cherry\n", selector: "ul li + li + li"),
        .init(name: "ordered list", markdown: "1. First\n2. Second\n3. Third\n", selector: "ol li + li + li"),
        .init(name: "ordered list start", markdown: "5. Fifth\n6. Sixth\n", selector: "ol[start='5']"),
        .init(name: "task list", markdown: "- [ ] Open task\n- [x] Done task\n", selector: "ul.task-list input:checked"),
        .init(name: "nested unordered", markdown: "- Parent\n  - Child\n    - Grandchild\n- Sibling\n", selector: "li > ul li > ul"),
        .init(name: "nested ordered in unordered", markdown: "- Steps\n  1. Plan\n  2. Build\n", selector: "li > ol"),
        .init(name: "list with inline", markdown: "- **Bold** item\n- *Italic* item\n- `code` item\n", selector: "li strong"),
        .init(name: "code block", markdown: "```\nplain code\n```\n", selector: "pre code"),
        .init(name: "code block language", markdown: "```swift\nlet a = 1\nlet b = \"<b>\"\n```\n", selector: "pre code.language-swift"),
        .init(name: "code block markdown chars", markdown: "```md\n# not a heading\n- not a list\n**not bold**\n```\n", selector: "pre code"),
        .init(name: "code block indentation", markdown: "```python\ndef f():\n    return 1\n```\n", selector: "pre code"),
        .init(name: "horizontal rule", markdown: "Above\n\n---\n\nBelow\n", selector: "p + hr + p"),
        .init(name: "table", markdown: "| Name | Kind |\n| --- | --- |\n| Markv | App |\n| Swift | Language |\n", selector: "table tbody tr + tr"),
        .init(name: "table inline", markdown: "| Item | Note |\n| --- | --- |\n| **Bold** | `code` |\n", selector: "td strong"),
        .init(name: "table empty cell", markdown: "| A | B |\n| --- | --- |\n| 1 |  |\n", selector: "td"),
        .init(name: "table escaped pipe", markdown: "| Expr | Meaning |\n| --- | --- |\n| a \\| b | or |\n", selector: "td"),
        .init(name: "escaped asterisks", markdown: "Compute 2 \\* 3 \\* 4.\n", selector: "p"),
        .init(name: "escaped underscores", markdown: "Use \\_private\\_ names.\n", selector: "p"),
        .init(name: "snake case", markdown: "Call snake_case_name here.\n", selector: "p"),
        .init(name: "escaped backticks", markdown: "A literal \\` backtick.\n", selector: "p"),
        .init(name: "hard line break", markdown: "First line  \nSecond line\n", selector: "p br"),
        .init(name: "escaped heading marker", markdown: "\\# Not a heading\n", selector: "p"),
        .init(name: "escaped list marker", markdown: "\\- Not a list\n", selector: "p"),
        .init(name: "escaped ordered marker", markdown: "2026\\. A year\n", selector: "p"),
        .init(name: "escaped quote marker", markdown: "\\> Not a quote\n", selector: "p"),
        .init(name: "escaped link", markdown: "Not \\[a link\\](x)\n", selector: "p"),
        .init(name: "html is text", markdown: "Write &lt;div&gt; literally.\n", selector: "p"),
        .init(name: "chinese", markdown: "# 标题\n\n中文**加粗**和*斜体*。\n\n- 第一项\n- 第二项\n", selector: "h1 + p strong"),
        .init(name: "mixed document", markdown: """
            # Project

            Intro with **bold**, *italic*, ~~strike~~, `code` and [a link](https://example.com).

            ## Tasks

            - [x] Write tests
            - [ ] Ship

            > Remember the users.

            1. Plan
            2. Build

            ```swift
            print("hi")
            ```

            | Col | Val |
            | --- | --- |
            | a | 1 |

            ---

            ![Shot](shot.png)

            """, selector: "h1 ~ h2 ~ .table-wrap table"),
    ]
}

private func markdown(_ harness: EditingHarness) async throws -> String {
    try await harness.evaluate("toMarkdown();")
}

private func jsString(_ value: String) -> String {
    let data = try! JSONSerialization.data(withJSONObject: [value])
    let array = String(decoding: data, as: UTF8.self)
    return String(array.dropFirst().dropLast())
}

// MARK: - Round trip

@Test(arguments: MarkdownFormatCase.corpus)
@MainActor func formatRoundTripsThroughEditor(_ testCase: MarkdownFormatCase) async throws {
    let harness = EditingHarness()
    try await harness.load(testCase.markdown)
    let found = try await harness.evaluate("String(!!editor.querySelector(\(jsString(testCase.selector))));")
    let loadedHTML = try await harness.evaluate("editor.innerHTML;")
    #expect(found == "true", "missing \(testCase.selector) in \(loadedHTML)")
    let saved = try await markdown(harness)
    #expect(saved == testCase.markdown)
    // Saving twice must be stable.
    try await harness.load(saved)
    #expect(try await markdown(harness) == saved)
}

@Test func rendererHandlesEscapesAndIntrawordUnderscores() {
    #expect(MarkdownRenderer.render("2 \\* 3 \\* 4").contains("<p>2 * 3 * 4</p>"))
    #expect(MarkdownRenderer.render("snake_case_name").contains("<p>snake_case_name</p>"))
    #expect(MarkdownRenderer.render("\\_private\\_").contains("<p>_private_</p>"))
    #expect(MarkdownRenderer.render("_real italic_").contains("<em>real italic</em>"))
    #expect(MarkdownRenderer.render("| a \\| b | c |\n| --- | --- |\n| 1 | 2 |").contains("<th>a | b</th>"))
    #expect(MarkdownRenderer.render("> a\n>\n> b") == "<blockquote><p>a</p>\n<p>b</p></blockquote>")
}

// MARK: - Creating formats from the toolbar

private struct ToolbarCase: CustomTestStringConvertible, Sendable {
    let name: String
    let start: String
    /// JavaScript that selects content before the command runs.
    let select: String
    let command: String
    let value: String
    let expected: String
    var testDescription: String { name }
}

private let selectWord = """
    (() => { const text = editor.querySelector('p').firstChild;
      const range = document.createRange(); range.setStart(text, 5); range.setEnd(text, 9);
      const selection = window.getSelection(); selection.removeAllRanges(); selection.addRange(range); editor.focus(); })();
    """
private let caretInParagraph = "placeCaretAtEnd(editor.querySelector('p'));"

private let toolbarCases: [ToolbarCase] = [
    .init(name: "heading 1", start: "Title", select: caretInParagraph, command: "block", value: "h1", expected: "# Title\n"),
    .init(name: "heading 3", start: "Title", select: caretInParagraph, command: "block", value: "h3", expected: "### Title\n"),
    .init(name: "heading 6", start: "Title", select: caretInParagraph, command: "block", value: "h6", expected: "###### Title\n"),
    .init(name: "quote", start: "Wisdom", select: caretInParagraph, command: "block", value: "blockquote", expected: "> Wisdom\n"),
    .init(name: "code block", start: "let x = 1", select: caretInParagraph, command: "block", value: "pre", expected: "```\nlet x = 1\n```\n"),
    .init(name: "bold", start: "Some word here", select: selectWord, command: "bold", value: "", expected: "Some **word** here\n"),
    .init(name: "italic", start: "Some word here", select: selectWord, command: "italic", value: "", expected: "Some *word* here\n"),
    .init(name: "strike", start: "Some word here", select: selectWord, command: "strike", value: "", expected: "Some ~~word~~ here\n"),
    .init(name: "inline code", start: "Some word here", select: selectWord, command: "inlineCode", value: "", expected: "Some `word` here\n"),
    .init(name: "link", start: "Some word here", select: "window.prompt = () => 'https://example.com';" + selectWord, command: "link", value: "", expected: "Some [word](https://example.com) here\n"),
    .init(name: "unordered list", start: "Item", select: caretInParagraph, command: "unorderedList", value: "", expected: "- Item\n"),
    .init(name: "ordered list", start: "Item", select: caretInParagraph, command: "orderedList", value: "", expected: "1. Item\n"),
    .init(name: "task list", start: "", select: caretInParagraph, command: "taskList", value: "", expected: "- [ ] Task\n"),
    .init(name: "horizontal rule", start: "Above", select: caretInParagraph, command: "horizontalRule", value: "", expected: "Above\n\n---\n"),
    .init(name: "table", start: "", select: caretInParagraph, command: "table", value: "", expected: "| Column 1 | Column 2 | Column 3 |\n| --- | --- | --- |\n| Value | Value | Value |\n| Value | Value | Value |\n"),
    .init(name: "image", start: "", select: "window.prompt = () => 'images/pic one.png';" + caretInParagraph, command: "image", value: "", expected: "![](images/pic%20one.png)\n"),
]

@Test(arguments: toolbarCases)
@MainActor private func toolbarCreatesFormat(_ testCase: ToolbarCase) async throws {
    let harness = EditingHarness()
    try await harness.load(testCase.start)
    _ = try await harness.evaluate("document.documentElement.dataset.language = 'en'; \(testCase.select) 'done';")
    _ = try await harness.evaluate("markvCommand(\(jsString(testCase.command)), \(jsString(testCase.value))); 'done';")
    let saved = try await markdown(harness)
    let html = try await harness.evaluate("editor.innerHTML;")
    #expect(saved == testCase.expected, "html: \(html)")
    try await harness.load(saved)
    #expect(try await markdown(harness) == saved)
}

// MARK: - Creating formats by typing Markdown

private struct TypingCase: CustomTestStringConvertible, Sendable {
    let name: String
    let prefix: String
    let text: String
    let expected: String
    var testDescription: String { name }
}

private let typingCases: [TypingCase] = [
    .init(name: "# heading", prefix: "# ", text: "Typed heading", expected: "# Typed heading\n"),
    .init(name: "### heading", prefix: "### ", text: "Third", expected: "### Third\n"),
    .init(name: "> quote", prefix: "> ", text: "Quoted", expected: "> Quoted\n"),
    .init(name: "- bullet", prefix: "- ", text: "Bullet", expected: "- Bullet\n"),
    .init(name: "* bullet", prefix: "* ", text: "Star", expected: "- Star\n"),
    .init(name: "1. ordered", prefix: "1. ", text: "Numbered", expected: "1. Numbered\n"),
    .init(name: "- [ ] task", prefix: "- [ ] ", text: "Todo", expected: "- [ ] Todo\n"),
    .init(name: "- [x] task", prefix: "- [x] ", text: "Finished", expected: "- [x] Finished\n"),
]

@Test(arguments: typingCases)
@MainActor private func typingMarkdownShortcutCreatesFormat(_ testCase: TypingCase) async throws {
    let harness = EditingHarness()
    try await harness.load("")
    _ = try await harness.evaluate("placeCaretAtEnd(editor.querySelector('p')); 'done';")
    for character in testCase.prefix {
        _ = try await harness.evaluate("document.execCommand('insertText', false, \(jsString(String(character)))); 'done';")
    }
    _ = try await harness.evaluate("document.execCommand('insertText', false, \(jsString(testCase.text))); 'done';")
    let saved = try await markdown(harness)
    let html = try await harness.evaluate("editor.innerHTML;")
    #expect(saved == testCase.expected, "html: \(html)")
}

@Test @MainActor func typingCodeFenceThenEnterCreatesCodeBlock() async throws {
    let harness = EditingHarness()
    try await harness.load("")
    _ = try await harness.evaluate("""
        placeCaretAtEnd(editor.querySelector('p'));
        document.execCommand('insertText', false, '```js');
        document.execCommand('insertParagraph');
        document.execCommand('insertText', false, 'const a = 1;');
        'done';
        """)
    #expect(try await markdown(harness) == "```js\nconst a = 1;\n```\n")
}

@Test @MainActor func typingAfterListItemEnterContinuesList() async throws {
    let harness = EditingHarness()
    try await harness.load("- First")
    _ = try await harness.evaluate("""
        placeCaretAtEnd(editor.querySelector('li'));
        document.execCommand('insertParagraph');
        document.execCommand('insertText', false, 'Second');
        'done';
        """)
    #expect(try await markdown(harness) == "- First\n- Second\n")
}

// MARK: - Editing existing formats

private struct EditCase: CustomTestStringConvertible, Sendable {
    let name: String
    let start: String
    let script: String
    let expected: String
    var testDescription: String { name }
}

private let editCases: [EditCase] = [
    .init(name: "append to heading", start: "## Title",
          script: "placeCaretAtEnd(editor.querySelector('h2')); document.execCommand('insertText', false, ' more');",
          expected: "## Title more\n"),
    .init(name: "change heading level", start: "## Title",
          script: "placeCaretAtEnd(editor.querySelector('h2')); markvCommand('block', 'h4');",
          expected: "#### Title\n"),
    .init(name: "heading to paragraph", start: "# Title",
          script: "placeCaretAtEnd(editor.querySelector('h1')); markvCommand('block', 'p');",
          expected: "Title\n"),
    .init(name: "type inside bold", start: "A **bold** word",
          script: "placeCaretAtEnd(editor.querySelector('strong')); document.execCommand('insertText', false, 'er');",
          expected: "A **bolder** word\n"),
    .init(name: "remove bold", start: "A **bold** word",
          script: """
            const range = document.createRange(); range.selectNodeContents(editor.querySelector('strong'));
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); markvCommand('bold', '');
            """,
          expected: "A bold word\n"),
    .init(name: "remove italic", start: "An *italic* word",
          script: """
            const range = document.createRange(); range.selectNodeContents(editor.querySelector('em'));
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); markvCommand('italic', '');
            """,
          expected: "An italic word\n"),
    .init(name: "edit link text", start: "See [docs](https://example.com).",
          script: """
            const range = document.createRange(); range.setStart(editor.querySelector('a').firstChild, 2); range.collapse(true);
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); editor.focus();
            document.execCommand('insertText', false, 'XX');
            """,
          expected: "See [doXXcs](https://example.com).\n"),
    .init(name: "edit inline code", start: "Run `swift` now",
          script: "placeCaretAtEnd(editor.querySelector('code')); document.execCommand('insertText', false, ' test');",
          expected: "Run `swift test` now\n"),
    .init(name: "edit quote", start: "> Note",
          script: "placeCaretAtEnd(editor.querySelector('blockquote p')); document.execCommand('insertText', false, ' well');",
          expected: "> Note well\n"),
    .init(name: "edit list item", start: "- One\n- Two",
          script: "placeCaretAtEnd(editor.querySelectorAll('li')[1]); document.execCommand('insertText', false, ' more');",
          expected: "- One\n- Two more\n"),
    .init(name: "unordered to ordered", start: "- One\n- Two",
          script: """
            const range = document.createRange(); range.setStartBefore(editor.querySelector('ul')); range.setEndAfter(editor.querySelector('ul'));
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); markvCommand('orderedList', '');
            """,
          expected: "1. One\n2. Two\n"),
    .init(name: "check task", start: "- [ ] Open",
          script: "editor.querySelector('input').click();",
          expected: "- [x] Open\n"),
    .init(name: "uncheck task", start: "- [x] Done",
          script: "editor.querySelector('input').click();",
          expected: "- [ ] Done\n"),
    .init(name: "edit task text", start: "- [ ] Open",
          script: "placeCaretAtEnd(editor.querySelector('li')); document.execCommand('insertText', false, ' now');",
          expected: "- [ ] Open now\n"),
    .init(name: "edit nested item", start: "- Parent\n  - Child",
          script: "placeCaretAtEnd(editor.querySelector('li li')); document.execCommand('insertText', false, ' two');",
          expected: "- Parent\n  - Child two\n"),
    .init(name: "edit code block", start: "```swift\nlet a = 1\n```",
          script: "placeCaretAtEnd(editor.querySelector('code')); document.execCommand('insertText', false, '0');",
          expected: "```swift\nlet a = 10\n```\n"),
    .init(name: "edit table cell", start: "| A | B |\n| --- | --- |\n| 1 | 2 |",
          script: "placeCaretAtEnd(editor.querySelectorAll('td')[1]); document.execCommand('insertText', false, '3');",
          expected: "| A | B |\n| --- | --- |\n| 1 | 23 |\n"),
    .init(name: "type pipe in table cell", start: "| A | B |\n| --- | --- |\n| 1 | 2 |",
          script: "placeCaretAtEnd(editor.querySelectorAll('td')[0]); document.execCommand('insertText', false, ' | x');",
          expected: "| A | B |\n| --- | --- |\n| 1 \\| x | 2 |\n"),
    .init(name: "type literal asterisks", start: "Math",
          script: "placeCaretAtEnd(editor.querySelector('p')); document.execCommand('insertText', false, ' 2*3*4');",
          expected: "Math 2\\*3\\*4\n"),
    .init(name: "type literal backtick", start: "Tick",
          script: "placeCaretAtEnd(editor.querySelector('p')); document.execCommand('insertText', false, ' `x`');",
          expected: "Tick \\`x\\`\n"),
    .init(name: "type literal brackets", start: "Link",
          script: "placeCaretAtEnd(editor.querySelector('p')); document.execCommand('insertText', false, ' [a](b)');",
          expected: "Link \\[a\\](b)\n"),
    .init(name: "type literal hash at start", start: "",
          script: "placeCaretAtEnd(editor.querySelector('p')); document.execCommand('insertText', false, '#hashtag');",
          expected: "#hashtag\n"),
    .init(name: "shift-enter line break", start: "First",
          script: "placeCaretAtEnd(editor.querySelector('p')); document.execCommand('insertLineBreak'); document.execCommand('insertText', false, 'Second');",
          expected: "First  \nSecond\n"),
    .init(name: "type underscores", start: "Name",
          script: "placeCaretAtEnd(editor.querySelector('p')); document.execCommand('insertText', false, ' snake_case and _x_');",
          expected: "Name snake_case and \\_x\\_\n"),
    .init(name: "split paragraph", start: "Hello world",
          script: """
            const range = document.createRange(); range.setStart(editor.querySelector('p').firstChild, 5); range.collapse(true);
            window.getSelection().removeAllRanges(); window.getSelection().addRange(range); editor.focus();
            document.execCommand('insertParagraph');
            """,
          expected: "Hello\n\nworld\n"),
    .init(name: "delete horizontal rule", start: "Above\n\n---\n\nBelow",
          script: "editor.querySelector('hr').remove();",
          expected: "Above\n\nBelow\n"),
]

@Test(arguments: editCases)
@MainActor private func editingFormatPreservesMarkdown(_ testCase: EditCase) async throws {
    let harness = EditingHarness()
    try await harness.load(testCase.start)
    _ = try await harness.evaluate("\(testCase.script) 'done';")
    let saved = try await markdown(harness)
    let html = try await harness.evaluate("editor.innerHTML;")
    #expect(saved == testCase.expected, "html: \(html)")
    // What was saved must load back to the same document.
    try await harness.load(saved)
    #expect(try await markdown(harness) == saved)
}
