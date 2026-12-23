import AppKit
import ScintillaKit
import EditorCore

/// Find in Files / Replace in Files, live highlight, and "Find in search results".
extension SearchController {

    // MARK: Live highlight (Find what, while typing)

    func clearLiveHighlight() {
        guard let v = main?.editor else { return }
        v.send(SCI_SETINDICATORCURRENT, Indic.live)
        v.send(SCI_INDICATORCLEARRANGE, 0, v.send(SCI_GETLENGTH))
    }

    /// Highlights matches in the visible lines plus one screen below.
    func updateLiveHighlight() {
        clearLiveHighlight()
        guard let main, let v = main.editor as ScintillaView?, let doc = main.current, !doc.isLarge, !state.findText.isEmpty,
              let p = try? SearchPattern(state.findText, options: state.options) else { return }
        let first = v.send(SCI_DOCLINEFROMVISIBLE, v.send(SCI_GETFIRSTVISIBLELINE))
        let screen = v.send(SCI_LINESONSCREEN)
        let last = v.send(SCI_DOCLINEFROMVISIBLE, v.send(SCI_GETFIRSTVISIBLELINE) + screen * 2)
        let range = v.send(SCI_POSITIONFROMLINE, first)..<v.send(SCI_GETLINEENDPOSITION, min(last, v.lineCount - 1))
        var found: [Range<Int>] = []
        _ = try? v.withBytes { try p.each(in: $0, range: range) { r, _ in found.append(r); return found.count < 5000 } }
        v.send(SCI_SETINDICATORCURRENT, Indic.live)
        for r in found where !r.isEmpty { v.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count) }
    }

    // MARK: Find in Files

    final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var _cancelled = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
        func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    }

    /// Files under `dir` that pass the filters; hidden folders only with "In hidden folders".
    /// Project files that exist and pass the filters, each once, in project order.
    static func candidates(among paths: [String], filter: FileFilter) -> [URL] {
        var seen = Set<String>(), out: [URL] = []
        for path in paths {
            let u = URL(fileURLWithPath: path).standardizedFileURL
            var isDir: ObjCBool = false
            guard seen.insert(u.path).inserted, FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), !isDir.boolValue,
                  filter.accepts(fileName: u.lastPathComponent) else { continue }
            out.append(u)
        }
        return out
    }

    static var discoveryDelay: TimeInterval = 0.4

    static func candidates(in dir: URL, filter: FileFilter, subfolders: Bool, hidden: Bool, job: Job) -> [URL] {
        var out: [URL] = []
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey, .isRegularFileKey]
        func walk(_ folder: URL, depth: Int) {
            guard !job.cancelled, let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
            var subdirs: [URL] = []
            for u in items.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let rv = try? u.resourceValues(forKeys: Set(keys))
                if rv?.isDirectory == true {
                    let isHidden = rv?.isHidden == true || u.lastPathComponent.hasPrefix(".")
                    if subfolders && (hidden || !isHidden) && !filter.skips(folder: u.lastPathComponent, depth: depth) { subdirs.append(u) }
                } else if rv?.isRegularFile == true, filter.accepts(fileName: u.lastPathComponent) {
                    out.append(u)
                }
            }
            for d in subdirs { walk(d, depth: depth + 1) }
        }
        walk(dir, depth: 1)   // folders directly under the search folder are depth 1
        return out
    }

    /// Applies every replacement of `p` to `data` (UTF-8); returns the new bytes and how many were replaced.
    static func replacing(_ p: SearchPattern, in data: Data, with replacement: String) throws -> (Data, Int) {
        var out = Data(), last = 0, n = 0
        try data.withUnsafeBytes { buf in
            try p.each(in: buf, replacement: replacement) { r, rep in
                out.append(contentsOf: UnsafeRawBufferPointer(rebasing: buf[last..<r.lowerBound]))
                out.append(contentsOf: rep ?? [])
                last = r.upperBound; n += 1
                return true
            }
            out.append(contentsOf: UnsafeRawBufferPointer(rebasing: buf[last..<buf.count]))
        }
        return (out, n)
    }

    /// Find All / Replace in Files over the Directory field, or over `projectFiles` (Find in Projects: the files of
    /// the ticked Project panels, still filtered by Filters).
    func findInFiles(replace: Bool, projectFiles: [String]? = nil) {
        guard let main else { return }
        let text = state.findText
        guard let p = pattern(text, state.options) else { return }
        remember()
        state.filterHistory.add(state.filters)
        if projectFiles == nil { state.directoryHistory.add(state.directory) }
        let dir = URL(fileURLWithPath: (state.directory as NSString).expandingTildeInPath).standardizedFileURL
        let filterText = state.filters.trimmingCharacters(in: .whitespaces)
        if replace {
            let question = projectFiles != nil
                ? L("Do you want to replace all occurrences in all documents in the selected Project Panel(s)?")
                : "Are you sure you want to replace all occurrences in:\n\(dir.path)\n\nFor file type:\n\(filterText.isEmpty ? "*.*" : filterText)"
            guard main.ask(projectFiles != nil ? L("Are you sure?") : question, info: projectFiles != nil ? question : nil,
                           buttons: [L("Replace"), L("Cancel")]) == 0 else { return }
        }
        let filter = FileFilter(filterText)
        let subfolders = state.subfolders, hidden = state.hiddenFolders, replacement = state.replaceText
        let oneEntry = settings.oneEntryPerLine, preferDisk = settings.preferDiskContent
        let openPaths = Dictionary(main.allDocuments.compactMap { d in d.url.map { ($0.standardizedFileURL.path, d) } }, uniquingKeysWith: { a, _ in a })
        let job = Job()
        let progress = FindProgressWindow(title: replace ? L("Replace In Files progress...") : L("Find In Files progress..."), job: job)
        let anchor: NSWindow? = main.findPanel?.isVisible == true ? main.findPanel : main.window
        status = .clear
        // Listing a large folder can take a while: after a moment the window shows a "Discovering file candidates..." stage.
        let discovering = DispatchWorkItem { progress.beginDiscovering(in: dir.path); progress.show(over: anchor) }
        if projectFiles == nil { DispatchQueue.main.asyncAfter(deadline: .now() + Self.discoveryDelay, execute: discovering) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let files = projectFiles.map { Self.candidates(among: $0, filter: filter) }
                ?? Self.candidates(in: dir, filter: filter, subfolders: subfolders, hidden: hidden, job: job)
            DispatchQueue.main.async {
                discovering.cancel()
                progress.endDiscovering()
                if files.count > 1 { progress.show(over: anchor) }
            }
            var results: [ResultFile] = []
            var hits = 0, replaced = 0, lastUpdate = Date.distantPast
            for (i, url) in files.enumerated() {
                if job.cancelled { break }
                if Date().timeIntervalSince(lastUpdate) > 0.05 || i == files.count - 1 {
                    lastUpdate = Date()
                    let (h, path, frac) = (replace ? replaced : hits, url.path, Double(i + 1) / Double(files.count))
                    DispatchQueue.main.async { progress.update(path: path, hits: h, fraction: frac) }
                }
                let open = preferDisk && !replace ? nil : openPaths[url.path]
                if let doc = open {
                    // Open documents: their editor copy wins (and is saved after replacing).
                    DispatchQueue.main.sync {
                        guard let self, let main = self.main, main.allDocuments.contains(where: { $0 === doc }) else { return }
                        if replace {
                            guard !doc.isReadOnly else { return }
                            let n = (try? main.withView(doc) { v in try self.replaceAll(in: v, pattern: p, range: 0..<v.send(SCI_GETLENGTH)) }) ?? 0
                            if n > 0 { replaced += n; main.save(doc) }
                        } else if let found = try? main.withView(doc, { v in try v.withBytes { try HitCollector.collect(p, in: $0, oneEntryPerLine: oneEntry) } }),
                                  !found.isEmpty {
                            results.append(ResultFile(label: url.path, source: .path(url.path), hits: found))
                            hits += found.reduce(0) { $0 + $1.matches.count }
                        }
                    }
                    continue
                }
                let size = ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0
                guard size < 2_000_000_000, let data = try? Data(contentsOf: url, options: size > 64 << 20 ? .alwaysMapped : []) else { continue }
                let enc = TextEncoding.detect(data)
                let utf8 = Data(enc.decode(data).utf8)
                if replace {
                    guard let (out, n) = try? Self.replacing(p, in: utf8, with: replacement), n > 0,
                          let encoded = enc.encode(String(decoding: out, as: UTF8.self)) else { continue }
                    if (try? encoded.write(to: url)) != nil { replaced += n }
                } else if let found = try? utf8.withUnsafeBytes({ try HitCollector.collect(p, in: $0, oneEntryPerLine: oneEntry) }), !found.isEmpty {
                    results.append(ResultFile(label: url.path, source: .path(url.path), hits: found))
                    hits += found.reduce(0) { $0 + $1.matches.count }
                }
            }
            let searched = files.count
            DispatchQueue.main.async {
                progress.close()
                guard let self, let main = self.main else { return }
                if replace {
                    main.refreshChrome()
                    self.status = FindStatus(kind: replaced == 0 ? .notFound : .message,
                                             text: "Replace in Files: \(Self.plural(replaced, "occurrence was", "occurrences were")) replaced")
                } else {
                    let hdr = self.header(text: text, hits: hits, files: results.count, searched: searched)
                    main.showResults(ResultBlock(header: hdr, files: results))
                    self.finishFindAll(hits: hits)
                }
            }
        }
    }

    // MARK: Find in search results

    func showFindInResults(files: [(ResultSource, String, Set<Int>)]) {
        guard let main, !files.isEmpty else { return }
        let w = FindInResultsWindow(state: state)
        guard w.run(over: main.window) else { return }
        state.options = w.options
        state.findText = w.text
        let lineFilter = w.onlyFoundLines
        guard let p = pattern(w.text, w.options) else { return }
        remember()
        var results: [ResultFile] = []
        var hits = 0
        for (source, label, lines) in files {
            let found: [SearchHit]?
            let only = lineFilter ? lines : nil
            if let doc = main.document(for: source) {
                found = try? main.withView(doc) { v in try v.withBytes { try HitCollector.collect(p, in: $0, oneEntryPerLine: settings.oneEntryPerLine, onlyLines: only) } }
            } else if case let .path(path) = source, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                let utf8 = Data(TextEncoding.detect(data).decode(data).utf8)
                found = try? utf8.withUnsafeBytes { try HitCollector.collect(p, in: $0, oneEntryPerLine: settings.oneEntryPerLine, onlyLines: only) }
            } else { found = nil }
            if let f = found, !f.isEmpty {
                results.append(ResultFile(label: label, source: source, hits: f))
                hits += f.reduce(0) { $0 + $1.matches.count }
            }
        }
        let hdr = header(text: w.text, hits: hits, files: results.count, searched: files.count,
                         suffix: lineFilter ? " - Line Filter Mode: only display the filtered results" : "")
        main.resultsPanel.add(ResultBlock(header: hdr, files: results), newTabTitle: "Find in results \(main.resultsPanel.tabs.count)")
        main.setResultsVisible(true)
    }
}

