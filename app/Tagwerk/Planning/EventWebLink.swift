import Foundation

/// A web address from the calendar's URL field, with the full destination host for display.
struct EventWebLink {
    let url: URL
    let host: String

    init?(_ url: URL?) {
        guard let url, url.baseURL == nil,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              components.percentEncodedUser == nil, components.percentEncodedPassword == nil,
              components.rangeOfPort == nil || components.port.map((1...65535).contains) == true,
              let host = components.encodedHost, Self.isWebDomain(host) else { return nil }
        self.url = url
        self.host = host
    }

    /// A search result can outlive a calendar edit, including a change to the meeting token alone.
    func confirmedURL(matching current: URL?) -> URL? {
        current == url ? url : nil
    }

    /// Use the ASCII domain from the URL authority, including punycode for international names.
    /// Checking the name locally avoids resolving or contacting the destination when the sheet opens.
    private static func isWebDomain(_ host: String) -> Bool {
        let name = host.hasSuffix(".") ? host.dropLast().lowercased() : host.lowercased()
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard name.utf8.count <= 253, labels.count > 1, let suffix = labels.last,
              suffix.wholeMatch(of: #/[a-z]{2,63}|xn--[a-z0-9-]+/#) != nil,
              !["home", "internal", "lan", "local", "localhost"].contains(suffix),
              name != "home.arpa", !name.hasSuffix(".home.arpa") else { return false }
        return labels.allSatisfy { $0.wholeMatch(of: #/[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?/#) != nil }
    }
}
