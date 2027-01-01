import SwiftUI
import AppKit

enum MarkvViewPreferences {
    static let sidebarVisible = "markv.sidebarVisible"
    static let codeHighlight = "markv.codeHighlight"
    static let outlineVisible = "markv.floatingOutlineVisible"
    static let formattingToolbar = "markv.showFormattingToolbar"
}

/// Gives the window a document proxy icon and the native "Edited" state.
struct WindowDocumentConfigurator: NSViewRepresentable {
    let url: URL?
    let edited: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.representedURL = url
            window.isDocumentEdited = edited
            window.titlebarSeparatorStyle = .none
        }
    }
}

enum MarkvDocumentLayout {
    static let defaultOutlineWidth: CGFloat = 220
    static let minimumOutlineWidth: CGFloat = 160
    static let maximumOutlineWidth: CGFloat = 360
    static let outlineEdgeInset: CGFloat = 8

    static func clampedOutlineWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, minimumOutlineWidth), maximumOutlineWidth)
    }

    static func editorTrailingInset(outlineVisible: Bool, outlineWidth: CGFloat) -> CGFloat {
        outlineVisible ? clampedOutlineWidth(outlineWidth) + (outlineEdgeInset * 2) : 0
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var isDropTargeted = false
    @State private var isFileListHovered = false
    @State private var folderSearchQuery = ""
    @State private var isShowingStatistics = false
    @State private var fileNameDraft = ""
    @AppStorage(MarkvViewPreferences.sidebarVisible) private var isSidebarVisible = false
    @AppStorage(MarkvViewPreferences.codeHighlight) private var highlightsCode = true
    @AppStorage(MarkvViewPreferences.outlineVisible) private var isOutlineVisible = true
    @AppStorage(MarkvViewPreferences.formattingToolbar) private var showsFormattingToolbar = false
    /// Renders only the sidebar, for design snapshots outside a split view.
    var sidebarOnly = false

    private var palette: MarkvPalette { MarkvPalette(theme: model.appearanceTheme) }
    private var paper: Color { palette.paper }
    private var ink: Color { palette.ink }
    private var accent: Color { palette.accent }

    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { isSidebarVisible ? .all : .detailOnly },
            set: { isSidebarVisible = $0 != .detailOnly }
        )
    }

    private var windowTitle: String {
        model.currentFile?.deletingPathExtension().lastPathComponent ?? "MarkV"
    }

    var body: some View {
        if sidebarOnly {
            sidebar.frame(width: 250, height: 560)
        } else {
            window
        }
    }

    private var window: some View {
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 250, max: 340)
        } detail: {
            detail
                .navigationTitle(windowTitle)
        }
        .toolbar(removing: .sidebarToggle)
        .tint(accent)
        .background(paper)
        .background(WindowDocumentConfigurator(url: model.currentFile, edited: model.isDirty))
        .animation(.easeOut(duration: 0.18), value: model.appearanceTheme)
        .dropDestination(for: URL.self) { urls, _ in
            model.handleDroppedFiles(urls)
        } isTargeted: { targeted in
            withAnimation(.easeOut(duration: 0.16)) {
                isDropTargeted = targeted
            }
        }
        .overlay {
            if isDropTargeted {
                dropOverlay
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .onOpenURL { url in
            model.openExternalFiles([url])
        }
        .onChange(of: model.currentFolder) {
            folderSearchQuery = ""
        }
        .onChange(of: model.isRenamePromptPresented) {
            if model.isRenamePromptPresented {
                fileNameDraft = model.currentFile?.deletingPathExtension().lastPathComponent ?? ""
            }
        }
        .task {
            await model.checkForUpdatesAutomatically()
        }
        .alert(model.text("Rename File"), isPresented: $model.isRenamePromptPresented) {
            TextField(model.text("File name"), text: $fileNameDraft)
            Button(model.text("Rename")) { _ = model.renameCurrentFile(to: fileNameDraft) }
            Button(model.text("Cancel"), role: .cancel) {}
        }
        .alert("Markv", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button(model.text("OK"), role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            if model.currentFolder != nil {
                folderSearchField
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if model.currentFolder != nil {
                        folderSection
                    } else {
                        recentSection
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(SlimScrollViewConfigurator(isHovered: isFileListHovered))
            }
            .onHover { isFileListHovered = $0 }

            Spacer(minLength: 0)
            sidebarFooter
        }
        .background(palette.sidebarEnd)
    }

    private var sidebarFooter: some View {
        HStack(spacing: 2) {
            sidebarActionButton("plus", help: model.text("New Document (⌘N)")) {
                model.createEmptyDocument()
            }
            Spacer(minLength: 4)
            Text(model.currentFolder?.lastPathComponent ?? "")
                .font(.system(size: 11))
                .foregroundStyle(ink.opacity(0.42))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Menu {
                Button(model.text("Open File…")) { model.chooseFile() }
                Button(model.text("Open Folder…")) { model.chooseDirectory() }
                if model.currentFolder != nil {
                    Button(model.text("Refresh")) { model.refreshFiles() }
                }
                if !model.recentFiles.isEmpty {
                    Menu(model.text("Recent")) {
                        ForEach(model.recentFiles, id: \.self) { url in
                            Button(url.lastPathComponent) { model.openRecent(url) }
                        }
                    }
                }
                Divider()
                SettingsLink { Text(model.text("Settings…")) }
                Divider()
                Button(versionHelp) {
                    if case .available = model.updateStatus {
                        model.openAvailableUpdate()
                    } else {
                        Task { await model.checkForUpdates() }
                    }
                }
                .disabled(!AppDistribution.supportsGitHubUpdates)
                Text("MarkV v\(model.appVersion)")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(ink.opacity(0.6))
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .overlay(alignment: .top) {
            Rectangle().fill(ink.opacity(0.07)).frame(height: 1)
        }
    }

    // MARK: Document

    @ViewBuilder
    private var detail: some View {
        if model.currentFile == nil {
            emptyState
        } else {
            documentView
        }
    }

    private var emptyState: some View {
        ZStack {
            paper.ignoresSafeArea()
            VStack(spacing: 14) {
                Text(model.text("A quiet place for Markdown."))
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(ink.opacity(0.55))
                HStack(spacing: 18) {
                    Button(model.text("New Document")) { model.createEmptyDocument() }
                    Button(model.text("Open File")) { model.chooseFile() }
                    Button(model.text("Open Folder")) { model.chooseDirectory() }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(accent)
            }
            .offset(y: -30)
        }
    }

    private var documentView: some View {
        VStack(spacing: 0) {
            if showsFormattingToolbar {
                formattingToolbar
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                Rectangle().fill(ink.opacity(0.07)).frame(height: 1)
            }

            if model.hasExternalChanges {
                HStack(spacing: 12) {
                    Label(model.text("This document changed outside MarkV. Your unsaved edits have been kept."), systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    Spacer()
                    Button(model.text("Save a Copy…")) { model.chooseDocumentCopyDestination() }
                    Button(model.text("Load Latest")) { model.confirmReloadCurrentDocument() }
                }
                .font(.system(size: 12))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(ink.opacity(0.04))
            }

            wysiwygEditor
            statusBar
        }
        .background(paper)
    }

    private var statusBar: some View {
        HStack(spacing: 2) {
            statusButton(
                "sidebar.left",
                active: isSidebarVisible,
                help: model.text(isSidebarVisible ? "Hide Sidebar (⇧⌘L)" : "Show Sidebar (⇧⌘L)")
            ) {
                withAnimation(.easeOut(duration: 0.18)) { isSidebarVisible.toggle() }
            }
            statusButton(
                "list.bullet.indent",
                active: isOutlineVisible,
                help: model.text(isOutlineVisible ? "Hide Outline" : "Show Outline") + " (⌃⌘1)"
            ) {
                isOutlineVisible.toggle()
            }
            statusButton(
                "chevron.left.forwardslash.chevron.right",
                active: model.isSourceMode,
                help: model.text(model.isSourceMode ? "Switch to Visual Mode" : "Switch to Markdown Source")
            ) {
                model.performEditorAction(.toggleSourceMode)
            }
            if model.focusMode {
                Text(model.text("Focus")).padding(.leading, 6)
            }
            if model.typewriterMode {
                Text(model.text("Typewriter")).padding(.leading, 6)
            }
            Spacer()
            Button {
                isShowingStatistics.toggle()
            } label: {
                Text(model.localizedFormat("%d words", model.statistics.words))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $isShowingStatistics, arrowEdge: .top) {
                statisticsPopover
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(ink.opacity(0.42))
        .padding(.horizontal, 6)
        .frame(height: 26)
        .background(paper)
    }

    private var statisticsPopover: some View {
        let statistics = model.statistics
        return VStack(alignment: .leading, spacing: 6) {
            Text(model.localizedFormat("%d words", statistics.words))
                .font(.system(size: 13, weight: .semibold))
            Text(model.localizedFormat(
                "%d characters · %d lines · %d min read",
                statistics.characters,
                statistics.lines,
                statistics.readingMinutes
            ))
            if !model.currentFileMetadata.isEmpty {
                Text(model.currentFileMetadata)
            }
            Button(model.text("Reveal in Finder")) { model.revealCurrentFile() }
                .buttonStyle(.link)
        }
        .font(.system(size: 11))
        .foregroundStyle(ink.opacity(0.75))
        .padding(12)
    }

    private func statusButton(_ symbol: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .regular))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(active ? ink.opacity(0.78) : ink.opacity(0.42))
        .help(help)
        .accessibilityLabel(help)
    }


    // MARK: Shared pieces

    private var dropOverlay: some View {
        ZStack {
            paper.opacity(0.86)
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(11)

            VStack(spacing: 10) {
                Image(systemName: "doc.badge.arrow.up")
                    .font(.system(size: 28, weight: .medium))
                Text(model.text("Drop to open"))
                    .font(.custom("AvenirNext-DemiBold", size: 15))
                Text(model.text("Markdown and image files"))
                    .font(.custom("AvenirNext-Regular", size: 11))
                    .foregroundStyle(ink.opacity(0.52))
            }
            .foregroundStyle(ink)
        }
    }

    private var folderSearchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(ink.opacity(0.38))

            TextField(model.text("Search folder"), text: $folderSearchQuery)
                .textFieldStyle(.plain)
                .font(.custom("AvenirNext-Regular", size: CGFloat(model.sidebarFontSize - 2)))

            if !folderSearchQuery.isEmpty {
                Button {
                    folderSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .foregroundStyle(ink.opacity(0.32))
                .help(model.text("Clear Search"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(paper.opacity(0.72), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(ink.opacity(0.075), lineWidth: 1)
        }
        .disabled(model.currentFolder == nil)
    }

    private var versionHelp: String {
        if !AppDistribution.supportsGitHubUpdates {
            return model.text("Updates are managed by the App Store.")
        }
        return switch model.updateStatus {
        case .idle:
            model.text("Check for Updates")
        case .checking:
            model.text("Checking for Updates…")
        case .upToDate:
            model.localizedFormat("MarkV %@ is up to date", model.appVersion)
        case .available(let release):
            model.localizedFormat("Open the %@ release page", release.version)
        case .failed:
            model.text("Update check failed. Click to try again.")
        }
    }

    private func sidebarActionButton(
        _ symbol: String,
        help: String,
        prominent: Bool = false,
        iconSize: CGFloat = 13,
        controlSize: CGFloat = 30,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: prominent ? .semibold : .medium))
                .frame(width: controlSize, height: controlSize - 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(prominent ? paper : ink.opacity(0.72))
        .background(
            prominent ? accent : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .shadow(
            color: prominent ? accent.opacity(0.18) : Color.clear,
            radius: 3,
            y: 1
        )
        .help(help)
    }

    @ViewBuilder
    private var folderSection: some View {
        let visibleFiles = model.files(matching: folderSearchQuery)

        VStack(alignment: .leading, spacing: 7) {
            HStack {
                sectionLabel(model.currentFolder?.lastPathComponent.uppercased() ?? model.text("DIRECTORY"))
                Spacer()
                if !folderSearchQuery.isEmpty {
                    Text("\(visibleFiles.count)")
                        .font(.custom("AvenirNext-Medium", size: CGFloat(model.sidebarFontSize - 4)))
                        .foregroundStyle(ink.opacity(0.36))
                }
                if model.currentFolder != nil {
                    Button {
                        model.refreshFiles()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help(model.text("Refresh"))
                }
            }
            .padding(.horizontal, 7)

            if model.currentFolder == nil {
                Button {
                    model.chooseDirectory()
                } label: {
                    Label(model.text("Choose a folder"), systemImage: "folder")
                        .font(.custom("AvenirNext-Medium", size: CGFloat(model.sidebarFontSize - 1)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .buttonStyle(.plain)
                .background(ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            } else if visibleFiles.isEmpty {
                Text(model.text(model.files.isEmpty ? "No Markdown files here" : "No matching documents"))
                    .font(.custom("AvenirNext-Regular", size: CGFloat(model.sidebarFontSize - 1)))
                    .foregroundStyle(ink.opacity(0.48))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            } else {
                ForEach(visibleFiles) { file in
                    fileRow(file.url, title: file.displayName, preview: file.preview) {
                        model.openFile(file.url)
                    }
                    .contextMenu {
                        fileContextMenu(file.url)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            if model.recentFiles.isEmpty {
                Text(model.text("No recently opened files"))
                    .font(.custom("AvenirNext-Regular", size: CGFloat(model.sidebarFontSize - 1)))
                    .foregroundStyle(ink.opacity(0.48))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            } else {
                ForEach(model.recentFiles, id: \.self) { url in
                    fileRow(
                        url,
                        title: url.deletingPathExtension().lastPathComponent,
                        preview: model.preview(for: url)
                    ) {
                        model.openRecent(url)
                    }
                    .contextMenu {
                        fileContextMenu(url)
                        Divider()
                        Button(model.text("Remove from Recent")) { model.removeRecent(url) }
                    }
                }
            }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.custom("AvenirNext-DemiBold", size: CGFloat(model.sidebarFontSize - 4)))
            .tracking(1.2)
            .foregroundStyle(ink.opacity(0.45))
            .lineLimit(1)
    }

    private func fileRow(
        _ url: URL,
        title: String,
        preview: String,
        action: @escaping () -> Void
    ) -> some View {
        let selected = model.currentFile?.standardizedFileURL == url.standardizedFileURL
        return Button(action: action) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.custom(selected ? "AvenirNext-DemiBold" : "AvenirNext-Medium", size: CGFloat(model.sidebarFontSize)))
                        .foregroundStyle(ink.opacity(selected ? 1 : 0.78))
                        .lineLimit(1)
                    Text(preview.isEmpty ? model.text("Empty document") : preview)
                        .font(.custom("AvenirNext-Regular", size: CGFloat(model.sidebarFontSize - 2)))
                        .foregroundStyle(ink.opacity(0.32))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 2)
                if selected && model.isDirty {
                    Circle().fill(accent).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            selected ? paper.opacity(0.88) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .help(title)
    }

    @ViewBuilder
    private func fileContextMenu(_ url: URL) -> some View {
        Button(model.text("Open File")) {
            model.openRecent(url)
        }
        Button(model.text("Export as PDF")) {
            model.choosePDFExportDestination(for: url)
        }
        Button(model.text("Copy File Path")) {
            _ = model.copyFilePath(url)
        }
        Divider()
        Button(model.text("Move to Trash"), role: .destructive) {
            model.confirmMoveFileToTrash(url)
        }
    }

    private var formattingToolbar: some View {
        HStack(spacing: 3) {
            Group {
                Menu {
                    Button(model.text("Paragraph")) { model.performEditorAction(.paragraph) }
                    Divider()
                    ForEach(1...6, id: \.self) { level in
                        Button(model.localizedFormat("Heading %d", level)) { model.performEditorAction(.heading(level)) }
                    }
                } label: {
                    Label(model.editorBlockTitle, systemImage: "textformat")
                        .font(.custom("AvenirNext-Medium", size: 10))
                        .padding(.horizontal, 7)
                        .frame(height: 26)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                toolbarDivider
                editorButton("bold", help: model.text("Bold (⌘B)"), action: .bold)
                editorButton("italic", help: model.text("Italic (⌘I)"), action: .italic)
                editorButton("strikethrough", help: model.text("Strikethrough"), action: .strike)
                editorButton("chevron.left.forwardslash.chevron.right", help: model.text("Inline Code"), action: .inlineCode)
                toolbarDivider
                editorButton("text.quote", help: model.text("Blockquote"), action: .quote)
                editorButton("list.bullet", help: model.text("Bullet List"), action: .unorderedList)
                editorButton("list.number", help: model.text("Numbered List"), action: .orderedList)
                editorButton("checklist", help: model.text("Task List"), action: .taskList)
                toolbarDivider
                editorButton("link", help: model.text("Insert Link"), action: .link)
                imageInsertMenu
                editorButton("tablecells", help: model.text("Insert Table"), action: .table)
                editorButton("curlybraces", help: model.text("Code Block"), action: .codeBlock)
                editorButton("minus", help: model.text("Horizontal Rule"), action: .horizontalRule)
            }
            .disabled(model.isSourceMode)
            toolbarDivider
            Button {
                model.performEditorAction(.toggleSourceMode)
            } label: {
                Label(model.text("Source"), systemImage: "doc.plaintext")
                    .font(.custom("AvenirNext-Medium", size: 10))
                    .padding(.horizontal, 7)
                    .frame(height: 26)
            }
            .buttonStyle(.plain)
            .foregroundStyle(model.isSourceMode ? accent : ink.opacity(0.72))
            .background(model.isSourceMode ? accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .help(model.text(model.isSourceMode ? "Switch to Visual Mode" : "Switch to Markdown Source"))
            .accessibilityLabel(model.text(model.isSourceMode ? "Switch to Visual Mode" : "Switch to Markdown Source"))
            Spacer()
        }
        .foregroundStyle(ink.opacity(0.72))
    }

    private var imageInsertMenu: some View {
        Menu {
            Button(model.text("Image URL…")) {
                model.performEditorAction(.image)
            }
            Button(model.text("Upload Image…")) {
                model.chooseImageForInsertion()
            }
        } label: {
            Image(systemName: "photo")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(model.text("Insert Image"))
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(ink.opacity(0.10))
            .frame(width: 1, height: 16)
            .padding(.horizontal, 3)
    }

    private func editorButton(_ symbol: String, help: String, action: EditorAction) -> some View {
        Button {
            model.performEditorAction(action)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(ink.opacity(0.001), in: RoundedRectangle(cornerRadius: 5))
        .help(help)
    }

    private var wysiwygEditor: some View {
        MarkdownWebView(
            markdown: model.documentText,
            documentID: model.currentFile?.path ?? "untitled",
            theme: model.appearanceTheme,
            fontSize: model.editorFontSize,
            baseURL: model.currentFile?.deletingLastPathComponent(),
            focusMode: model.focusMode,
            typewriterMode: model.typewriterMode,
            language: model.appLanguage,
            command: model.editorCommand,
            sourceMode: model.isSourceMode,
            outlineVisible: isOutlineVisible,
            codeHighlight: highlightsCode,
            onOutlineVisibilityChange: { isOutlineVisible = $0 },
            onChange: { model.updateDocument($0) },
            onEditingBegan: { model.documentEditingBegan() },
            onHeadingLevelChange: { model.updateActiveHeadingLevel($0) },
            onSourceModeChange: { model.updateEditorMode(source: $0, markdown: $1) },
            onPDFExport: { model.handlePDFExportResult($0) },
            onImageImport: { payload in
                model.importImageData(
                    payload.data,
                    suggestedFilename: payload.suggestedFilename,
                    mimeType: payload.mimeType
                )
            }
        )
            .id(model.currentFile?.path)
            .background(paper)
    }
}

private struct MarkvMMark: View {
    let ink: Color
    let accent: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let lineWidth = min(width, height) * 0.12

            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: width * 0.20, y: height * 0.80))
                    path.addLine(to: CGPoint(x: width * 0.20, y: height * 0.20))
                    path.addLine(to: CGPoint(x: width * 0.50, y: height * 0.56))
                }
                .stroke(ink, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

                Path { path in
                    path.move(to: CGPoint(x: width * 0.50, y: height * 0.56))
                    path.addLine(to: CGPoint(x: width * 0.80, y: height * 0.20))
                    path.addLine(to: CGPoint(x: width * 0.80, y: height * 0.80))
                }
                .stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct SlimScrollViewConfigurator: NSViewRepresentable {
    let isHovered: Bool

    func makeNSView(context: Context) -> SlimScrollConfiguratorView {
        let view = SlimScrollConfiguratorView(frame: .zero)
        view.isHovered = isHovered
        return view
    }

    func updateNSView(_ nsView: SlimScrollConfiguratorView, context: Context) {
        nsView.isHovered = isHovered
        nsView.configureScrollView()
    }
}

final class SlimScrollConfiguratorView: NSView {
    var isHovered = false

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        configureScrollView()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureScrollView()
    }

    func configureScrollView() {
        guard let scrollView = enclosingScrollView else { return }

        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = false
        scrollView.hasHorizontalScroller = false

        if !(scrollView.verticalScroller is MarkvSlimScroller) {
            scrollView.verticalScroller = MarkvSlimScroller(frame: .zero)
        }
        scrollView.hasVerticalScroller = true
        scrollView.verticalScroller?.alphaValue = isHovered ? 1 : 0
    }
}

final class MarkvSlimScroller: NSScroller {
    override class func scrollerWidth(
        for controlSize: NSControl.ControlSize,
        scrollerStyle: NSScroller.Style
    ) -> CGFloat {
        5
    }

    override var isOpaque: Bool { false }

    override func drawKnob() {
        let knob = rect(for: .knob).insetBy(dx: 0.5, dy: 1.5)
        guard knob.width > 0, knob.height > 0 else { return }

        NSColor(calibratedWhite: 0.38, alpha: 0.42).setFill()
        NSBezierPath(
            roundedRect: knob,
            xRadius: knob.width / 2,
            yRadius: knob.width / 2
        ).fill()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // Keep the track fully transparent.
    }
}

private struct MarkvPrimaryButtonStyle: ButtonStyle {
    let foreground: Color
    let background: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.custom("AvenirNext-DemiBold", size: 12))
            .foregroundStyle(foreground)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(
                background.opacity(configuration.isPressed ? 0.78 : 1),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
    }
}

private struct MarkvPalette {
    let paper: Color
    let sidebarStart: Color
    let sidebarEnd: Color
    let editor: Color
    let ink = Color(red: 0.20, green: 0.20, blue: 0.19)
    let accent = MarkvPalette.link

    static let link = Color(red: 0.255, green: 0.514, blue: 0.769)

    init(theme: AppearanceTheme) {
        switch theme {
        case .khaki:
            paper = Color(red: 0.984, green: 0.980, blue: 0.965)
            sidebarStart = Color(red: 0.957, green: 0.949, blue: 0.925)
            sidebarEnd = Color(red: 0.957, green: 0.949, blue: 0.925)
            editor = Color(red: 0.984, green: 0.980, blue: 0.965)
        case .white:
            paper = .white
            sidebarStart = Color(red: 0.969, green: 0.969, blue: 0.969)
            sidebarEnd = Color(red: 0.969, green: 0.969, blue: 0.969)
            editor = .white
        }
    }
}

struct AppearanceSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(MarkvViewPreferences.codeHighlight) private var highlightsCode = true

    private let ink = Color(red: 0.20, green: 0.20, blue: 0.19)
    private let accent = MarkvPalette.link

    var body: some View {
        settingsContent
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.white)
        .onAppear {
            model.refreshMarkdownFileAssociation()
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 15) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.text("Appearance"))
                    .font(.custom("AvenirNext-DemiBold", size: 16))
                Text(model.text("Choose the reading surface"))
                    .font(.custom("AvenirNext-Regular", size: 11))
                    .foregroundStyle(ink.opacity(0.5))
            }

            HStack(spacing: 10) {
                ForEach(AppearanceTheme.allCases) { theme in
                    themeCard(theme)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(model.text("Font Size"))
                        .font(.custom("AvenirNext-DemiBold", size: 11))
                    Spacer()
                    Button(model.text("Reset to Default")) { model.resetFontSizes() }
                        .controlSize(.small)
                }
                fontSizeControl(
                    "Document text",
                    value: Binding(get: { model.editorFontSize }, set: { model.setEditorFontSize($0) }),
                    range: AppModel.editorFontSizeRange
                )
                fontSizeControl(
                    "File sidebar",
                    value: Binding(get: { model.sidebarFontSize }, set: { model.setSidebarFontSize($0) }),
                    range: AppModel.sidebarFontSizeRange
                )
                Text(model.text("Document shortcuts: ⇧⌘= larger, ⇧⌘− smaller, ⇧⌘0 reset"))
                    .font(.custom("AvenirNext-Regular", size: 10))
                    .foregroundStyle(ink.opacity(0.5))
            }

            Divider()

            VStack(alignment: .leading, spacing: 7) {
                Text(model.text("Language"))
                    .font(.custom("AvenirNext-DemiBold", size: 11))
                    .foregroundStyle(ink.opacity(0.72))
                Picker(model.text("Interface language"), selection: $model.appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Divider()

            VStack(alignment: .leading, spacing: 9) {
                Text(model.text("Writing"))
                    .font(.custom("AvenirNext-DemiBold", size: 11))
                    .foregroundStyle(ink.opacity(0.72))
                Toggle(model.text("Focus mode"), isOn: $model.focusMode)
                Toggle(model.text("Typewriter mode"), isOn: $model.typewriterMode)
                Toggle(model.text("Code highlighting"), isOn: $highlightsCode)
            }
            .font(.custom("AvenirNext-Medium", size: 11))
            .toggleStyle(.switch)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.text("Markdown Files"))
                            .font(.custom("AvenirNext-DemiBold", size: 11))
                        Text(model.text("Open .md files with MarkV by default"))
                            .font(.custom("AvenirNext-Regular", size: 9))
                            .foregroundStyle(ink.opacity(0.45))
                    }

                    Spacer()

                    if model.isDefaultMarkdownApplication {
                        Label(model.text("Default App"), systemImage: "checkmark.circle.fill")
                            .font(.custom("AvenirNext-DemiBold", size: 10))
                            .foregroundStyle(accent)
                    } else if model.isChangingMarkdownAssociation {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button(model.text("Set as Default")) {
                            Task { await model.setAsDefaultMarkdownApplication() }
                        }
                        .controlSize(.small)
                    }
                }

                Text(model.text("macOS may ask for confirmation before changing this setting."))
                    .font(.custom("AvenirNext-Regular", size: 9))
                    .foregroundStyle(ink.opacity(0.42))
            }
        }
        .foregroundStyle(ink)
        .padding(18)
    }

    private func fontSizeControl(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(model.text(label))
                Spacer()
                Text("\(Int(value.wrappedValue))")
                    .monospacedDigit()
            }
            .font(.custom("AvenirNext-Medium", size: 11))
            Slider(value: value, in: range, step: 1)
                .tint(accent)
                .accessibilityLabel(model.text(label))
                .accessibilityValue("\(Int(value.wrappedValue))")
        }
    }

    private func themeCard(_ theme: AppearanceTheme) -> some View {
        let palette = MarkvPalette(theme: theme)
        let selected = model.appearanceTheme == theme

        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                model.appearanceTheme = theme
            }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.paper)
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(palette.sidebarStart)
                        .frame(width: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.75)).frame(width: 41, height: 3)
                        RoundedRectangle(cornerRadius: 1).fill(ink.opacity(0.16)).frame(width: 55, height: 2)
                        RoundedRectangle(cornerRadius: 1).fill(accent.opacity(0.7)).frame(width: 30, height: 2)
                    }
                    .padding(.leading, 45)
                }
                .frame(height: 58)
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(ink.opacity(0.1), lineWidth: 1)
                }

                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.text(theme.displayName))
                            .font(.custom("AvenirNext-DemiBold", size: 12))
                        Text(model.text(theme.detail))
                            .font(.custom("AvenirNext-Regular", size: 9))
                            .foregroundStyle(ink.opacity(0.45))
                    }
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
            }
            .padding(9)
            .frame(width: 132)
            .background(
                selected ? accent.opacity(0.065) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? accent.opacity(0.75) : ink.opacity(0.10), lineWidth: selected ? 1.5 : 1)
            }
        }
        .buttonStyle(.plain)
    }
}
