import AppKit
import ObjectiveC
import EditorCore

private var englishTitleKey: UInt8 = 0

extension NSMenuItem {
    /// The English title of an item made by the menu builder, for code that finds items by name (and for reading
    /// Notepad++'s contextMenu.xml, whose names are English) whatever the interface language.
    var englishTitle: String? {
        get { objc_getAssociatedObject(self, &englishTitleKey) as? String }
        set { objc_setAssociatedObject(self, &englishTitleKey, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }
    /// English title, else the shown one.
    var nameForMatching: String { englishTitle ?? title }
}

extension NSMenu {
    /// The item with this English title (or shown title, for items not made by the menu builder).
    func item(english: String) -> NSMenuItem? { items.first { $0.englishTitle == english } ?? items.first { $0.title == english } }
}