/// "Find In Files progress..." window: current path (shortened in the middle), hits, a bar and Cancel.
final class FindProgressWindow: NSPanel {
    private let pathLabel = NSTextField(labelWithString: "")
    private let hitsLabel = NSTextField(labelWithString: L("Hits: 0"))
    private let bar = NSProgressIndicator()
    private let cancel = NSButton(title: L("Cancel"), target: nil, action: nil)
    private let job: SearchController.Job
    private var closed = false

    init(title: String, job: SearchController.Job) {
        self.job = job
        super.init(contentRect: NSRect(x: 0, y: 0, width: 565, height: 110), styleMask: [.titled], backing: .buffered, defer: true)
        self.title = title
        isReleasedWhenClosed = false
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        bar.isIndeterminate = false; bar.minValue = 0; bar.maxValue = 1
        cancel.target = self; cancel.action = #selector(cancelClicked)
        cancel.keyEquivalent = "\u{1b}"
        let bottom = NSStackView(views: [hitsLabel, NSView(), cancel]); bottom.orientation = .horizontal
        let s = NSStackView(views: [pathLabel, bar, bottom])
        s.orientation = .vertical; s.alignment = .leading; s.spacing = 8
        s.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        s.translatesAutoresizingMaskIntoConstraints = false
        let c = NSView(); contentView = c; c.addSubview(s)
        NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: c.topAnchor), s.bottomAnchor.constraint(equalTo: c.bottomAnchor),
                                     s.leadingAnchor.constraint(equalTo: c.leadingAnchor), s.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                                     bar.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -32),
                                     pathLabel.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -32),
                                     bottom.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -32)])
    }

    func show(over w: NSWindow?) {
        guard !closed else { return }
        if let w { setFrameOrigin(NSPoint(x: w.frame.midX - frame.width / 2, y: w.frame.midY - frame.height / 2)) } else { center() }
        orderFront(nil)
    }

    private var workTitle = ""
    private(set) var isDiscovering = false

    /// First stage: the folder is still being listed; the bar moves without a known end.
    func beginDiscovering(in folder: String) {
        guard !closed, !isDiscovering else { return }
        isDiscovering = true
        workTitle = title
        title = L("Discovering file candidates...")
        pathLabel.stringValue = folder
        bar.isIndeterminate = true
        bar.startAnimation(nil)
    }

    func endDiscovering() {
        guard isDiscovering else { return }
        isDiscovering = false
        title = workTitle
        bar.stopAnimation(nil)
        bar.isIndeterminate = false
    }

    func update(path: String, hits: Int, fraction: Double) {
        guard !closed, !job.cancelled else { return }
        pathLabel.stringValue = path
        hitsLabel.stringValue = L("Hits: \(hits)")
        bar.doubleValue = fraction
    }

    override func close() { closed = true; super.close() }

    @objc private func cancelClicked() {
        job.cancel()
        cancel.isEnabled = false
        pathLabel.stringValue = L("Cancelling operation, please wait...")
    }
}

