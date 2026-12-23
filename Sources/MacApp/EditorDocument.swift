import AppKit
import ScintillaKit
import EditorCore

/// One open document (one tab). Its text lives in a Scintilla document object; the window's single editor view
/// shows whichever document is active.
final class EditorDocument {
    /// Scintilla document pointer; this object holds one reference to it.
    let docPointer: Int
    var url: URL?
    var untitledName: String
    let created = Date()
    var encoding: TextEncoding
    var lineEnding: LineEnding
    var language: Language
    /// Our own lock (Edit › Read-Only / tab menu).
    var lockedInApp = false
    /// The file itself can't be written (no permission or Finder "Locked").
    var fileReadOnly = false
    var isReadOnly: Bool { lockedInApp || fileReadOnly || monitoring }

    /// Unsaved changes per Scintilla's save point, kept up to date by the window.
    var differsFromSavePoint = false
    /// Unsaved for reasons outside the undo history: restored backup, encoding conversion, declined reload.
    var forcedDirty = false
    var isModified: Bool { differsFromSavePoint || forcedDirty }

    /// Disk state at the last load or save, for change detection.
    var diskModDate: Date?
    var diskSize: Int?
    /// Set when the user chose to keep a file that was deleted outside.
    var keptAfterDelete = false
    /// An empty stand-in for a session file that wasn't found (Backup › Remember inaccessible files).
    var placeholder = false

    /// Snapshot backup of unsaved text.
    var backupURL: URL?
    var editRevision = 0
    var backedUpRevision = 0

    /// View state saved while another tab is active.
    var caret = 0, anchorPos = 0, firstVisibleLine = 0
    /// Opened above the large-file limit: no highlighting.
    var isLarge = false
    // M4: tab pin and colour (1–5), right-to-left display, tail -f monitoring.
    var pinned = false
    /// The first line of an untitled document (New Document › Use the first line of document as untitled tab name).
    var firstLineTitle = ""
    var tabColor: Int?
    var rightToLeft = false
    var monitoring = false
    var monitor: FileMonitor?

    init(docPointer: Int, untitledName: String, encoding: TextEncoding, lineEnding: LineEnding, language: Language) {
        self.docPointer = docPointer
        self.untitledName = untitledName
        self.encoding = encoding
        self.lineEnding = lineEnding
        self.language = language
    }

    var displayName: String { url?.lastPathComponent ?? untitledName }
    var isUntitled: Bool { url == nil }

    var toolTip: String {
        if let url { return url.path }
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .medium
        return "\(untitledName)\n\(f.string(from: created))"
    }

    func recordDiskState() {
        guard let url else { diskModDate = nil; diskSize = nil; return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        diskModDate = attrs?[.modificationDate] as? Date
        diskSize = (attrs?[.size] as? NSNumber)?.intValue
        fileReadOnly = !FileManager.default.isWritableFile(atPath: url.path) && FileManager.default.fileExists(atPath: url.path)
    }

    enum DiskChange { case none, modified, deleted }
    func diskChange() -> DiskChange {
        guard let url, !keptAfterDelete || FileManager.default.fileExists(atPath: url.path) else { return .none }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return .deleted }
        let date = attrs[.modificationDate] as? Date
        let size = (attrs[.size] as? NSNumber)?.intValue
        return (date != diskModDate || size != diskSize) ? .modified : .none
    }
}
