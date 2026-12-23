import AppKit
import EditorCore

/// Controls bound to settings for the Preferences pages. Every change is saved at once, applied to every window, and
/// then each control re-reads its value and whether it is enabled (options that depend on another option grey out).
final class PrefForm: NSObject, NSTextFieldDelegate {
    var handlers: [UI.Handler] = []
    private var refreshers: [() -> Void] = []
    private var textSetters: [ObjectIdentifier: (String) -> Void] = [:]
    /// Runs after every change (the window applies settings to every editor).
    var onChange: (() -> Void)?
    var settings: EditorSettings { AppState.shared.settings }
    private(set) var loading = false

    func changed() {
        onChange?()
        refresh()
    }

    func refresh() {
        loading = true
        for r in refreshers { r() }
        loading = false
    }

    private func track(_ c: NSControl, enabled: (() -> Bool)?, _ load: @escaping () -> Void) {
        refreshers.append { [weak c] in
            load()
            if let enabled, let c { c.isEnabled = enabled() }
        }
    }

    // MARK: Check boxes and radio buttons

    func check(_ title: String, get: @escaping () -> Bool, set: @escaping (Bool) -> Void, enabled: (() -> Bool)? = nil) -> NSButton {
        let b = UI.check(title, &handlers) { [weak self] b in
            guard self?.loading == false else { return }
            set(b.state == .on); self?.changed()
        }
        track(b, enabled: enabled) { [weak b] in b?.state = get() ? .on : .off }
        return b
    }
    func check(_ title: String, _ kp: WritableKeyPath<EditorSettings, Bool>, enabled: (() -> Bool)? = nil, then: (() -> Void)? = nil) -> NSButton {
        check(title, get: { AppState.shared.settings[keyPath: kp] }, set: { var s = AppState.shared.settings; s[keyPath: kp] = $0; then?() }, enabled: enabled)
    }

    func radios(_ titles: [String], get: @escaping () -> Int, set: @escaping (Int) -> Void, enabled: (() -> Bool)? = nil,
                values: [Int]? = nil, horizontal: Bool = false) -> NSStackView {
        var buttons: [NSButton] = []
        let vals = values ?? Array(titles.indices)
        for (i, t) in titles.enumerated() {
            let b = UI.radio(t, &handlers) { [weak self] in
                guard self?.loading == false else { return }
                set(vals[i]); self?.changed()
            }
            buttons.append(b)
            track(b, enabled: enabled) { [weak b] in b?.state = get() == vals[i] ? .on : .off }
        }
        return horizontal ? UI.row(buttons, spacing: 14) : UI.column(buttons, spacing: 4)
    }
    func radios(_ titles: [String], _ kp: WritableKeyPath<EditorSettings, Int>, enabled: (() -> Bool)? = nil, values: [Int]? = nil,
                horizontal: Bool = false, then: (() -> Void)? = nil) -> NSStackView {
        radios(titles, get: { AppState.shared.settings[keyPath: kp] }, set: { var s = AppState.shared.settings; s[keyPath: kp] = $0; then?() },
               enabled: enabled, values: values, horizontal: horizontal)
    }

    // MARK: Pop-ups, sliders, numbers, text

