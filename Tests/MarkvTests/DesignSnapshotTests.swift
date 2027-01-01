import AppKit
import Foundation
import SwiftUI
import Testing
import WebKit
@testable import Markv

// Renders the editor and window chrome to PNGs for visual review.
// Runs only when MARKV_EDITING_SNAPSHOTS points at an output folder.

private let snapshotFolder = ProcessInfo.processInfo.environment["MARKV_EDITING_SNAPSHOTS"]

private let sampleDocument = """
    # Writing in MarkV

    A calm place for **Markdown**, with *live* preview, `inline code` and [links](https://example.com).

    ## A list of things

    - Headings, quotes and lists
    - [x] Tasks you finished
    - [ ] Tasks still open

    > Simplicity is the ultimate sophistication.

    ```swift
    let greeting = "Hello"
    print(greeting)
    ```

    | Shortcut | Action |
    | --- | --- |
    | ⌘1 | Heading 1 |
    | ⌘/ | Source mode |

    ---

    That is all.
    """

@Suite(.serialized, .enabled(if: snapshotFolder != nil)) @MainActor struct DesignSnapshotTests {
    @Test(arguments: ["white", "khaki"])
    func editorSurface(_ theme: String) async throws {
        let harness = EditingHarness()
        harness.window.setContentSize(NSSize(width: 900, height: 1250))
        harness.webView.frame = CGRect(x: 0, y: 0, width: 900, height: 1250)
        try await harness.load(sampleDocument)
        _ = try await harness.evaluate("""
            document.documentElement.dataset.theme = '\(theme)';
            placeCaretAtEnd(editor.querySelector('strong').firstChild); 'done';
            """)
        try await Task.sleep(for: .milliseconds(150))
        try await harness.snapshot("editor-\(theme)")
    }

    @Test func settingsPanel() throws {
        let defaults = UserDefaults(suiteName: "MarkvSettingsSnapshot")!
        let model = AppModel(defaults: defaults, restoreLastFolder: false)
        let hosting = NSHostingView(rootView: AppearanceSettingsView().environmentObject(model))
        hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.height > 300 && hosting.fittingSize.height < 700)
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: try #require(snapshotFolder)).appendingPathComponent("settings.png"))
    }

    @Test(arguments: [false, true])
    func windowChrome(_ sidebar: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Writing in MarkV.md")
        try sampleDocument.write(to: file, atomically: true, encoding: .utf8)
        try "# Notes\n\nShort note.".write(to: folder.appendingPathComponent("Notes.md"), atomically: true, encoding: .utf8)

        let suite = "MarkvSnapshot.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        UserDefaults.standard.set(sidebar, forKey: MarkvViewPreferences.sidebarVisible)
        defer { UserDefaults.standard.removeObject(forKey: MarkvViewPreferences.sidebarVisible) }
        let model = AppModel(defaults: defaults, restoreLastFolder: false)
        model.openDirectory(folder)
        model.openFile(file)

        let hosting = NSHostingView(rootView: ContentView().environmentObject(model))
        hosting.frame = CGRect(x: 0, y: 0, width: 1100, height: 720)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(1500))
        let directory = try #require(snapshotFolder)
        let windowID = CGWindowID(window.windowNumber)
        if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, windowID, [.boundsIgnoreFraming]) {
            let bitmap = NSBitmapImageRep(cgImage: image)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("window-sidebar-\(sidebar).png"))
        }
        do {
            let renderer = ImageRenderer(content: ContentView(sidebarOnly: true).environmentObject(model))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("sidebar-files.png"))
            }
        }
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("chrome-sidebar-\(sidebar).png"))
    }
}
