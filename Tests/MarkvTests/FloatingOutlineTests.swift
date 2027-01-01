import Foundation
import Testing
@testable import Markv

@Suite(.serialized) @MainActor struct FloatingOutlineTests {
    private static let longDocument: String = {
        var parts = ["# Title"]
        for index in 1...8 {
            parts.append("## Section \(index)")
            parts.append(Array(repeating: "Paragraph text for scrolling.", count: 40).joined(separator: " "))
        }
        return parts.joined(separator: "\n\n")
    }()

    @Test func outlineFloatsOnTheRightAndStaysFixedWhileScrolling() async throws {
        let harness = EditingHarness()
        try await harness.load(Self.longDocument)
        _ = try await harness.evaluate("markvSetOutlineVisible(true); 'done';")

        let style = try await harness.evaluate("getComputedStyle(outlinePanel).position;")
        #expect(style == "fixed")
        let count = try await harness.evaluate("String(outlineList.querySelectorAll('a').length);")
        #expect(count == "9")
        let before = try await harness.evaluate("JSON.stringify(outlinePanel.getBoundingClientRect());")
        let rightGap = try await harness.evaluate("String(Math.round(document.documentElement.clientWidth - outlinePanel.getBoundingClientRect().right));")
        #expect(rightGap == "16")

        _ = try await harness.evaluate("window.scrollTo(0, 2500); highlightOutline(); 'done';")
        try await Task.sleep(for: .milliseconds(100))
        let scrolled = try await harness.evaluate("String(window.scrollY > 1000);")
        #expect(scrolled == "true")
        let after = try await harness.evaluate("JSON.stringify(outlinePanel.getBoundingClientRect());")
        #expect(before == after)
        let current = try await harness.evaluate("outlineList.querySelector('a.current')?.textContent || '';")
        #expect(current.hasPrefix("Section"))

        // The outline is not part of the document.
        let markdown = try await harness.evaluate("toMarkdown();")
        #expect(markdown.hasPrefix("# Title\n\n## Section 1"))
        #expect(!markdown.contains("大纲"))
        try await harness.snapshot("floating-outline")
    }

    @Test func outlineUpdatesAndCanBeClosed() async throws {
        let harness = EditingHarness()
        try await harness.load("# One\n\ntext")
        _ = try await harness.evaluate("markvSetOutlineVisible(true); 'done';")
        _ = try await harness.evaluate("""
            editor.insertAdjacentHTML('beforeend', '<h2>Two</h2>'); decorateDocument(); 'done';
            """)
        let titles = try await harness.evaluate("Array.from(outlineList.querySelectorAll('a')).map(a => a.textContent).join('|');")
        #expect(titles == "One|Two")

        _ = try await harness.evaluate("document.getElementById('outline-close').click(); 'done';")
        let hidden = try await harness.evaluate("String(outlinePanel.hidden && getComputedStyle(outlinePanel).display === 'none');")
        #expect(hidden == "true")
        _ = try await harness.evaluate("markvSetOutlineVisible(true); 'done';")
        let shown = try await harness.evaluate("String(!outlinePanel.hidden);")
        #expect(shown == "true")
    }

    @Test func outlineHidesInSourceMode() async throws {
        let harness = EditingHarness()
        try await harness.load("# One")
        _ = try await harness.evaluate("markvSetOutlineVisible(true); markvCommand('sourceMode', ''); 'done';")
        try await Task.sleep(for: .milliseconds(50))
        _ = try await harness.evaluate("""
            markvSetContent(editor.innerHTML, '# One', 'white', false, false, 'zh', 17, true); 'done';
            """)
        let display = try await harness.evaluate("getComputedStyle(outlinePanel).display;")
        #expect(display == "none")
    }
}