    func popup(_ titles: [String], get: @escaping () -> Int, set: @escaping (Int) -> Void, enabled: (() -> Bool)? = nil) -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItems(withTitles: titles)
        let h = UI.Handler { [weak self, weak p] _ in
            guard self?.loading == false, let p else { return }
            set(p.indexOfSelectedItem); self?.changed()
        }
        handlers.append(h)
        p.target = h; p.action = #selector(UI.Handler.fire(_:))
        track(p, enabled: enabled) { [weak p] in p?.selectItem(at: get()) }
        return p
    }
    func popup(_ titles: [String], _ kp: WritableKeyPath<EditorSettings, Int>, enabled: (() -> Bool)? = nil, then: (() -> Void)? = nil) -> NSPopUpButton {
        popup(titles, get: { AppState.shared.settings[keyPath: kp] }, set: { var s = AppState.shared.settings; s[keyPath: kp] = $0; then?() }, enabled: enabled)
    }

    func slider(_ range: ClosedRange<Int>, get: @escaping () -> Int, set: @escaping (Int) -> Void, enabled: (() -> Bool)? = nil,
                step: Int = 1, width: CGFloat = 160, label: String? = nil) -> NSView {
        let valueLabel = NSTextField(labelWithString: "")
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        let s = NSSlider(value: Double(get()), minValue: Double(range.lowerBound), maxValue: Double(range.upperBound), target: nil, action: nil)
        s.numberOfTickMarks = min(31, (range.upperBound - range.lowerBound) / step + 1)
        s.allowsTickMarkValuesOnly = true
        s.isVertical = false
        s.widthAnchor.constraint(equalToConstant: width).isActive = true
        if let label { s.setAccessibilityLabel(label) }
        let h = UI.Handler { [weak self, weak s] _ in
            guard self?.loading == false, let s else { return }
            let v = Int((s.doubleValue / Double(step)).rounded()) * step
            set(v); valueLabel.stringValue = String(v); self?.changed()
        }
        handlers.append(h)
        s.target = h; s.action = #selector(UI.Handler.fire(_:))
        s.isContinuous = true
        track(s, enabled: enabled) { [weak s] in s?.integerValue = get(); valueLabel.stringValue = String(get()) }
        return UI.row([s, valueLabel], spacing: 6)
    }

    func number(_ range: ClosedRange<Int>, get: @escaping () -> Int, set: @escaping (Int) -> Void, enabled: (() -> Bool)? = nil,
                width: CGFloat = 60, label: String? = nil) -> NSTextField {
        let f = NSTextField(string: "")
        f.alignment = .right
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        if let label { f.setAccessibilityLabel(label) }
        let fmt = NumberFormatter()
        fmt.allowsFloats = false
        fmt.minimum = NSNumber(value: range.lowerBound); fmt.maximum = NSNumber(value: range.upperBound)
        f.formatter = fmt
        f.delegate = self
        textSetters[ObjectIdentifier(f)] = { v in if let n = Int(v) { set(min(range.upperBound, max(range.lowerBound, n))) } }
        track(f, enabled: enabled) { [weak f] in if f?.currentEditor() == nil { f?.integerValue = get() } }
        return f
    }
    func number(_ range: ClosedRange<Int>, _ kp: WritableKeyPath<EditorSettings, Int>, enabled: (() -> Bool)? = nil, width: CGFloat = 60,
                label: String? = nil) -> NSTextField {
        number(range, get: { AppState.shared.settings[keyPath: kp] }, set: { var s = AppState.shared.settings; s[keyPath: kp] = $0 },
               enabled: enabled, width: width, label: label)
    }

    func text(get: @escaping () -> String, set: @escaping (String) -> Void, enabled: (() -> Bool)? = nil, width: CGFloat = 220,
              placeholder: String? = nil, label: String? = nil) -> NSTextField {
        let f = NSTextField(string: "")
        f.placeholderString = placeholder
        // Short fields (a character or an extension) keep their size; longer ones may grow with the page.
        (width < 100 ? f.widthAnchor.constraint(equalToConstant: width) : f.widthAnchor.constraint(greaterThanOrEqualToConstant: width)).isActive = true
        if let label { f.setAccessibilityLabel(label) }
        f.delegate = self
        textSetters[ObjectIdentifier(f)] = set
        track(f, enabled: enabled) { [weak f] in if f?.currentEditor() == nil { f?.stringValue = get() } }
        return f
    }
    func text(_ kp: WritableKeyPath<EditorSettings, String>, enabled: (() -> Bool)? = nil, width: CGFloat = 220, placeholder: String? = nil,
              label: String? = nil) -> NSTextField {
        text(get: { AppState.shared.settings[keyPath: kp] }, set: { var s = AppState.shared.settings; s[keyPath: kp] = $0 },
             enabled: enabled, width: width, placeholder: placeholder, label: label)
    }

    func controlTextDidChange(_ n: Notification) {
        guard !loading, let f = n.object as? NSTextField, let set = textSetters[ObjectIdentifier(f)] else { return }
        set(f.stringValue)
        onChange?()
        loading = true
        for r in refreshers { r() }
        loading = false
    }

    /// The text field typed in last (Print › Variable › Add puts the variable there).
    private weak var lastField: NSTextField?
    func controlTextDidBeginEditing(_ n: Notification) { lastField = n.object as? NSTextField }

    func insertIntoLastField(_ text: String) {
        guard let f = lastField, let set = textSetters[ObjectIdentifier(f)] else { return }
        if let editor = f.currentEditor() {
            editor.insertText(text)
        } else {
            f.stringValue += text
        }
        set(f.stringValue)
        changed()
    }

        /// A folder path field with a "…" button.
    func folder(get: @escaping () -> String, set: @escaping (String) -> Void, enabled: (() -> Bool)? = nil, title: String) -> NSView {
        let f = text(get: get, set: set, enabled: enabled, width: 260)
        let b = UI.button("…", &handlers) { [weak self, weak f] _ in
            let p = NSOpenPanel()
            p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
            p.message = title
            if p.runModal() == .OK, let u = p.url { set(u.path); f?.stringValue = u.path; self?.changed() }
        }
        b.setAccessibilityLabel(title)
        track(b, enabled: enabled) {}
        return UI.row([f, b], spacing: 4)
    }

    /// Any other control that must follow the settings.
    func follow(_ refresh: @escaping () -> Void) { refreshers.append(refresh) }

    // MARK: Layout

    static func note(_ text: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = 460
        return l
    }

    /// A page: a bold title over its groups.
    static func page(_ title: String, _ items: [NSView]) -> NSStackView {
        let s = UI.column([UI.label(L(UIText(key: title)), bold: true)] + items, spacing: 12)
        for v in items where v is GroupBox { v.trailingAnchor.constraint(lessThanOrEqualTo: s.trailingAnchor).isActive = true }
        return s
    }

    static func indent(_ v: NSView, by points: CGFloat = 20) -> NSView {
        let pad = NSView()
        pad.translatesAutoresizingMaskIntoConstraints = false
        pad.widthAnchor.constraint(equalToConstant: points).isActive = true
        return UI.row([pad, v], spacing: 0)
    }
}
