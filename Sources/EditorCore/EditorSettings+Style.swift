import Foundation

/// Themes, Dark Mode and the User Defined Language window (M5).
extension EditorSettings {
    private func int(_ k: String, _ d: Int, _ r: ClosedRange<Int>) -> Int {
        min(r.upperBound, max(r.lowerBound, defaults.object(forKey: k) == nil ? d : defaults.integer(forKey: k)))
    }

    /// Dark Mode page: 0 light, 1 dark, 2 follow macOS (default).
    public var appearanceMode: Int { get { int("appearanceMode", 2, 0...2) } nonmutating set { defaults.set(newValue, forKey: "appearanceMode") } }
    /// The theme used in light appearance and in dark appearance (each remembered separately, as the original).
    public var lightTheme: String { get { defaults.string(forKey: "lightTheme") ?? ThemeStore.defaultLight } nonmutating set { defaults.set(newValue, forKey: "lightTheme") } }
    public var darkTheme: String { get { defaults.string(forKey: "darkTheme") ?? ThemeStore.defaultDark } nonmutating set { defaults.set(newValue, forKey: "darkTheme") } }
    /// Dark Mode tones: 0 Black (default), 1 Red, 2 Green, 3 Blue, 4 Purple, 5 Cyan, 6 Olive, 7 Customized.
    public var darkTone: Int { get { int("darkTone", 0, 0...7) } nonmutating set { defaults.set(newValue, forKey: "darkTone") } }
    /// Customized tone colours (0xRRGGBB), in the order of `ToneColors.labels`; empty until the user customizes.
    public var customTone: [Int] {
        get { (defaults.array(forKey: "customTone") as? [Int]) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: "customTone") }
    }
    /// Style Configurator › Global override switches.
    public var globalOverride: OverrideFlags {
        get { OverrideFlags(rawValue: defaults.integer(forKey: "globalOverride")) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "globalOverride") }
    }
    /// User Defined Language window: docked beside the editor (true) or floating (default).
    public var udlDocked: Bool { get { defaults.bool(forKey: "udlDocked") } nonmutating set { defaults.set(newValue, forKey: "udlDocked") } }
    /// Window transparency (Style Configurator and UDL window): on/off and level 20–255.
    public var styleConfiguratorAlpha: Int { get { int("styleConfiguratorAlpha", 200, 20...255) } nonmutating set { defaults.set(newValue, forKey: "styleConfiguratorAlpha") } }
    public var styleConfiguratorTransparent: Bool { get { defaults.bool(forKey: "styleConfiguratorTransparent") } nonmutating set { defaults.set(newValue, forKey: "styleConfiguratorTransparent") } }
    public var udlTransparent: Bool { get { defaults.bool(forKey: "udlTransparent") } nonmutating set { defaults.set(newValue, forKey: "udlTransparent") } }
    public var udlAlpha: Int { get { int("udlAlpha", 200, 20...255) } nonmutating set { defaults.set(newValue, forKey: "udlAlpha") } }
}

/// Dark Mode tones: tints for the parts of the window the app draws itself (tab bar, status bar, panel headers,
/// panel lists). System menus and system dialogs keep the macOS look.
public enum ToneColors {
    public static let labels = ["Content background", "Hot track item", "Control background", "Dialog background", "Error",
                                "Text", "Darker text", "Disabled text", "Edge", "Link", "Edge highlight", "Edge disabled"]
    public static let names = ["Black", "Red", "Green", "Blue", "Purple", "Cyan", "Olive", "Customized"]

    /// Our own tone colours, in the order of `labels`.
    public static func preset(_ tone: Int) -> [Int] {
        let tints: [(Int, Int, Int)] = [(0, 0, 0), (60, 10, 10), (10, 45, 15), (10, 25, 60), (40, 15, 55), (5, 45, 50), (40, 40, 10)]
        let (r, g, b) = tints[max(0, min(tone, tints.count - 1))]
        func shade(_ base: Int, _ k: Double) -> Int {
            let c = [base + Int(Double(r) * k), base + Int(Double(g) * k), base + Int(Double(b) * k)].map { min(255, max(0, $0)) }
            return (c[0] << 16) | (c[1] << 8) | c[2]
        }
        return [shade(0x20, 0.5), shade(0x40, 0.9), shade(0x2A, 0.6), shade(0x26, 0.5), 0xD84040,
                0xE0E0E0, 0xB0B0B0, 0x707070, shade(0x50, 0.8), 0x6FA8E8, shade(0x80, 1.0), shade(0x40, 0.4)]
    }
}
