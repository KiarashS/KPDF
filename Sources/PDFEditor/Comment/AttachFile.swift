import AppKit
import PDFEditorCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// A file attachment annotation and the page it sits on, for lists.
struct PageAttachmentItem: Identifiable {
    let pageIndex: Int
    let annotation: FileAttachmentAnnotation
    var id: ObjectIdentifier { ObjectIdentifier(annotation) }
}

extension EditorController {
    var attachColor: NSColor { NSColor(hex: attachColorHex) ?? .systemBlue }

    /// File attachment annotations on every page, in page order.
    var pageAttachments: [PageAttachmentItem] {
        (0..<document.pageCount).flatMap { index in
            (document.page(at: index)?.fileAttachmentAnnotations ?? []).map { PageAttachmentItem(pageIndex: index, annotation: $0) }
        }
    }

    var attachmentCount: Int { documentFiles.count + pageAttachments.count }

    // MARK: Choosing files

    func chooseFiles(message: String, multiple: Bool = true) -> [EmbeddedFile] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = false
        panel.message = message
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return [] }
        return files(from: panel.urls)
    }

    func files(from urls: [URL]) -> [EmbeddedFile] {
        var files: [EmbeddedFile] = []
        for url in urls where !url.hasDirectoryPath {
            do { files.append(try EmbeddedFile(contentsOf: url)) } catch { report(error) }
        }
        return files
    }

    // MARK: Page attachments

    /// The Attach File tool: asks for files and pins them at the clicked spot.
    func attachFiles(at point: CGPoint, on page: PDFPage) {
        let files = chooseFiles(message: "Choose the files to attach at this spot on the page")
        guard !files.isEmpty else { return }
        let size: CGFloat = 22
        let box = page.bounds(for: .cropBox)
        let annotations = files.enumerated().map { index, file -> FileAttachmentAnnotation in
            var rect = CGRect(x: point.x - size / 2 + CGFloat(index) * (size + 4), y: point.y - size / 2, width: size, height: size)
            rect.origin.x = min(max(rect.minX, box.minX), box.maxX - size)
            rect.origin.y = min(max(rect.minY, box.minY), box.maxY - size)
            let annotation = FileAttachmentAnnotation(file: file, icon: attachIcon, color: attachColor, bounds: rect)
            annotation.iconOpacity = attachOpacity
            return annotation
        }
        add(annotations, to: page, actionName: files.count == 1 ? "Attach File" : "Attach Files")
    }

    func updateAttachment(_ annotation: FileAttachmentAnnotation, actionName: String,
                          _ change: (FileAttachmentAnnotation) -> Void) {
        modify(annotation, actionName: actionName) { item in
            guard let attachment = item as? FileAttachmentAnnotation else { return }
            change(attachment)
            attachment.contents = attachment.file.description.isEmpty ? attachment.file.name : attachment.file.description
        }
    }

    func replaceFile(of annotation: FileAttachmentAnnotation) {
        guard let file = chooseFiles(message: "Choose the file that replaces \(annotation.file.name)", multiple: false).first else { return }
        updateAttachment(annotation, actionName: "Replace Attachment") { $0.file = file }
    }

    // MARK: Document attachments

    func setDocumentFiles(_ files: [EmbeddedFile], actionName: String) {
        let old = documentFiles
        documentFiles = files
        registerUndo(actionName) { $0.setDocumentFiles(old, actionName: actionName) }
    }

    func addDocumentFiles() {
        let files = chooseFiles(message: "Choose the files to attach to the document")
        guard !files.isEmpty else { return }
        setDocumentFiles(documentFiles + files, actionName: files.count == 1 ? "Attach File" : "Attach Files")
    }

    func addDocumentFiles(urls: [URL]) {
        let files = self.files(from: urls)
        guard !files.isEmpty else { return }
        setDocumentFiles(documentFiles + files, actionName: files.count == 1 ? "Attach File" : "Attach Files")
    }

    func removeDocumentFile(_ id: UUID) {
        setDocumentFiles(documentFiles.filter { $0.id != id }, actionName: "Remove Attachment")
    }

    func setDescription(_ text: String, ofDocumentFile id: UUID) {
        guard let index = documentFiles.firstIndex(where: { $0.id == id }), documentFiles[index].description != text else { return }
        var files = documentFiles
        files[index].description = text
        setDocumentFiles(files, actionName: "Edit Description")
    }

    // MARK: Opening and saving

    /// Copies the file to a temporary folder and opens it in its own app.
    func openAttachment(_ file: EmbeddedFile) {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: PrefKey.openAttachmentsWarning) {
            let alert = NSAlert()
            alert.messageText = "Open \u{201C}\(file.name)\u{201D}?"
            alert.informativeText = "Files inside a PDF can come from anyone and may harm your Mac. Open it only if you trust where the document came from."
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don\u{2019}t ask again"
            let response = alert.runModal()
            guard response == .alertFirstButtonReturn else { return }
            if alert.suppressionButton?.state == .on { defaults.set(false, forKey: PrefKey.openAttachmentsWarning) }
        }
        do {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("KPDF Attachments", isDirectory: true)
                .appendingPathComponent(file.id.uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var url = folder.appendingPathComponent(Self.safeFileName(file.name))
            try file.data.write(to: url, options: .atomic)
            // Gatekeeper checks quarantined files before running them.
            var values = URLResourceValues()
            values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
                                           kLSQuarantineAgentNameKey as String: "KPDF"]
            try? url.setResourceValues(values)
            NSWorkspace.shared.open(url)
        } catch {
            report(error)
        }
    }

    func saveAttachment(_ file: EmbeddedFile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.safeFileName(file.name)
        panel.message = "Save a copy of the attached file"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        run("Save Attachment") { try file.data.write(to: url, options: .atomic) }
    }

    /// Saves every attachment into a folder the user picks.
    func saveAllAttachments() {
        let files = documentFiles + pageAttachments.map(\.annotation.file)
        guard !files.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
        panel.message = "Choose a folder for the \(files.count) attached files"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        run("Save Attachments") {
            var used = Set<String>()
            for file in files {
                let name = Self.safeFileName(file.name)
                var candidate = name
                var counter = 2
                let base = (name as NSString).deletingPathExtension
                let ext = (name as NSString).pathExtension
                while used.contains(candidate) || FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
                    candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
                    counter += 1
                }
                used.insert(candidate)
                try file.data.write(to: folder.appendingPathComponent(candidate), options: .atomic)
            }
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    /// A name that can't climb out of the folder it is written to.
    static func safeFileName(_ name: String) -> String {
        let last = (name as NSString).lastPathComponent
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = String(last.drop(while: { $0 == "." }))
        return trimmed.isEmpty ? "Attachment" : trimmed
    }

    /// Checks a saved, password-protected file still holds its attachments.
    func warnIfAttachmentsDropped(in data: Data) {
        let expected = attachmentCount
        guard expected > 0, security.isEncrypted else { return }
        let found = AttachmentReader.read(data, password: security.openPassword.isEmpty ? security.permissionsPassword : security.openPassword)
        let kept = found.documentFiles.count + found.pageAttachments.count
        if kept < expected {
            alertMessage = "The document was saved with its password, but \(expected - kept) of its \(expected) attached files could not be kept in the encrypted file. Remove the password to keep every attachment."
        }
    }
}

