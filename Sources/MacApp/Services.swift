import AppKit
import EditorCore
import ScintillaKit

/// Services menu entries (Notepad++'s "Edit with Notepad++" Explorer entry): Finder › Services (and Quick Actions
/// settings) › "Open in <app name>" for selected files, and "New <app name> Document with Selection" for
/// selected text in any app. Declared in Info.plist (NSServices) by scripts/build-app.sh.
final class ServiceProvider: NSObject {
    static let shared = ServiceProvider()
    /// Tests: open in a test window and never activate.
    var open: ([URL]) -> Void = { AppDelegate.shared.application(NSApp, open: $0) }
    var activates = true

    @objc func openFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true }
        guard !urls.isEmpty else { error.pointee = L("No files to open.") as NSString; return }
        open(urls)
        if activates { NSApp.activate(ignoringOtherApps: true) }
    }

    @objc func newDocumentWithText(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string), let c = AppDelegate.shared.controller else { error.pointee = L("No text.") as NSString; return }
        MenuBarExtra.shared.restoreForOpen()
        c.newDocument()
        c.editor.send(SCI_SETTEXT, 0, string: text)
        if activates { c.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    }
}
