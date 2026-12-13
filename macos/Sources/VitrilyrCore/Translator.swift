import Foundation

public struct Translator: Sendable {
    public enum Language: Int, Sendable { case en, es, zh }

    private var catalog: [String: [String]] = [:]
    private var reverse: [String: String] = [:]

    public init(catalogs: [Data]) {
        for data in catalogs {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { continue }
            catalog.merge(object) { _, new in new }
        }
        for (key, values) in catalog {
            for value in values where reverse[value] == nil { reverse[value] = key }
        }
    }

    public static func language(_ setting: String, preferred: [String] = Locale.preferredLanguages) -> Language {
        let code = setting == "auto" ? (preferred.first ?? "en") : setting
        if code.hasPrefix("es") { return .es }
        if code.hasPrefix("zh") { return .zh }
        return .en
    }

    public func translate(_ text: String, _ language: Language) -> String {
        let key = catalog[text] != nil ? text : reverse[text]
        guard let key, let values = catalog[key] else { return text }
        switch language {
        case .en: return key
        case .es: return values.first ?? key
        case .zh: return values.count > 1 ? values[1] : key
        }
    }
}
