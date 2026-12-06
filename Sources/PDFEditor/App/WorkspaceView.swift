import AppKit
import PDFEditorCore
import SwiftUI

/// The single main window: a tab strip in the title bar with Home and the
/// open documents, and the selected tab's content below.
@MainActor
struct WorkspaceView: View {
    @State private var workspace = Workspace.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage(PrefKey.appearance) private var appearance = AppAppearance.auto
    @AppStorage(PrefKey.glassStyle) private var glassStyle = GlassStyle.tinted
    @AppStorage(PrefKey.interfaceSize) private var interfaceSize = InterfaceSize.medium.rawValue

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(workspace: workspace)
            ZStack {
                if let document = workspace.selected {
                    EditorView(controller: document)
                        .id(document.id)
                } else {
                    HomeView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Theme and glass colors are read when views are built, so rebuild on change.
        .id("\(appearance.rawValue)-\(glassStyle.rawValue)")
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 1000, minHeight: 660)
        .controlSize((InterfaceSize(rawValue: interfaceSize) ?? .medium).controlSize)
        .tint(Brand.accent)
        .navigationTitle(workspace.selected?.tabTitle ?? "KPDF")
        .background(WindowReader { window in
            AppRouter.shared.mainWindow = window
            window.tabbingMode = .disallowed
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false
        })
        .onAppear { AppRouter.shared.openWindow = openWindow }
        .dropDestination(for: URL.self) { urls, _ in
            let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
            pdfs.forEach { workspace.open($0) }
            return !pdfs.isEmpty
        }
    }
}

extension EditorController {
    /// The file name, as UPDF shows it on tabs.
    var tabTitle: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? untitledName
    }
}

/// Home button, document tabs and the add button, drawn in the title bar.
@MainActor
struct TabStrip: View {
    @Bindable var workspace: Workspace

    var body: some View {
        HStack(spacing: 6) {
            // Room for the window's close, minimize and zoom buttons.
            Color.clear.frame(width: 70)

            Button {
                workspace.showHome()
            } label: {
                Image(systemName: workspace.isShowingHome ? "house.fill" : "house")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(workspace.isShowingHome ? Brand.accent : Brand.onGlass)
                    .frame(width: 34, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background {
                if workspace.isShowingHome {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Brand.isTinted ? AnyShapeStyle(Color.white.opacity(0.94)) : AnyShapeStyle(Brand.accentSoft))
                }
            }
            .help("Home (⇧⌘H)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(workspace.documents) { document in
                        DocumentTab(document: document, workspace: workspace,
                                    isSelected: workspace.selectedID == document.id)
                    }
                    Button {
                        workspace.presentOpenPanel()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Open a PDF in a new tab (⌘O)")
                }
                .padding(.vertical, 2)
            }
            .scrollBounceBehavior(.basedOnSize)

            Spacer(minLength: 12)

            if let document = workspace.selected {
                DocumentActions(controller: document)
            }
        }
        .padding(.trailing, 12)
        .frame(height: 40)
        .foregroundStyle(Brand.onGlass)
        .onGlassLabels()
        .background {
            // Dragging the empty strip moves the window; double-clicking zooms it.
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2) { AppRouter.shared.mainWindow?.performZoom(nil) }
        }
        .background { Color.clear.glassSurface(Rectangle()).ignoresSafeArea() }
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}

/// One document tab: icon, file name, unsaved-changes dot and close button.
@MainActor
struct DocumentTab: View {
    let document: EditorController
    let workspace: Workspace
    let isSelected: Bool
    @State private var hovering = false

    /// The close button's color: the accent on the white selected tab.
    private var ink: Color { isSelected && Brand.isTinted ? Brand.accent : Brand.onGlass }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: document.isLocked ? "lock.doc" : "doc.richtext")
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Brand.accent : Brand.onGlassSecondary)
            Text(document.tabTitle)
                .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isSelected ? (Brand.isTinted ? Brand.accent : Color.primary) : Brand.onGlassSecondary)
            Spacer(minLength: 0)
            ZStack {
                if hovering || (isSelected && !document.isEdited) {
                    Button {
                        workspace.close(document)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 16, height: 16)
                            .foregroundStyle(ink)
                            .background(Circle().fill(ink.opacity(hovering ? 0.12 : 0)))
                    }
                    .buttonStyle(.plain)
                    .help("Close Tab (⌘W)")
                } else if document.isEdited {
                    Circle().fill(isSelected ? ink.opacity(0.6) : Brand.onGlassSecondary).frame(width: 7, height: 7)
                        .help("Unsaved changes")
                }
            }
            .frame(width: 16)
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .frame(width: 210, height: 30)
        .background {
            if isSelected {
                if Brand.isTinted {
                    // A white tab on the tinted strip, like a selected toolbar button.
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.94))
                } else {
                    Color.clear.glassSurface(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            } else if hovering {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.onGlass.opacity(Brand.isTinted ? 0.14 : 0.06))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onTapGesture { workspace.select(document) }
        .onHover { hovering = $0 }
        .help(document.fileURL?.path ?? document.tabTitle)
        .contextMenu {
            Button("Close Tab", systemImage: "xmark.square") { workspace.close(document) }
            Button("Close Other Tabs", systemImage: "xmark.square.fill") { workspace.closeOthers(than: document) }
                .disabled(workspace.documents.count < 2)
            Divider()
            Button("Save", systemImage: "square.and.arrow.down") { workspace.save(document) }
            Button("Save As…", systemImage: "square.and.arrow.down.on.square") { workspace.saveAs(document) }
            if let url = document.fileURL {
                Divider()
                Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Copy Path", systemImage: "doc.on.clipboard") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                }
            }
        }
    }
}

/// Share, AI and inspector buttons for the current document, at the right of the tab strip.
@MainActor
struct DocumentActions: View {
    @Bindable var controller: EditorController

    var body: some View {
        HStack(spacing: 2) {
            CapsuleBarButton(title: nil, systemImage: "square.and.arrow.up") { controller.share() }
                .help("Share")
            CapsuleBarButton(title: nil, systemImage: "sidebar.right", isSelected: controller.showsInspector) {
                controller.showsInspector.toggle()
            }
            .help("Inspector")
        }
    }
}
