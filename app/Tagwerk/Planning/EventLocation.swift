import Foundation

struct EventLocation {
    let text: String

    init?(_ text: String?) {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.text = text
    }

    var mapsSearchURL: URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "query", value: text)]
        // A literal plus may otherwise be interpreted as a space by the receiving app.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}
