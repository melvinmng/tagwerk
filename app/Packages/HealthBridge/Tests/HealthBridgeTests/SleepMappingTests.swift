import Foundation
import HealthKit
import Testing
@testable import HealthBridge

struct SleepMappingTests {
    @Test func neitherGeneralConsentNorOneSleepScopeAsksForTheOther() {
        let sleep = HKCategoryType(.sleepAnalysis)
        #expect(!HealthKitStore.consentReadTypes.contains(sleep))
        #expect(!HealthKitStore.consentShareTypes.contains(sleep))
        let reading = HealthKitStore.sleepTypes(for: .read)
        #expect(reading.share.isEmpty)
        #expect(reading.read == [sleep])
        let writing = HealthKitStore.sleepTypes(for: .write)
        #expect(writing.read.isEmpty)
        #expect(writing.share == [sleep])
    }

    @Test func watchStagesAndAwakeStayDistinctAndOwnDataIsExcluded() {
        let start = Date(timeIntervalSinceReferenceDate: 100)
        func mapped(_ category: HKCategoryValueSleepAnalysis, source: String = "watch",
                    metadata: [String: Any]? = nil) -> HealthSleepInterval? {
            HealthMapping.foreignSleep(value: category.rawValue, start: start, end: start.addingTimeInterval(60),
                                       metadata: metadata, sourceBundleID: source, ownBundleID: "local")
        }
        for state in [HKCategoryValueSleepAnalysis.asleepUnspecified, .asleepREM, .asleepCore, .asleepDeep] {
            #expect(mapped(state)?.state == .asleep)
        }
        #expect(mapped(.inBed)?.state == .inBed)
        #expect(mapped(.awake)?.state == .awake)
        #expect(mapped(.awake, metadata: [HKMetadataKeyTimeZone: "Europe/Berlin"])?.timeZoneID == "Europe/Berlin")
        #expect(mapped(.inBed, source: "local") == nil)
        let id = UUID()
        let first = HealthMapping.sleepMetadata(id: id, version: 1, timeZoneID: "Europe/Berlin")
        let edit = HealthMapping.sleepMetadata(id: id, version: 2, timeZoneID: nil)
        #expect(mapped(.inBed, metadata: first) == nil)
        #expect(first[HKMetadataKeySyncIdentifier] as? String == HealthMapping.sleepIdentifier(id))
        #expect(edit[HKMetadataKeySyncIdentifier] as? String == HealthMapping.sleepIdentifier(id))
        #expect(edit[HKMetadataKeySyncVersion] as? Int == 2)
        #expect(first[HKMetadataKeyTimeZone] as? String == "Europe/Berlin")
    }
}
