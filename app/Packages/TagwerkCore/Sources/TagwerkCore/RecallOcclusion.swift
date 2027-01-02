import Foundation

/// Coordinates are ten-thousandths of the oriented image, independent of screen size.
public struct RecallOcclusion: Codable, Equatable, Sendable {
    public struct Mask: Identifiable, Codable, Equatable, Sendable {
        public static let scale = 10_000
        public let id: UUID
        public var left: Int
        public var top: Int
        public var right: Int
        public var bottom: Int

        public init(id: UUID = UUID(), left: Int, top: Int, right: Int, bottom: Int) {
            self.id = id
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }

        public var valid: Bool {
            0 <= left && left < right && right <= Self.scale &&
            0 <= top && top < bottom && bottom <= Self.scale
        }

        public func isCovered(target: UUID?, hideAll: Bool, revealed: Bool) -> Bool {
            id == target ? !revealed : hideAll
        }

        public func overlaps(_ other: Mask) -> Bool {
            left < other.right && other.left < right && top < other.bottom && other.top < bottom
        }
    }

    public let attachmentID: UUID
    public let digest: Data
    public let masks: [Mask]
    public let targetID: UUID
    public let hideAll: Bool

    public init(attachmentID: UUID, digest: Data, masks: [Mask], targetID: UUID, hideAll: Bool) {
        self.attachmentID = attachmentID
        self.digest = digest
        self.masks = masks
        self.targetID = targetID
        self.hideAll = hideAll
    }

    public func covered(revealed: Bool) -> [Mask] {
        masks.filter { $0.isCovered(target: targetID, hideAll: hideAll, revealed: revealed) }
    }

    public static func accepts(_ masks: [Mask]) -> Bool {
        guard !masks.isEmpty, Set(masks.map(\.id)).count == masks.count else { return false }
        // A sibling covering part of the target would leave an incomplete answer.
        for (index, mask) in masks.enumerated() {
            if !mask.valid || masks[..<index].contains(where: mask.overlaps) { return false }
        }
        return true
    }

    var valid: Bool {
        digest.count == 32 && masks.contains { $0.id == targetID } && Self.accepts(masks)
    }
}
