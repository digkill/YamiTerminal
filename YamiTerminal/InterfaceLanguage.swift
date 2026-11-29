import AppKit

enum InterfaceLanguage {
    private static let choices = [
        ("en", "English"), ("ru", "Русский"), ("th", "ไทย"), ("zh-Hans", "简体中文"),
        ("ko", "한국어"), ("ja", "日本語"), ("fr", "Français"), ("de", "Deutsch"), ("es", "Español")
    ]
    // AppKit and Foundation both read this per-app language preference at launch.
    private static let key = "AppleLanguages"

    static func menu(target: AppDelegate) -> NSMenu {
        let menu = NSMenu(title: String(localized: "Language"))
        let selected = UserSettings.shared.language.flatMap { language in
            choices.first { Locale(identifier: $0.0).language.languageCode == Locale(identifier: language).language.languageCode }?.0
        }

        func add(_ title: String, language: String?) {
            let item = menu.addItem(withTitle: title, action: #selector(AppDelegate.chooseLanguage(_:)), keyEquivalent: "")
            item.target = target
            item.representedObject = language
            item.state = language == selected ? .on : .off
        }
        add(String(localized: "System Default"), language: nil)
        menu.addItem(.separator())
        for (code, name) in choices { add(name, language: code) }
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Applies on next launch"), action: nil, keyEquivalent: "")
        return menu
    }

    static func applySavedPreference() {
        let language = UserSettings.shared.language
        let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        guard (domain?[key] as? [String])?.first != language else { return }
        if let language {
            UserDefaults.standard.set([language], forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func select(_ item: NSMenuItem) {
        UserSettings.shared.language = item.representedObject as? String
        applySavedPreference()
        for option in item.menu?.items ?? [] where option.action == item.action {
            option.state = option === item ? .on : .off
        }
    }
}
