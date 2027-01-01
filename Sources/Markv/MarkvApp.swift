import AppKit
import SwiftUI

@main
struct MarkvApp: App {
    @StateObject private var model = AppModel()
    @AppStorage(MarkvViewPreferences.sidebarVisible) private var isSidebarVisible = false
    @AppStorage(MarkvViewPreferences.outlineVisible) private var isOutlineVisible = true
    @AppStorage(MarkvViewPreferences.formattingToolbar) private var showsFormattingToolbar = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 720, minHeight: 480)
                .preferredColorScheme(.light)
        }
        .windowToolbarStyle(.unifiedCompact(showsTitle: true))
        .defaultSize(width: 1100, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(model.text("New Document…")) {
                    model.createEmptyDocument()
                }
                .keyboardShortcut("n", modifiers: .command)

                Divider()

                Button(model.text("Open File…")) {
                    model.chooseFile()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(model.text("Open Folder…")) {
                    model.chooseDirectory()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .saveItem) {
                Button(model.text("Save")) {
                    model.save()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.currentFile == nil || !model.isDirty)

                Button(model.text("Rename…")) {
                    model.isRenamePromptPresented = true
                }
                .disabled(model.currentFile == nil)

                Divider()

                Button(model.text("Export as PDF…")) {
                    model.choosePDFExportDestination()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.currentFile == nil)
            }

            // Block formatting, with the same keys as other live-preview Markdown editors.
            CommandMenu(model.text("Paragraph")) { Group {
                ForEach(1...6, id: \.self) { level in
                    Button(model.localizedFormat("Heading %d", level)) { model.performEditorAction(.heading(level)) }
                        .keyboardShortcut(KeyEquivalent(Character("\(level)")), modifiers: .command)
                }
                Button(model.text("Paragraph")) { model.performEditorAction(.paragraph) }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button(model.text("Insert Table")) { model.performEditorAction(.table) }
                    .keyboardShortcut("t", modifiers: [.command, .option])
                Button(model.text("Code Block")) { model.performEditorAction(.codeBlock) }
                    .keyboardShortcut("c", modifiers: [.command, .option])
                Divider()
                Button(model.text("Blockquote")) { model.performEditorAction(.quote) }
                    .keyboardShortcut("q", modifiers: [.command, .option])
                Button(model.text("Numbered List")) { model.performEditorAction(.orderedList) }
                    .keyboardShortcut("o", modifiers: [.command, .option])
                Button(model.text("Bullet List")) { model.performEditorAction(.unorderedList) }
                    .keyboardShortcut("u", modifiers: [.command, .option])
                Button(model.text("Task List")) { model.performEditorAction(.taskList) }
                    .keyboardShortcut("x", modifiers: [.command, .option])
                Divider()
                Button(model.text("Horizontal Rule")) { model.performEditorAction(.horizontalRule) }
                    .keyboardShortcut("-", modifiers: [.command, .option])
            }
            .disabled(model.currentFile == nil) }

            CommandMenu(model.text("Format")) { Group {
                Button(model.text("Bold")) { model.performEditorAction(.bold) }
                    .keyboardShortcut("b", modifiers: .command)
                Button(model.text("Italic")) { model.performEditorAction(.italic) }
                    .keyboardShortcut("i", modifiers: .command)
                Button(model.text("Inline Code")) { model.performEditorAction(.inlineCode) }
                    .keyboardShortcut("`", modifiers: .control)
                Button(model.text("Strikethrough")) { model.performEditorAction(.strike) }
                    .keyboardShortcut("`", modifiers: [.control, .shift])
                Divider()
                Button(model.text("Insert Link…")) { model.performEditorAction(.link) }
                    .keyboardShortcut("k", modifiers: .command)
                Button(model.text("Image URL…")) { model.performEditorAction(.image) }
                    .keyboardShortcut("i", modifiers: [.command, .control])
                Button(model.text("Upload Image…")) { model.chooseImageForInsertion() }
            }
            .disabled(model.currentFile == nil) }

            CommandGroup(replacing: .sidebar) {
                Toggle(model.text("Source Code Mode"), isOn: Binding(
                    get: { model.isSourceMode },
                    set: { _ in model.performEditorAction(.toggleSourceMode) }
                ))
                .keyboardShortcut("/", modifiers: .command)
                .disabled(model.currentFile == nil)

                Divider()

                Toggle(model.text("Sidebar"), isOn: $isSidebarVisible)
                    .keyboardShortcut("l", modifiers: [.command, .shift])
                Toggle(model.text("Outline"), isOn: $isOutlineVisible)
                    .keyboardShortcut("1", modifiers: [.command, .control])
                Toggle(model.text("Formatting Toolbar"), isOn: $showsFormattingToolbar)

                Divider()

                Toggle(model.text("Focus Mode"), isOn: $model.focusMode)
                    .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(UInt16(NSF8FunctionKey))!)), modifiers: [])
                Toggle(model.text("Typewriter Mode"), isOn: $model.typewriterMode)
                    .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(UInt16(NSF9FunctionKey))!)), modifiers: [])

                Divider()

                Button(model.text("Zoom In")) { model.increaseFontSize() }
                    .keyboardShortcut("=", modifiers: [.command, .shift])
                    .disabled(model.editorFontSize >= AppModel.editorFontSizeRange.upperBound)
                Button(model.text("Zoom Out")) { model.decreaseFontSize() }
                    .keyboardShortcut("-", modifiers: [.command, .shift])
                    .disabled(model.editorFontSize <= AppModel.editorFontSizeRange.lowerBound)
                Button(model.text("Actual Size")) { model.resetEditorFontSize() }
                    .keyboardShortcut("0", modifiers: [.command, .shift])

                Divider()
            }

            CommandGroup(after: .help) {
                Button(model.text("Privacy Policy")) {
                    NSWorkspace.shared.open(AppDistribution.privacyPolicyURL)
                }
            }
        }

        Settings {
            AppearanceSettingsView()
                .environmentObject(model)
                .preferredColorScheme(.light)
        }
    }
}
