import Foundation

/// Missing metadata denotes an original classic card, including unseen cards.
public struct RecallLearning: Codable, Equatable, Sendable {
    public enum Scheduler: String, Codable, Sendable { case classic, fsrs6 }

    public var scheduler: Scheduler
    public var retentionPercent: Int
    public var suspended: Bool
    public var prompt: LearningPrompt?
    public var occlusion: RecallOcclusion?
    public var siblingGroupID: UUID? { prompt?.blockID ?? occlusion?.attachmentID }
    public var importBatchID: UUID?
    public var externalID: String?

    public init(scheduler: Scheduler = .fsrs6, retentionPercent: Int = 90, suspended: Bool = false,
                prompt: LearningPrompt? = nil, occlusion: RecallOcclusion? = nil,
                importBatchID: UUID? = nil, externalID: String? = nil) {
        self.scheduler = scheduler
        self.retentionPercent = retentionPercent
        self.suspended = suspended
        self.prompt = prompt
        self.occlusion = occlusion
        self.importBatchID = importBatchID
        self.externalID = externalID
    }

    func validate(front: String, back: String, source: RecallSource?) throws {
        guard (1...99).contains(retentionPercent), externalID?.isEmpty != true else {
            throw RecallLibraryError.invalidLearningData
        }
        if let occlusion {
            guard prompt == nil, source?.kind == .note, source?.page == nil, occlusion.valid else {
                throw RecallLibraryError.invalidLearningData
            }
        }
        if let prompt {
            guard source?.kind == .note, source?.page == nil,
                  prompt.front == front, prompt.back == back,
                  (prompt.kind == .cloze) == (prompt.direction == .cloze),
                  (prompt.kind == .cloze) == (prompt.gapUTF16Offset != nil),
                  prompt.kind == .cloze || prompt.gapID == nil else {
                throw RecallLibraryError.invalidLearningData
            }
        }
    }
}

extension RecallRating {
    var grade: FSRS6.Grade {
        switch self {
        case .again: .again
        case .hard: .hard
        case .good: .good
        case .easy: .easy
        }
    }
}
