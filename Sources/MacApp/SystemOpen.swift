import AppKit

/// Every hand-off to another app (browser, Finder, Terminal, a default viewer) goes through here, so the self-test
/// can run the real commands without opening anything on the user's Mac: while it runs, the requests are only
/// recorded in `requests`.
enum SystemOpen {
    private(set) static var requests: [URL] = []

    @discardableResult
    static func open(_ url: URL) -> Bool {
        if SelfTest.running { requests.append(url); return true }
        return NSWorkspace.shared.open(url)
    }

    static func open(_ urls: [URL], withApplicationAt app: URL, configuration: NSWorkspace.OpenConfiguration,
                     completionHandler: ((NSRunningApplication?, Error?) -> Void)? = nil) {
        if SelfTest.running { requests += urls; completionHandler?(nil, nil); return }
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: configuration, completionHandler: completionHandler)
    }

    static func reveal(_ urls: [URL]) {
        if SelfTest.running { requests += urls; return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
