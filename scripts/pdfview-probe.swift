// Shows a PDF in a plain PDFView and screenshots the window, to compare with
// KPDF's canvas on the same machine. Usage: swift scripts/pdfview-probe.swift file.pdf out.png
import AppKit
import PDFKit

let arguments = CommandLine.arguments
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 800, height: 600),
                      styleMask: [.titled], backing: .buffered, defer: false)
let view = PDFView(frame: window.contentView!.bounds)
view.autoresizingMask = [.width, .height]
view.autoScales = true
view.document = PDFDocument(url: URL(fileURLWithPath: arguments[1]))
window.contentView = view
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", arguments[2]]
    try? task.run()
    task.waitUntilExit()
    if let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
        view.cacheDisplay(in: view.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: arguments[2].replacingOccurrences(of: ".png", with: "-cached.png")))
    }
    exit(0)
}
app.run()
