import Foundation

/// Limits for the photos of one recipe import (issue 231): a recipe can be spread over several screenshots or book pages, and
/// all of them go to ChatGPT in one request. Pure rules, so they are tested in the package.
public enum RecipePhotos {
    /// At most this many photos make one recipe.
    public static let maximumCount = 10
    /// The size of all photos together after scaling (JPEG bytes); a single photo is about 100 to 300 KB at 1,024 px.
    public static let maximumTotalBytes = 6 * 1024 * 1024

    /// How many more photos fit next to `current` ones.
    public static func remainingSlots(current: Int) -> Int {
        max(0, maximumCount - max(0, current))
    }

    /// How many of `incoming` new photos are taken when `current` are there already; the first ones, in order.
    public static func accepted(current: Int, incoming: Int) -> Int {
        min(max(0, incoming), remainingSlots(current: current))
    }

    public enum Validation: Equatable, Sendable {
        case valid, empty, tooMany, tooLarge
    }

    /// Check the entire selection before building a request. Count and size require different remedies.
    public static func validate(byteCounts: [Int]) -> Validation {
        guard byteCounts.count <= maximumCount else { return .tooMany }
        guard !byteCounts.isEmpty, byteCounts.allSatisfy({ $0 > 0 }) else { return .empty }
        var remaining = maximumTotalBytes
        for count in byteCounts {
            guard count <= remaining else { return .tooLarge }
            remaining -= count
        }
        return .valid
    }

    public static func isSendable(byteCounts: [Int]) -> Bool {
        validate(byteCounts: byteCounts) == .valid
    }
}
