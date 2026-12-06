import Foundation

/// The text shown for `key`, which is the English text itself, in the language of the application.
/// Without a translation (the command-line tool, the tests, a language not translated) it is the key.
/// Arguments are strings, placed with `%@` or `%1$@`, `%2$@` when a translation must reorder them.
public func L(_ key: String, _ arguments: String...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

/// "3 tracks", with the plural forms of the language: the key is "%lld " followed by the English plural.
public func counted(_ count: Int, _ one: String, _ many: String) -> String {
    let key = "%lld " + many
    let missing = "\u{1}"
    let format = Bundle.main.localizedString(forKey: key, value: missing, table: "Plurals")
    if format == missing { return "\(count) \(count == 1 ? one : many)" }
    return String.localizedStringWithFormat(format, count)
}
