import AppKit
import EditorCore
import UniformTypeIdentifiers

/// The Open and Save As dialogs' file-type popups (every language and user-defined language with its extensions, as
/// in Notepad++), Save As's "Append extension" box, and saving protected files with administrator rights.
struct FileType: Equatable {
    var name: String
    var extensions: [String]
    var title: String { extensions.isEmpty ? name : "\(name) (\(extensions.map { "*.\($0)" }.joined(separator: ";")))" }
    var contentTypes: [UTType] { extensions.compactMap { UTType(filenameExtension: $0) } }
    static let all = FileType(name: "All types (*.*)", extensions: [])
}

extension MainWindowController {
    /// "All types" first, then every language with extensions, then user-defined languages, by name.
    func fileTypes() -> [FileType] {
        let built = app.catalog.languages.filter { !$0.hidden && !$0.extensions.isEmpty }
            .map { FileType(name: $0.name, extensions: $0.extensions) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let users = app.catalog.userLanguages.filter { !$0.extensions.isEmpty }.map { FileType(name: $0.name, extensions: $0.extensions) }
        return [.all] + built + users
    }

    /// A "label + popup" row for a dialog's accessory view.
    static func typePopup(_ types: [FileType], label: String, selected: Int) -> (NSView, NSPopUpButton) {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: types.map(\.title))
        popup.selectItem(at: selected)
        popup.setAccessibilityLabel(label.trimmingCharacters(in: CharacterSet(charactersIn: ":")))
        popup.widthAnchor.constraint(lessThanOrEqualToConstant: 420).isActive = true
        return (UI.row([UI.label(label), popup], spacing: 8), popup)
    }

    /// File › Open…: the file-type popup narrows what the dialog shows.
    func configureOpenPanel(_ panel: NSOpenPanel) -> AnyObject {
        let types = fileTypes()
        let (row, popup) = Self.typePopup(types, label: L("Files of type:"), selected: 0)
        let h = UI.Handler { [weak panel, weak popup] _ in
            guard let panel, let popup else { return }
            panel.allowedContentTypes = types[popup.indexOfSelectedItem].contentTypes
        }
        popup.target = h; popup.action = #selector(UI.Handler.fire(_:))
        let box = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(row)
        NSLayoutConstraint.activate([row.centerXAnchor.constraint(equalTo: box.centerXAnchor), row.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
                                     row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
                                     row.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: 12)])
        panel.accessoryView = box
        panel.isAccessoryViewDisclosed = true
        return h
    }

    /// The name with the type's first extension added when "Append extension" is on and the name has none.
    static func appendingExtension(_ url: URL, type: FileType, append: Bool) -> URL {
        guard append, url.pathExtension.isEmpty, let ext = type.extensions.first else { return url }
        return url.appendingPathExtension(ext)
    }
}

/// Writing a file the user may not write (e.g. /etc/hosts): macOS asks for an administrator's password, then the
/// text is copied over the file, keeping its owner and permissions.
enum PrivilegedWrite {
    /// What the self-test asked to write (never written there, and no password prompt).
    private(set) static var requests: [URL] = []

    /// AppleScript string literal.
    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// The administrator command: copy the prepared file's bytes into the target (created if missing).
    static func script(source: URL, target: URL) -> String {
        "do shell script \"/bin/cat \" & quoted form of \(quoted(source.path)) & \" > \" & quoted form of \(quoted(target.path)) with administrator privileges"
    }

    /// nil on success, else the reason (including "User canceled.").
    static func write(_ data: Data, to target: URL) -> String? {
        if SelfTest.running { requests.append(target); return nil }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("text-editor-\(UUID().uuidString)")
        do { try data.write(to: temp) } catch { return error.localizedDescription }
        defer { try? FileManager.default.removeItem(at: temp) }
        var err: NSDictionary?
        NSAppleScript(source: script(source: temp, target: target))?.executeAndReturnError(&err)
        if let err { return err[NSAppleScript.errorMessage] as? String ?? L("The file couldn't be written.") }
        return nil
    }
}