// MARK: File icons

enum FileIcons {
    static func icon(for name: String) -> NSImage {
        let ext = (name as NSString).pathExtension
        let type = UTType(filenameExtension: ext) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }
}

// MARK: Tool properties

/// The panel under the Attach File button: icon, color and opacity.
@MainActor
struct AttachFilePanel: View {
    @Bindable var controller: EditorController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Attach File").font(.system(size: 13, weight: .semibold))
            Divider()
            Text("Icon").font(.caption).foregroundStyle(.secondary)
            AttachmentIconPicker(icon: Binding(
                get: { controller.attachIcon },
                set: { icon in
                    controller.attachIcon = icon
                    UserDefaults.standard.set(icon.rawValue, forKey: PrefKey.attachIcon)
                }
            ), color: Color(nsColor: controller.attachColor))
            ColorSwatchRow(color: Binding(
                get: { controller.attachColor },
                set: { color in
                    controller.attachColorHex = color.withAlphaComponent(1).hexString
                    UserDefaults.standard.set(controller.attachColorHex, forKey: PrefKey.attachColor)
                }
            ))
            LabeledSlider(title: "Opacity", value: $controller.attachOpacity, range: 0.1...1,
                          format: { "\(Int(($0 * 100).rounded()))%" })
            Label("Click the page where the file should go. Double-click an attachment to open it.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }
}

struct AttachmentIconPicker: View {
    @Binding var icon: AttachmentIcon
    var color: Color

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AttachmentIcon.allCases) { item in
                let selected = item == icon
                Button {
                    icon = item
                } label: {
                    Image(systemName: item.systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? color : Color.secondary)
                        .frame(width: 44, height: 36)
                        .background {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selected ? Brand.accentSoft : Color.primary.opacity(0.05))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(selected ? Brand.accent : Color.clear, lineWidth: 1.5)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.title)
                .accessibilityLabel(item.title)
            }
        }
    }
}

// MARK: Inspector

/// Shown in the inspector when a file attachment is selected.
@MainActor
struct AttachmentInspectorSections: View {
    let controller: EditorController
    let annotation: FileAttachmentAnnotation
    @State private var descriptionText = ""

