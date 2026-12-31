import Foundation
import Testing
@testable import Tagwerk

struct EventWebLinkTests {
    @Test(arguments: [
        ("https://meet.example.com/room?id=42&name=a%2Fb#join", "meet.example.com"),
        ("HTTP://EXAMPLE.COM:8080/a", "EXAMPLE.COM"),
        ("https://meet.example.com./", "meet.example.com."),
        ("https://xn--bcher-kva.de/room", "xn--bcher-kva.de")
    ])
    func keepsDestinationAndEntireURL(address: String, host: String) throws {
        let url = try #require(URL(string: address, encodingInvalidCharacters: false))
        let link = try #require(EventWebLink(url))
        #expect(link.host == host)
        #expect(link.url.absoluteString == url.absoluteString)
    }

    @Test(arguments: [
        "tagwerk://task/123", "tagwerk://plan/today", "calshow:123",
        "mailto:person@example.com", "file:///tmp/room", "javascript:alert(1)", "ftp://example.com/room",
        "https:/example.com", "https:///room", "//example.com/room", "/room", "example.com/room",
        "https://alice:secret@example.com", "https://alice@example.com", "https://:secret@example.com",
        "https://@example.com", "https://:@example.com", "https://example.com%40other.com",
        "https://example.com:0", "https://example.com:65536", "https://example.com:999999999999999999999999",
        "https://example..com", "https://.example.com", "https://-example.com", "https://example-.com",
        "https://a_b.example.com", "https://example%2Ecom", "https://example.com%0A",
        "http://localhost", "http://foo.LOCALHOST.", "http://printer", "http://printer.local",
        "https://portal.example.internal", "http://router.home.arpa", "http://127.0.0.1",
        "http://192.168.1.1", "http://2130706433", "http://0x7f.0x0.0x0.0x1", "http://[::1]"
    ])
    func hidesUnsupportedAddresses(_ address: String) {
        #expect(EventWebLink(URL(string: address)) == nil)
    }

    @Test func searchActionRequiresTheSameDestinationAfterResolvingTheEvent() throws {
        let url = try #require(URL(string: "https://meet.example.com/room?id=42#join"))
        let link = try #require(EventWebLink(url))
        #expect(link.confirmedURL(matching: url) == url)
        #expect(link.confirmedURL(matching: nil) == nil)
        #expect(link.confirmedURL(matching: URL(string: "tagwerk://plan/today")) == nil)
        #expect(link.confirmedURL(matching: URL(string: "https://other.example.com/room?id=42#join")) == nil)
        #expect(link.confirmedURL(matching: URL(string: "https://meet.example.com/room?id=43#join")) == nil)
        #expect(link.confirmedURL(matching: URL(string: "https://meet.example.com/room?id=42#leave")) == nil)
    }

    @Test func hidesMissingAndRelativeURLs() throws {
        #expect(EventWebLink(nil) == nil)
        let base = try #require(URL(string: "https://example.com/"))
        let relative = try #require(URL(string: "meeting", relativeTo: base))
        #expect(EventWebLink(relative) == nil)
    }
}
