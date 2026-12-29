import Foundation
import Testing
@testable import Tagwerk

struct EventLocationTests {
    @Test(arguments: [nil, "", " \t\n\u{00a0}"] as [String?])
    func blankLocationsHaveNoActions(_ text: String?) {
        #expect(EventLocation(text) == nil)
    }

    @Test func preservesTheCalendarLocationForCopying() throws {
        let text = "  Café A+B\nMüllerstraße 7  "
        let location = try #require(EventLocation(text))
        #expect(location.text == text)
    }

    @Test func mapsSearchEncodesTheEntireLocationAsOneQueryValue() throws {
        let text = "Café A+B & Söhne #2, 100% / Berlin?\nMüllerstraße = 7"
        let location = try #require(EventLocation(text))
        let url = try #require(location.mapsSearchURL)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https")
        #expect(components.host == "maps.apple.com")
        #expect(components.path == "/search")
        #expect(components.fragment == nil)
        #expect(components.queryItems == [URLQueryItem(name: "query", value: text)])
        let encodedQuery = try #require(components.percentEncodedQuery)
        #expect(encodedQuery.contains("A%2BB"))
        #expect(!encodedQuery.contains("+"))
    }
}
