import AppKit
import EditorCore

extension SelfTest {
    /// M6 part 6: Help menu, Check for Updates…, Debug Info.
    static func helpTests(dir: URL) {
        let s = AppState.shared.settings
        let recentKeep = RecentMenuDelegate(), windowKeep = WindowMenuDelegate()
        let main = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recentKeep, windowDelegate: windowKeep)
        let appItems = main.items.first?.submenu?.items.map(\.title) ?? []
        check(Array(appItems.prefix(2)) == ["About \(AppFolders.appName)", "Check for Updates…"], "app menu: About, then Check for Updates…")
        let help = main.items.first { $0.title == "Help" }?.submenu?.items.map(\.title) ?? []
        // This build has no web links set, so only the two items (links appear when branding.env sets them).
        check(help.filter { !$0.isEmpty } == ["Command Line Arguments…", "Writing Extensions", "Debug Info…"], "Help menu: Command Line Arguments…, Writing Extensions, Debug Info… (no links configured)")
        check(Updater.alert(for: .notConfigured, userInitiated: true)?.informativeText.contains("UPDATE_FEED_URL") == true
              && Updater.alert(for: .notConfigured, userInitiated: false) == nil, "no feed: the menu item says so; the automatic check stays quiet")

        // Outcomes.
        let new = AppUpdate(version: "v0.9.0", page: URL(string: "https://example.com/r"))
        check(Updater.outcome(of: new, current: "0.0.1", userInitiated: false, skipped: "") == .available(new, current: "0.0.1"), "a newer version is offered")
        check(Updater.outcome(of: new, current: "0.0.1", userInitiated: false, skipped: "v0.9.0") == .skipped(new)
              && Updater.outcome(of: new, current: "0.0.1", userInitiated: true, skipped: "v0.9.0") == .available(new, current: "0.0.1"),
              "a skipped version is offered again only when asked for")
        check(Updater.outcome(of: new, current: "0.9.0", userInitiated: true, skipped: "") == .upToDate(current: "0.9.0", page: new.page), "same version: up to date")
        let upToDate = Updater.alert(for: .upToDate(current: "0.9.0", page: new.page), userInitiated: true)
        check(upToDate?.buttons.map(\.title) == ["OK", "Release Notes"] && Updater.alert(for: .upToDate(current: "1", page: nil), userInitiated: false) == nil,
              "up to date: OK / Release Notes when asked; silent on an automatic check")
        s.autoUpdateMode = 2
        let offer = Updater.alert(for: .available(new, current: "0.0.1"), userInitiated: false)
        check(offer?.messageText == "\(AppFolders.appName) 0.9.0 is available" && offer?.buttons.map(\.title) == ["Open Release Page", "Later", "Skip This Version"]
              && offer?.suppressionButton?.state == .on, "offer: version, Open Release Page / Later / Skip This Version, automatic checks box on")
        s.autoUpdateMode = 0
        check(Updater.alert(for: .available(AppUpdate(version: "1", download: URL(string: "https://e.com/a.dmg")), current: "0"), userInitiated: true)?
              .buttons.first?.title == "Download" && Updater.alert(for: .available(new, current: "0"), userInitiated: true)?.suppressionButton?.state == .off,
              "a download link gives Download; the box follows the Auto-updater setting")

        // The whole check against a feed file (no network).
        let feed = dir.appendingPathComponent("feed.json")
        try? Data(#"{"version":"0.9.0","page":"https://example.com/r","notes":"n"}"#.utf8).write(to: feed)
        var got: Updater.Outcome?
        var finished = false
        s.lastUpdateCheck = 0
        Updater.check(userInitiated: true, feed: feed, current: "0.0.1", present: { o, _ in got = o }, done: { finished = true })
        let deadline = Date().addingTimeInterval(10)
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if case .available(let u, _) = got { check(u.version == "0.9.0" && s.lastUpdateCheck > 0, "check reads the feed and records the time") }
        else { check(false, "check reads the feed (got \(String(describing: got)))") }
        try? Data("oops".utf8).write(to: feed)
        got = nil; finished = false
        Updater.check(userInitiated: true, feed: feed, current: "0.0.1", present: { o, _ in got = o }, done: { finished = true })
        while !finished && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        if case .failed(let why) = got { check(why.contains("couldn't be read"), "a broken feed: Couldn't check for updates") } else { check(false, "broken feed fails") }
        // Automatic checks: due only for the chosen moment and with a feed (none in this build).
        s.autoUpdateMode = 1
        check(!Updater.automaticCheckDue(mode: 1) && !Updater.automaticCheckDue(mode: 2), "no feed in this build: no automatic checks")
        s.autoUpdateMode = 1

        // Debug Info.
        DebugInfoWindow.shared.show()
        let info = DebugInfoWindow.shared.textView.string
        check(info.hasPrefix("\(AppFolders.appName) ") && info.contains("Scintilla 5.") && info.contains("macOS") && info.contains("Display 1")
              && info.contains("Settings folder"), "Debug Info lists version, libraries, macOS, displays and settings")
        let copy = SelfTest.button(DebugInfoWindow.shared.window!.contentView!, "Copy debug info to clipboard")
        let pb = NSPasteboard(name: .init("texteditor.selftest.debuginfo"))
        DebugInfoWindow.pasteboard = pb
        copy?.performClick(nil)
        check(pb.string(forType: .string) == info, "Copy debug info to clipboard")
        DebugInfoWindow.pasteboard = .general
        pb.releaseGlobally()
        DebugInfoWindow.shared.close()
    }
}
