# KPDF

A native macOS PDF editor written in Swift with SwiftUI and PDFKit. The feature set follows UPDF: reading, annotating, editing, page organization, forms, OCR, conversion, redaction, protection, batch processing and comparison.

Requires macOS 15 Sequoia or later; the Liquid Glass interface appears on macOS 26 Tahoe. Building needs Xcode 16 or later, and Xcode 26 for Liquid Glass.

## Download

Every push to `main` builds the app, runs the tests and publishes a disk image on the [Releases](https://github.com/KiarashS/pdf-editor/releases) page, versioned `1.0.<build number>`. Open the .dmg and drag KPDF to Applications. The build is ad-hoc signed and not notarized, so the first time you open it, right-click the app and choose Open (or run `xattr -dr com.apple.quarantine "/Applications/KPDF.app"`).

## Building

```sh
# Command line: builds "build/KPDF.app" (ad-hoc signed, not sandboxed)
scripts/build-app.sh

# Disk image with an Applications shortcut: build/KPDF-<version>.dmg
scripts/make-dmg.sh

# Run the unit tests for the core library
swift test

# Xcode project with App Sandbox and entitlements (needs XcodeGen: brew install xcodegen)
xcodegen generate && open KPDF.xcodeproj
```

The icon (a frosted white tile with a folded corner and a K made of three overlapping gradient ribbons) is drawn by `scripts/make_icon.py` (needs Pillow), which writes `Support/AppIcon.png` and the asset catalog; the build script converts it to `AppIcon.icns` with `iconutil`.

`swift run KPDF` also launches the app, but without a bundle macOS will not register it for PDF files, so use the build script for day-to-day use.

## Window and tabs

KPDF opens to Home, not an Open panel. PDFs open as tabs in the title bar next to the Home button, from Home, File > Open (⌘O), the + button, Finder or a drop onto the window. A dot on a tab means unsaved changes; closing the tab or quitting asks whether to save. ⌘S saves, ⇧⌘S saves a copy elsewhere, ⌘W closes the tab, ⌃⇥ and ⌃⇧⇥ switch tabs, and ⇧⌘H returns to Home.

## Features

### Reading
- Single page, continuous, two-up and book layouts; zoom presets, fit page and fit width
- Page thumbnails, bookmarks (add, rename, delete, jump), comment list with filtering, and full-text search with highlighted results
- Reading themes (Night, Sepia, Eye Care), read aloud with the system voice, full-screen slideshow (arrow keys, space, Esc)

### Comment mode
- Highlight, underline and strikethrough on selected text (one annotation per line, with QuadPoints so other viewers render them)
- Pen and marker strokes, smoothed with Ramer–Douglas–Peucker
- Text boxes, sticky notes, rectangles, ovals, lines, arrows; colors, fill, line width, dash and opacity
- Standard stamps (Approved, Confidential, Draft, ...) and custom text or date stamps
- Signatures: draw, type in a script font, or import an image; saved in Application Support and placed with one click
- Distance measurement in pt, in, cm or mm with a drawing scale
- Attach File: click a spot on a page to pin one or more files there, with a push pin, paperclip, graph or tag icon in any color and opacity. Double-click to open the file (KPDF asks first and quarantines the copy), and use the inspector to save it, replace it or edit its description
- The Attachments sidebar lists files attached to the whole document and to pages; drop files on it to attach them to the document, and save them all to a folder at once
- Select, move, resize (handles, Shift keeps aspect), nudge with arrow keys, duplicate, delete, undo/redo everything
- Flatten annotations into the page

### Edit mode
- Edit existing text: click a line, change the words, font, size and color. See "How text editing works" below.
- Add text, add images (movable and resizable), add links to web pages or to pages in the document
- Crop pages by dragging a box or with margins; automatic content-margin detection
- Watermarks (text or image, tiled or positioned, rotation, opacity, above or behind content)
- Headers, footers and Bates numbering with `{page}`, `{pages}`, `{date}`, `{bates}`, `{filename}` and `{title}` tokens
- Page backgrounds (color or image)

### Pages mode
- Thumbnail grid with click, ⌘-click and ⇧-click selection and drag-to-reorder
- Insert blank pages or pages from PDF, image and text files (drop files on the grid), duplicate, extract, replace, reverse, rotate, delete
- Split by every N pages, by number of files, by page ranges, or at top-level bookmarks

### Forms
- Fill AcroForm fields directly on the page
- Create text fields, text areas, checkboxes, radio buttons, dropdowns, list boxes, reset buttons and signature fields
- Detect blanks (`____` runs and `[ ]` boxes) and turn them into fields
- Export field values as JSON or CSV, import JSON, reset the form

### Redact and protect
- Redact Text & Images: drag across text to select it, or drag a box over images and other content. Each mark carries a fill color and optional overlay text (a FOIA redaction code such as "(b)(6)" or your own words) with its font, size, color and alignment
- Redact Pages: whole pages in a range, or only the odd or even ones, with a fill color
- Find Text & Redact: a sidebar that finds words (match case, whole words) or patterns (email addresses, phone, credit card and Social Security numbers, dates, web and IP addresses, numbers), lists each result with its context to check or uncheck, and keeps a search history
- Apply: affected pages are rasterized at 200 dpi with the marked areas painted and labeled, so no text, vector or image data remains underneath. OCR then restores a text layer for the unredacted parts (this can be turned off in Settings)
- Sanitize Document: saves a copy rebuilt from each page's visible content, without metadata, attachments, scripts, links, hidden layers, comments, form data or leftovers from earlier saves; bookmarks can be kept
- Open password, permissions password, and print/copy restrictions (applied on save)

### Tools
- OCR with the Vision framework: adds an invisible, selectable text layer to scanned pages, with language selection
- Convert to Word (.docx), Excel (.xlsx), PowerPoint (.pptx), RTF, OpenDocument, HTML, Markdown, CSV, plain text, PNG/JPEG/TIFF/HEIC images, or an image-only PDF; optional OCR before conversion
- Create PDFs from images, the clipboard, text documents, or by combining several files (File > New From, File > Combine Files)
- Compress: an optimized mode that keeps text, or rasterized modes at 150 or 96 dpi with optional OCR; shows an estimated size first
- Batch processing window: convert, compress, add or remove passwords, watermark, OCR, flatten, number pages, combine or print many files
- Compare two PDFs: word-level differences per page (Myers diff), listed and highlighted in side-by-side views
- Edit document properties (title, author, subject, keywords)

### Settings
KPDF > Settings has tabs along the top:
- General: appearance (Light, Dark, Auto, Mint Green, Starry Blue), glass style (Clear, Frosted, Tinted), interface size, default PDF app, menu bar extra, quitting with the window, Home after the last tab, reopening the last session's tabs, removing missing files from Recent, right-drag area capture (copy, save, or OCR the area), update checks against GitHub Releases, and resetting all settings
- View: single or two-page layout, continuous scrolling, cover page, reading theme, page gaps and shadows, opening zoom, what 100% means (screen points or printed size), and the mode, pointer and sidebar a document opens with; the page navigation bar and tool names in toolbars
- Documents: high performance mode, resuming at the last page, backups of the previous version on save, paper size for new PDFs, alignment snapping while moving annotations (Option moves freely), and redaction defaults
- Commenting: author name, indicators on comments with notes, whether tools stay selected after use (double-click a tool to keep it when they don't), the default attachment icon, and whether KPDF asks before opening an attached file
- Plugins: automatic downloads and updates, and installing or removing each plugin
- Measuring: orthographic lines, a live measurement panel, snapping to endpoints, midpoints, paths and intersections, scale ratio, precision and labels

### Plugins
Optional content lives in [`plugins/`](plugins) in this repository and is downloaded the first time a feature needs it, into `~/Library/Application Support/KPDF/Plugins`. KPDF reads `plugins/index.json`, downloads each file from `raw.githubusercontent.com`, and installs a plugin only if every file matches the size and SHA-256 listed in the index.
- Signature Fonts: eleven handwriting typefaces under the SIL Open Font License (Dancing Script, Great Vibes, Sacramento, Allura, Alex Brush, Pinyon Script, Mr Dafoe, Herr Von Muellerhoff, Monsieur La Doulaise, Caveat, Kalam), offered in typed signatures and text boxes
- Business Stamps: 22 more stamps such as Paid, Overdue, Shipped, Verified and Top Secret
- Paper Templates: ruled, grid, dot, isometric, music staff, Cornell notes, checklist and storyboard pages in Letter and A4, used by File > New From > Template (⇧⌘N)

Settings > Plugins lists them with install, update and remove buttons, and turns automatic downloads and updates on or off. With automatic downloads off, KPDF asks before each one. To change a plugin, edit its folder and run `python3 scripts/make_plugins.py`, which rebuilds the stamp and template files and the index.

## How text editing works

PDFKit has no API for rewriting a page's content stream, so "Edit Text" works in two steps. While you edit, the change is an overlay that covers the original line with a sampled background color and draws the new text on top; you can move it or edit it again. When the document is saved, the overlay is drawn into the page content as real, searchable text. The original glyphs are still in the page's content stream underneath the cover, so copying text from that region can return both versions. For removing text so that it cannot be recovered, use redaction instead.

Images placed with Add Image and image signatures work the same way: they are movable overlays during editing and become page content when saved.

## How attachments are saved

PDFKit reads file attachment annotations but cannot write the files inside them, and it has no API for the document's EmbeddedFiles list. KPDF reads both with Core Graphics when a file opens and keeps them in its own model. On save, PDFKit writes the document without them, and then `AttachmentEmbedder` appends an incremental update to that output: compressed EmbeddedFile streams, file specifications, FileAttachment annotations with drawn icons, and a new cross-reference section (a table or a stream, matching the file) that points back at the old one. The bytes PDFKit wrote are left untouched.

## Project layout

```
Sources/PDFEditorCore   PDF logic with no UI: page compositing, decorations, redaction,
                        OCR, conversion (including minimal XLSX/PPTX writers), forms,
                        diff, batch processing
Sources/PDFEditor       SwiftUI app (the KPDF target): document type, EditorController (all edits, with undo),
                        PDFView subclass and tool overlay, sidebars, inspector, sheets
Tests/PDFEditorCoreTests  XCTest suite for the core library
Support/                Info.plist, sandbox entitlements, app icon and asset catalog
scripts/                App bundle, disk image and icon scripts
project.yml             XcodeGen spec
```

KPDF runs in one main window, like UPDF: a tab strip in the title bar holds Home and the open PDFs, and the app manages opening, saving and closing itself (`Workspace`), so there is no Open panel at launch. Each tab is an `EditorController`, which performs every change and registers an undo action for it in the tab's own undo manager; counting those registrations is how a tab knows it has unsaved changes. Operations that rewrite pages (watermarks, OCR, redaction, flattening) build a new page with `CGContext.drawPDFPage`, which keeps the original text and vector content, move the annotations across, and repoint bookmarks and links at the new page.

## Not supported

- Certificate-based digital signatures (PDFKit cannot create them); signatures here are visual
- Reflowing paragraphs when edited text is longer than the original line
- PDF/A export
- Keeping attachments in a password-protected file: KPDF encrypts through PDFKit, which can drop them, and warns after saving if it did