    var body: some View {
        let file = annotation.file
        Section("Attached File") {
            AttachmentFileRow(file: file)
            TextField("Description", text: $descriptionText, axis: .vertical)
                .lineLimit(1...4)
                .onSubmit(applyDescription)
            HStack {
                Button { controller.openAttachment(annotation.file) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                Button { controller.saveAttachment(annotation.file) } label: { Label("Save As…", systemImage: "square.and.arrow.down") }
                Button { controller.replaceFile(of: annotation) } label: { Label("Replace…", systemImage: "arrow.triangle.2.circlepath") }
            }
            .controlSize(.small)
        }
        Section("Icon") {
            AttachmentIconPicker(icon: Binding(
                get: { annotation.icon },
                set: { icon in controller.updateAttachment(annotation, actionName: "Change Icon") { $0.icon = icon } }
            ), color: Color(nsColor: annotation.color))
            ColorSwatchRow(color: Binding(
                get: { annotation.color },
                set: { color in controller.modify(annotation, actionName: "Change Color") { $0.color = color.withAlphaComponent(1) } }
            ))
            SliderRow(title: "Opacity", initial: annotation.iconOpacity, range: 0.1...1) { value in
                controller.updateAttachment(annotation, actionName: "Opacity") { $0.iconOpacity = value }
            }
            .id(ObjectIdentifier(annotation))
        }
        .onAppear { descriptionText = annotation.file.description }
        .onChange(of: ObjectIdentifier(annotation)) { descriptionText = annotation.file.description }
    }

    private func applyDescription() {
        guard descriptionText != annotation.file.description else { return }
        let text = descriptionText
        controller.updateAttachment(annotation, actionName: "Edit Description") { $0.file.description = text }
    }
}

struct AttachmentFileRow: View {
    let file: EmbeddedFile

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: FileIcons.icon(for: file.name))
                .resizable()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(file.sizeDescription) · \(file.modified.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !file.description.isEmpty {
                    Text(file.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .help(file.name)
    }
}

// MARK: Sidebar

/// Files attached to the document and to its pages.
@MainActor
struct AttachmentsSidebar: View {
    @Bindable var controller: EditorController
    @State private var isTargeted = false

    var body: some View {
        let _ = controller.revision
        let pageItems = controller.pageAttachments
        let documentFiles = controller.documentFiles
        VStack(spacing: 0) {
            List {
                Section {
                    if documentFiles.isEmpty {
                        Text("Drop files here or use + to attach them to the whole document.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(documentFiles) { file in
                        AttachmentFileRow(file: file)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { controller.openAttachment(file) }
                            .contextMenu {
                                Button("Open", systemImage: "arrow.up.forward.app") { controller.openAttachment(file) }
                                Button("Save As…", systemImage: "square.and.arrow.down.on.square") { controller.saveAttachment(file) }
                                Button("Edit Description…", systemImage: "text.alignleft") { editDescription(of: file) }
                                Divider()
                                Button("Remove", systemImage: "minus.circle", role: .destructive) { controller.removeDocumentFile(file.id) }
                            }
                    }
                } header: {
                    HStack {
                        Text("Document")
                        Spacer()
                        Button {
                            controller.addDocumentFiles()
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .help("Attach Files to the Document")
                    }
                }
                Section("On Pages") {
                    if pageItems.isEmpty {
                        Text("Use Attach File in Comment mode to pin a file to a spot on a page.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(pageItems) { item in
                        HStack(alignment: .top) {
                            AttachmentFileRow(file: item.annotation.file)
                            Spacer(minLength: 4)
                            Text("p. \(item.pageIndex + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { controller.openAttachment(item.annotation.file) }
                        .onTapGesture { controller.go(to: item.annotation) }
                        .contextMenu {
                            Button("Show on Page", systemImage: "scope") { controller.go(to: item.annotation) }
                            Button("Open", systemImage: "arrow.up.forward.app") { controller.openAttachment(item.annotation.file) }
                            Button("Save As…", systemImage: "square.and.arrow.down.on.square") { controller.saveAttachment(item.annotation.file) }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) { controller.remove([item.annotation], actionName: "Delete Attachment") }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Brand.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .padding(6)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                controller.addDocumentFiles(urls: urls.filter(\.isFileURL))
                return true
            } isTargeted: { isTargeted = $0 }
            Divider()
            HStack {
                Text("\(documentFiles.count + pageItems.count) attachments")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    controller.saveAllAttachments()
                } label: {
                    Label("Save All", systemImage: "square.and.arrow.down.on.square")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .disabled(documentFiles.isEmpty && pageItems.isEmpty)
                .help("Save All Attachments…")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
    }

    private func editDescription(of file: EmbeddedFile) {
        let alert = NSAlert()
        alert.messageText = "Description for \u{201C}\(file.name)\u{201D}"
        let field = NSTextField(string: file.description)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        controller.setDescription(field.stringValue, ofDocumentFile: file.id)
    }
}
