import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct ParkedShareExpiryTests {
    @Test func expiryUsesInboxMaximumAgeAndHighlightsTheLast48Hours() {
        let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
        let deadline = createdAt.addingTimeInterval(ShareInbox.maximumAge)
        let warningStart = deadline.addingTimeInterval(-48 * 60 * 60)

        #expect(ParkedShareExpiry(createdAt: createdAt, now: createdAt).date == deadline)
        #expect(ParkedShareExpiry(createdAt: createdAt, now: warningStart.addingTimeInterval(-1)).status == .scheduled)
        #expect(ParkedShareExpiry(createdAt: createdAt, now: warningStart).status == .endingSoon)
        #expect(ParkedShareExpiry(createdAt: createdAt, now: deadline).status == .endingSoon)
        #expect(ParkedShareExpiry(createdAt: createdAt, now: deadline.addingTimeInterval(1)).status == .ended)
    }

    @Test func deadlineCopyUsesTheRequestedLanguageAndLocalTimeZone() throws {
        let createdAt = try #require(ISO8601DateFormatter().date(from: "2027-05-04T09:37:00Z"))
        let deadline = createdAt.addingTimeInterval(ShareInbox.maximumAge)
        let timeZone = try #require(TimeZone(secondsFromGMT: 3600))
        let german = Locale(identifier: "de_DE")
        let english = Locale(identifier: "en_US")

        let scheduled = ParkedShareExpiry(createdAt: createdAt, now: createdAt)
        let germanLabel = scheduled.label(locale: german, timeZone: timeZone)
        let englishLabel = scheduled.label(locale: english, timeZone: timeZone)
        #expect(germanLabel.hasPrefix("Aufbewahrungsfrist: "))
        #expect(germanLabel.contains("Mai"))
        #expect(germanLabel.contains("10:37"))
        #expect(englishLabel.hasPrefix("Retention deadline: "))
        #expect(englishLabel.contains("May"))
        #expect(englishLabel.contains("10:37"))

        let endingSoon = ParkedShareExpiry(createdAt: createdAt, now: deadline.addingTimeInterval(-60))
        let ended = ParkedShareExpiry(createdAt: createdAt, now: deadline.addingTimeInterval(60))
        #expect(endingSoon.label(locale: german, timeZone: timeZone).hasPrefix("Aufbewahrungsfrist endet bald: "))
        #expect(endingSoon.label(locale: english, timeZone: timeZone).hasPrefix("Retention ends soon: "))
        #expect(ended.label(locale: german, timeZone: timeZone).hasPrefix("Aufbewahrungsfrist abgelaufen: "))
        #expect(ended.label(locale: english, timeZone: timeZone).hasPrefix("Retention period ended: "))
        #expect(ParkedShareExpiry.retentionText(locale: german) == "Geteilte Inhalte werden höchstens 14 Tage aufbewahrt.")
        #expect(ParkedShareExpiry.retentionText(locale: english) == "Shared items are kept for up to 14 days.")
    }
}
