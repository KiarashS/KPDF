// Prints the window number of the largest on-screen window owned by a process,
// for `screencapture -l`. Usage: swift scripts/screenshot.swift KPDF
import CoreGraphics
import Foundation

let owner = CommandLine.arguments.dropFirst().first ?? "KPDF"
// An optional second argument picks the window with that title.
let title = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let windows = info.filter {
    ($0[kCGWindowOwnerName as String] as? String) == owner && ($0[kCGWindowLayer as String] as? Int) == 0
        && (title == nil || ($0[kCGWindowName as String] as? String) == title)
}
func area(_ window: [String: Any]) -> Double {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
}
guard let best = windows.max(by: { area($0) < area($1) }), let number = best[kCGWindowNumber as String] as? Int else {
    FileHandle.standardError.write("no window for \(owner)\n".data(using: .utf8)!)
    exit(1)
}
print(number)