/// Modal "Find in search results" window.
final class FindInResultsWindow: NSObject, NSComboBoxDelegate {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200), styleMask: [.titled], backing: .buffered, defer: true)
    private let field = NSComboBox()
    private let onlyLines = NSButton(checkboxWithTitle: L("Search only in found lines"), target: nil, action: nil)
    private let wholeWord = NSButton(checkboxWithTitle: L("Match whole word only"), target: nil, action: nil)
    private let matchCase = NSButton(checkboxWithTitle: L("Match case"), target: nil, action: nil)
    private let normal = NSButton(radioButtonWithTitle: L("Normal"), target: nil, action: nil)
    private let extended = NSButton(radioButtonWithTitle: L("Extended (\\n, \\r, \\t, \\0, \\x…)"), target: nil, action: nil)
    private let regex = NSButton(radioButtonWithTitle: L("Regular expression"), target: nil, action: nil)
    private let dot = NSButton(checkboxWithTitle: L(". matches newline"), target: nil, action: nil)
    private(set) var options: SearchOptions
    var text: String { field.stringValue }
    var onlyFoundLines: Bool { onlyLines.state == .on }

    init(state: FindState) {
        options = state.options
        super.init()
        panel.title = L("Find in search results")
        field.stringValue = state.findText
        field.addItems(withObjectValues: state.findHistory.items)
        field.completes = false
        field.setAccessibilityLabel(L("Find what"))
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true
        wholeWord.state = options.wholeWord ? .on : .off
        matchCase.state = options.matchCase ? .on : .off
        normal.state = options.mode == .normal ? .on : .off
        extended.state = options.mode == .extended ? .on : .off
        regex.state = options.mode == .regex ? .on : .off
        dot.state = options.dotMatchesNewline ? .on : .off
        for b in [wholeWord, matchCase, normal, extended, regex, dot] { b.target = self; b.action = #selector(changed(_:)) }
        let findAll = NSButton(title: L("Find All"), target: self, action: #selector(ok))
        findAll.keyEquivalent = "\r"
        let close = NSButton(title: L("Close"), target: self, action: #selector(cancel))
        close.keyEquivalent = "\u{1b}"
        let top = NSStackView(views: [NSTextField(labelWithString: L("Find what:")), field]); top.orientation = .horizontal
        let modes = NSStackView(views: [NSTextField(labelWithString: L("Search Mode")), normal, extended, NSStackView(views: [regex, dot])])
        modes.orientation = .vertical; modes.alignment = .leading; modes.spacing = 4
        let opts = NSStackView(views: [onlyLines, wholeWord, matchCase]); opts.orientation = .vertical; opts.alignment = .leading; opts.spacing = 5
        let buttons = NSStackView(views: [NSView(), close, findAll]); buttons.orientation = .horizontal
        let s = NSStackView(views: [top, opts, modes, buttons])
        s.orientation = .vertical; s.alignment = .leading; s.spacing = 12
        s.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)
        s.translatesAutoresizingMaskIntoConstraints = false
        let c = NSView(); panel.contentView = c; c.addSubview(s)
        NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: c.topAnchor), s.bottomAnchor.constraint(equalTo: c.bottomAnchor),
                                     s.leadingAnchor.constraint(equalTo: c.leadingAnchor), s.trailingAnchor.constraint(equalTo: c.trailingAnchor),
                                     buttons.widthAnchor.constraint(equalTo: s.widthAnchor, constant: -32)])
        refresh()
    }

    private func refresh() {
        wholeWord.isEnabled = options.mode != .regex
        dot.isEnabled = options.mode == .regex
    }

    @objc private func changed(_ b: NSButton) {
        if b === normal { options.mode = .normal }
        if b === extended { options.mode = .extended }
        if b === regex { options.mode = .regex; wholeWord.state = .off }
        options.wholeWord = wholeWord.state == .on && options.mode != .regex
        options.matchCase = matchCase.state == .on
        options.dotMatchesNewline = dot.state == .on
        refresh()
    }

    @objc private func ok() { NSApp.stopModal(withCode: .OK) }
    @objc private func cancel() { NSApp.stopModal(withCode: .cancel) }

    func run(over w: NSWindow?) -> Bool {
        if let w { panel.setFrameOrigin(NSPoint(x: w.frame.midX - panel.frame.width / 2, y: w.frame.midY)) } else { panel.center() }
        panel.makeFirstResponder(field)
        let r = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return r == .OK && !field.stringValue.isEmpty
    }
}
