import Foundation

enum ThirdPartyNotices {
    static let text: String = {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "Lizenzhinweise nicht verfügbar.")
        }
        return text
    }()
}
