import Foundation
import SwiftData
import TagwerkCore

struct MealBackup: BackupEntity {
    static let modelName = "MealRecord"
    var id: UUID
    var date: Date
    var kindRaw: String
    var title: String
    var itemsData: Data
    var originRaw: String
    var estimatedAt: Date?
    var healthVersion: Int
    var healthSynced: Bool

    init(_ record: MealRecord) {
        id = record.id
        date = record.date
        kindRaw = record.kindRaw
        title = record.title
        itemsData = record.itemsData
        originRaw = record.originRaw
        estimatedAt = record.estimatedAt
        healthVersion = record.healthVersion
        healthSynced = record.healthSynced
    }

    func makeRecord() -> MealRecord {
        let record = MealRecord(MealValue(id: id, date: date, kind: .snack, title: title, items: [], origin: .manual), estimatedAt: estimatedAt)
        record.id = id
        record.date = date
        record.kindRaw = kindRaw
        record.title = title
        record.itemsData = itemsData
        record.originRaw = originRaw
        record.estimatedAt = estimatedAt
        record.healthVersion = healthVersion
        record.healthSynced = healthSynced
        return record
    }
}

struct DrinkBackup: BackupEntity {
    static let modelName = "DrinkRecord"
    var id: UUID
    var date: Date
    var milliliters: Int
    var healthVersion: Int
    var healthSynced: Bool

    init(_ record: DrinkRecord) {
        id = record.id
        date = record.date
        milliliters = record.milliliters
        healthVersion = record.healthVersion
        healthSynced = record.healthSynced
    }

    func makeRecord() -> DrinkRecord {
        let record = DrinkRecord(DrinkValue(id: id, date: date, milliliters: milliliters))
        record.id = id
        record.date = date
        record.milliliters = milliliters
        record.healthVersion = healthVersion
        record.healthSynced = healthSynced
        return record
    }
}

struct WeightBackup: BackupEntity {
    static let modelName = "WeightRecord"
    var id: UUID
    var date: Date
    var kilograms: Double
    var bodyFatPercent: Double?
    var healthVersion: Int
    var healthSynced: Bool

    init(_ record: WeightRecord) {
        id = record.id
        date = record.date
        kilograms = record.kilograms
        bodyFatPercent = record.bodyFatPercent
        healthVersion = record.healthVersion
        healthSynced = record.healthSynced
    }

    func makeRecord() -> WeightRecord {
        let record = WeightRecord(WeightValue(id: id, date: date, kilograms: kilograms, bodyFatPercent: bodyFatPercent))
        record.healthVersion = healthVersion
        record.healthSynced = healthSynced
        return record
    }
}

struct WorkoutBackup: BackupEntity {
    static let modelName = "WorkoutRecord"
    var id: UUID
    var activityRaw: String
    var start: Date
    var minutes: Int
    var kilocalories: Double?
    var healthVersion: Int
    var healthSynced: Bool
    /// Optional, so a backup written before it still decodes; `nil` lets the current permission decide.
    var energyInHealth: Bool?

    init(_ record: WorkoutRecord) {
        id = record.id
        activityRaw = record.activityRaw
        start = record.start
        minutes = record.minutes
        kilocalories = record.kilocalories
        healthVersion = record.healthVersion
        healthSynced = record.healthSynced
        energyInHealth = record.energyInHealth
    }

    func makeRecord() -> WorkoutRecord {
        let record = WorkoutRecord(id: id, activity: .other, start: start, minutes: minutes, kilocalories: kilocalories)
        record.id = id
        record.activityRaw = activityRaw
        record.start = start
        record.minutes = minutes
        record.kilocalories = kilocalories
        record.healthVersion = healthVersion
        record.healthSynced = healthSynced
        record.energyInHealth = energyInHealth
        return record
    }
}

struct ShoppingCategoryBackup: BackupEntity {
    static let modelName = "ShoppingCategory"
    var id: UUID
    var name: String
    var sortIndex: Int
    var builtinKey: String?
    var createdAt: Date

    init(_ record: ShoppingCategory) {
        id = record.id
        name = record.name
        sortIndex = record.sortIndex
        builtinKey = record.builtinKey
        createdAt = record.createdAt
    }

    func makeRecord() -> ShoppingCategory {
        let record = ShoppingCategory(name: name, sortIndex: sortIndex, builtinKey: builtinKey, createdAt: createdAt)
        record.id = id
        record.name = name
        record.sortIndex = sortIndex
        record.builtinKey = builtinKey
        record.createdAt = createdAt
        return record
    }
}

struct ShoppingAssignmentBackup: BackupEntity {
    static let modelName = "ShoppingAssignment"
    var nameKey: String
    var categoryID: UUID?
    var sourceRaw: String
    var updatedAt: Date

    init(_ record: ShoppingAssignment) {
        nameKey = record.nameKey
        categoryID = record.categoryID
        sourceRaw = record.sourceRaw
        updatedAt = record.updatedAt
    }

    func makeRecord() -> ShoppingAssignment {
        let record = ShoppingAssignment(nameKey: nameKey, categoryID: categoryID, sourceRaw: sourceRaw, updatedAt: updatedAt)
        record.nameKey = nameKey
        record.categoryID = categoryID
        record.sourceRaw = sourceRaw
        record.updatedAt = updatedAt
        return record
    }
}

struct NoteBackup: BackupEntity {
    static let modelName = "NoteRecord"
    var id: UUID
    var learningData: Data?
    var text: String
    var createdAt: Date
    var updatedAt: Date
    var kindRaw: String
    var dayKey: String?
    var isPinned: Bool
    var wasDictated: Bool
    var processedAt: Date?
    var derivedActionCount: Int
    var folderID: UUID?
    var deletedAt: Date?
    var importSourceID: String?
    var bookKey: String?
    /// Optional, so files from before the lock stay readable; `nil` reads as not locked.
    var isLocked: Bool?

    init(_ record: NoteRecord) {
        id = record.id
        learningData = record.learningData
        text = record.text
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        kindRaw = record.kindRaw
        dayKey = record.dayKey
        isPinned = record.isPinned
        wasDictated = record.wasDictated
        processedAt = record.processedAt
        derivedActionCount = record.derivedActionCount
        folderID = record.folderID
        deletedAt = record.deletedAt
        importSourceID = record.importSourceID
        bookKey = record.bookKey
        isLocked = record.isLocked
    }

    func makeRecord() -> NoteRecord {
        let record = NoteRecord(text: text, now: createdAt)
        record.id = id
        record.learningData = learningData
        record.text = text
        record.createdAt = createdAt
        record.updatedAt = updatedAt
        record.kindRaw = kindRaw
        record.dayKey = dayKey
        record.isPinned = isPinned
        record.wasDictated = wasDictated
        record.processedAt = processedAt
        record.derivedActionCount = derivedActionCount
        record.folderID = folderID
        record.deletedAt = deletedAt
        record.importSourceID = importSourceID
        record.bookKey = bookKey
        record.isLocked = isLocked ?? false
        return record
    }
}

struct NoteFolderBackup: BackupEntity {
    static let modelName = "NoteFolderRecord"
    var id: UUID
    var learningData: Data?
    var name: String
    var parentID: UUID?
    var order: Int
    var createdAt: Date
    var roleRaw: String?

    var info: NoteFolderInfo {
        NoteFolderInfo(id: id, name: name, parentID: parentID, order: order,
                       role: roleRaw.flatMap(NoteFolderRole.init(rawValue:)))
    }

    init(_ record: NoteFolderRecord) {
        id = record.id
        learningData = record.learningData
        name = record.name
        parentID = record.parentID
        order = record.order
        createdAt = record.createdAt
        roleRaw = record.roleRaw
    }

    func makeRecord() -> NoteFolderRecord {
        let record = NoteFolderRecord(name: name, now: createdAt)
        record.id = id
        record.learningData = learningData
        record.name = name
        record.parentID = parentID
        record.order = order
        record.createdAt = createdAt
        record.roleRaw = roleRaw
        return record
    }
}

/// A file attached to a note, with its bytes (base64 in the JSON). `init(_:)` carries the metadata only: the bytes lie
/// in `NoteAttachmentStore`, so the collector uses `init(_:data:)`.
struct NoteAttachmentBackup: BackupEntity {
    static let modelName = "NoteAttachmentRecord"
    var id: UUID
    var noteID: UUID?
    var fileName: String
    var typeIdentifier: String
    var createdAt: Date
    var data: Data
    /// Scans, drawings and their stroke data (NX); files written by an older version do not carry them and restore as plain.
    var roleRaw: String?
    var companionOfID: UUID?
    var recognizedText: String?
    var pageCount: Int?

    init(_ record: NoteAttachmentRecord) {
        self.init(record, data: Data())
    }

    init(_ record: NoteAttachmentRecord, data: Data) {
        id = record.id
        noteID = record.noteID
        fileName = record.fileName
        typeIdentifier = record.typeIdentifier
        createdAt = record.createdAt
        self.data = data
        roleRaw = record.roleRaw.isEmpty ? nil : record.roleRaw
        companionOfID = record.companionOfID
        recognizedText = record.recognizedText
        pageCount = record.pageCount == 0 ? nil : record.pageCount
    }

    /// The record without its file; `BackupEntities.restore` writes the bytes through `NoteAttachmentStore`.
    func makeRecord() -> NoteAttachmentRecord {
        NoteAttachmentRecord(id: id, noteID: noteID, fileName: fileName, typeIdentifier: typeIdentifier, byteCount: data.count, createdAt: createdAt,
                             roleRaw: roleRaw ?? "", companionOfID: companionOfID, recognizedText: recognizedText, pageCount: pageCount ?? 0)
    }
}

struct BibleStudySessionBackup: BackupEntity {
    static let modelName = "BibleStudySessionRecord"
    var id: UUID
    var dayKey: String
    var book: String
    var passage: String
    var noteID: UUID
    var startedAt: Date
    var completedAt: Date?
    /// The passage as numbers (BS2). Optional so backups written before still read; missing means unknown (0).
    var startChapter: Int?
    var startVerse: Int?
    var endChapter: Int?
    var endVerse: Int?

    init(_ record: BibleStudySessionRecord) {
        id = record.id
        dayKey = record.dayKey
        book = record.book
        passage = record.passage
        noteID = record.noteID
        startedAt = record.startedAt
        completedAt = record.completedAt
        startChapter = record.startChapter
        startVerse = record.startVerse
        endChapter = record.endChapter
        endVerse = record.endVerse
    }

    func makeRecord() -> BibleStudySessionRecord {
        let record = BibleStudySessionRecord(dayKey: dayKey, book: book, passage: passage, noteID: noteID, startedAt: startedAt)
        record.id = id
        record.dayKey = dayKey
        record.book = book
        record.passage = passage
        record.noteID = noteID
        record.startedAt = startedAt
        record.completedAt = completedAt
        record.startChapter = startChapter ?? 0
        record.startVerse = startVerse ?? 0
        record.endChapter = endChapter ?? 0
        record.endVerse = endVerse ?? 0
        return record
    }
}

struct BibleReadingPlanBackup: BackupEntity {
    static let modelName = "BibleReadingPlanRecord"
    var id: UUID
    var book: String
    var unitRaw: String
    var amount: Int
    var weekdayMask: Int
    /// The sections as JSON, kept as the bytes the app stored (JSON writes them as Base64).
    var sectionsData: Data?
    var startDayKey: String
    var anchorDayKey: String
    var anchorSection: Int
    var readChapter: Int
    var readVerse: Int
    var createdAt: Date
    var closedAt: Date?

    init(_ record: BibleReadingPlanRecord) {
        id = record.id
        book = record.book
        unitRaw = record.unitRaw
        amount = record.amount
        weekdayMask = record.weekdayMask
        sectionsData = record.sectionsData
        startDayKey = record.startDayKey
        anchorDayKey = record.anchorDayKey
        anchorSection = record.anchorSection
        readChapter = record.readChapter
        readVerse = record.readVerse
        createdAt = record.createdAt
        closedAt = record.closedAt
    }

    func makeRecord() -> BibleReadingPlanRecord {
        let record = BibleReadingPlanRecord(book: book, unit: BibleReadingUnit(rawValue: unitRaw) ?? .chapters, amount: amount,
                                            startDayKey: startDayKey, createdAt: createdAt)
        record.id = id
        record.unitRaw = unitRaw
        record.weekdayMask = weekdayMask
        record.sectionsData = sectionsData
        record.anchorDayKey = anchorDayKey
        record.anchorSection = anchorSection
        record.readChapter = readChapter
        record.readVerse = readVerse
        record.closedAt = closedAt
        return record
    }
}

struct FriendBackup: BackupEntity {
    static let modelName = "FriendRecord"
    var id: UUID
    var givenName: String
    var familyName: String
    var contactIdentifier: String?
    /// The scaled picture as the bytes the app stored (JSON writes them as Base64).
    var thumbnail: Data?
    var birthdayMonth: Int?
    var birthdayDay: Int?
    var circleRaw: String
    var customIntervalDays: Int?
    var snoozedUntilKey: String?
    var isPaused: Bool
    var note: String
    var taskKey: String?
    var createdAt: Date

    init(_ record: FriendRecord) {
        id = record.id
        givenName = record.givenName
        familyName = record.familyName
        contactIdentifier = record.contactIdentifier
        thumbnail = record.thumbnail
        birthdayMonth = record.birthdayMonth
        birthdayDay = record.birthdayDay
        circleRaw = record.circleRaw
        customIntervalDays = record.customIntervalDays
        snoozedUntilKey = record.snoozedUntilKey
        isPaused = record.isPaused
        note = record.note
        taskKey = record.taskKey
        createdAt = record.createdAt
    }

    func makeRecord() -> FriendRecord {
        let record = FriendRecord(givenName: givenName, familyName: familyName, circle: FriendCircle(rawValue: circleRaw) ?? .friends,
                                  createdAt: createdAt)
        record.id = id
        record.circleRaw = circleRaw
        record.contactIdentifier = contactIdentifier
        record.thumbnail = thumbnail
        record.birthdayMonth = birthdayMonth
        record.birthdayDay = birthdayDay
        record.customIntervalDays = customIntervalDays
        record.snoozedUntilKey = snoozedUntilKey
        record.isPaused = isPaused
        record.note = note
        record.taskKey = taskKey
        return record
    }
}

struct FriendContactBackup: BackupEntity {
    static let modelName = "FriendContactRecord"
    var id: UUID
    var friendID: UUID
    var dayKey: String
    var kindRaw: String
    var note: String
    var sourceRaw: String
    var eventKey: String?
    var createdAt: Date

    init(_ record: FriendContactRecord) {
        id = record.id
        friendID = record.friendID
        dayKey = record.dayKey
        kindRaw = record.kindRaw
        note = record.note
        sourceRaw = record.sourceRaw
        eventKey = record.eventKey
        createdAt = record.createdAt
    }

    func makeRecord() -> FriendContactRecord {
        let record = FriendContactRecord(friendID: friendID, dayKey: dayKey, kind: FriendContactKind(rawValue: kindRaw) ?? .met, note: note,
                                         source: FriendContactSource(rawValue: sourceRaw) ?? .manual, eventKey: eventKey,
                                         createdAt: createdAt)
        record.id = id
        record.kindRaw = kindRaw
        record.sourceRaw = sourceRaw
        return record
    }
}

/// A waiting mark of a task ("Warte auf"): person, note, follow-up day and the snapshot of the task. Keyed by the task key, so marks
/// of local tasks and GitHub issues fit on another device; marks of reminders show as detached there (the identifier is device-bound).
struct WaitingMarkBackup: BackupEntity {
    static let modelName = "WaitingMark"
    var taskKey: String
    var personName: String
    var friendID: UUID?
    var note: String
    var followUpYear: Int?
    var followUpMonth: Int?
    var followUpDay: Int?
    var createdAt: Date
    var updatedAt: Date
    var title: String
    var containerName: String
    var urlString: String?
    var detachedSince: Date?
    var detachedReasonRaw: String?
    var detachedDetail: String

    var isGitHubFollowUp: Bool?
    var leadDays: Int?

    init(_ record: WaitingMark) {
        leadDays = record.leadDays
        isGitHubFollowUp = record.isGitHubFollowUp
        taskKey = record.taskKey
        personName = record.personName
        friendID = record.friendID
        note = record.note
        followUpYear = record.followUpYear
        followUpMonth = record.followUpMonth
        followUpDay = record.followUpDay
        createdAt = record.createdAt
        updatedAt = record.updatedAt
        title = record.title
        containerName = record.containerName
        urlString = record.urlString
        detachedSince = record.detachedSince
        detachedReasonRaw = record.detachedReasonRaw
        detachedDetail = record.detachedDetail
    }

    func makeRecord() -> WaitingMark {
        let record = WaitingMark(taskKey: taskKey, createdAt: createdAt)
        record.leadDays = leadDays
        record.isGitHubFollowUp = isGitHubFollowUp ?? false
        record.personName = personName
        record.friendID = friendID
        record.note = note
        record.followUpYear = followUpYear
        record.followUpMonth = followUpMonth
        record.followUpDay = followUpDay
        record.updatedAt = updatedAt
        record.title = title
        record.containerName = containerName
        record.urlString = urlString
        record.detachedSince = detachedSince
        record.detachedReasonRaw = detachedReasonRaw
        record.detachedDetail = detachedDetail
        return record
    }
}

// MARK: Finance

struct FinanceAccountBackup: BackupEntity {
    static let modelName = "FinanceAccountRecord"
    var id: UUID
    var name: String
    var kindRaw: String
    var countsAsLiquid: Bool
    var sortIndex: Int
    var isArchived: Bool
    var note: String
    var createdAt: Date

    init(_ record: FinanceAccountRecord) {
        id = record.id
        name = record.name
        kindRaw = record.kindRaw
        countsAsLiquid = record.countsAsLiquid
        sortIndex = record.sortIndex
        isArchived = record.isArchived
        note = record.note
        createdAt = record.createdAt
    }

    func makeRecord() -> FinanceAccountRecord {
        let record = FinanceAccountRecord(name: name, kind: FinanceAccountKind(rawValue: kindRaw) ?? .other, createdAt: createdAt)
        record.id = id
        record.kindRaw = kindRaw
        record.countsAsLiquid = countsAsLiquid
        record.sortIndex = sortIndex
        record.isArchived = isArchived
        record.note = note
        return record
    }
}

struct FinanceBalanceBackup: BackupEntity {
    static let modelName = "FinanceBalanceRecord"
    var id: UUID
    var accountID: UUID
    var dayKey: String
    var amountCents: Int
    var createdAt: Date

    init(_ record: FinanceBalanceRecord) {
        id = record.id
        accountID = record.accountID
        dayKey = record.dayKey
        amountCents = record.amountCents
        createdAt = record.createdAt
    }

    func makeRecord() -> FinanceBalanceRecord {
        let record = FinanceBalanceRecord(accountID: accountID, dayKey: dayKey, amountCents: amountCents, createdAt: createdAt)
        record.id = id
        return record
    }
}

struct FinanceRecurringBackup: BackupEntity {
    static let modelName = "FinanceRecurringRecord"
    var id: UUID
    var title: String
    var directionRaw: String
    var amountCents: Int
    var intervalMonths: Int
    var anchorDayKey: String
    var endDayKey: String?
    var adjustBasisPointsPerYear: Int?
    var categoryRaw: String
    var cancelByDayKey: String?
    var cancelTaskKey: String?
    var goalID: UUID?
    var isPaused: Bool
    var note: String
    var createdAt: Date

    init(_ record: FinanceRecurringRecord) {
        id = record.id
        title = record.title
        directionRaw = record.directionRaw
        amountCents = record.amountCents
        intervalMonths = record.intervalMonths
        anchorDayKey = record.anchorDayKey
        endDayKey = record.endDayKey
        adjustBasisPointsPerYear = record.adjustBasisPointsPerYear
        categoryRaw = record.categoryRaw
        cancelByDayKey = record.cancelByDayKey
        cancelTaskKey = record.cancelTaskKey
        goalID = record.goalID
        isPaused = record.isPaused
        note = record.note
        createdAt = record.createdAt
    }

    func makeRecord() -> FinanceRecurringRecord {
        let record = FinanceRecurringRecord(title: title, direction: FinanceItemDirection(rawValue: directionRaw) ?? .expense,
                                            amountCents: amountCents, createdAt: createdAt)
        record.id = id
        record.directionRaw = directionRaw
        record.intervalMonths = intervalMonths
        record.anchorDayKey = anchorDayKey
        record.endDayKey = endDayKey
        record.adjustBasisPointsPerYear = adjustBasisPointsPerYear
        record.categoryRaw = categoryRaw
        record.cancelByDayKey = cancelByDayKey
        record.cancelTaskKey = cancelTaskKey
        record.goalID = goalID
        record.isPaused = isPaused
        record.note = note
        return record
    }
}

struct FinancePlannedItemBackup: BackupEntity {
    static let modelName = "FinancePlannedItemRecord"
    var id: UUID
    var title: String
    var directionRaw: String
    var amountCents: Int
    var dayKey: String
    var isIncluded: Bool
    var note: String
    var createdAt: Date

    init(_ record: FinancePlannedItemRecord) {
        id = record.id
        title = record.title
        directionRaw = record.directionRaw
        amountCents = record.amountCents
        dayKey = record.dayKey
        isIncluded = record.isIncluded
        note = record.note
        createdAt = record.createdAt
    }

    func makeRecord() -> FinancePlannedItemRecord {
        let record = FinancePlannedItemRecord(title: title, direction: FinanceItemDirection(rawValue: directionRaw) ?? .expense,
                                              amountCents: amountCents, dayKey: dayKey, createdAt: createdAt)
        record.id = id
        record.directionRaw = directionRaw
        record.isIncluded = isIncluded
        record.note = note
        return record
    }
}

struct FinanceGoalBackup: BackupEntity {
    static let modelName = "FinanceGoalRecord"
    var id: UUID
    var title: String
    var targetCents: Int
    var targetDayKey: String
    var savedCents: Int
    var accountID: UUID?
    var createdAt: Date

    init(_ record: FinanceGoalRecord) {
        id = record.id
        title = record.title
        targetCents = record.targetCents
        targetDayKey = record.targetDayKey
        savedCents = record.savedCents
        accountID = record.accountID
        createdAt = record.createdAt
    }

    func makeRecord() -> FinanceGoalRecord {
        let record = FinanceGoalRecord(title: title, targetCents: targetCents, targetDayKey: targetDayKey, createdAt: createdAt)
        record.id = id
        record.savedCents = savedCents
        record.accountID = accountID
        return record
    }
}

struct FinanceCalculationBackup: BackupEntity {
    static let modelName = "FinanceCalculationRecord"
    var id: UUID
    var kindRaw: String
    var title: String
    var parametersVersion: Int
    var parameters: Data
    var createdAt: Date

    init(_ record: FinanceCalculationRecord) {
        id = record.id
        kindRaw = record.kindRaw
        title = record.title
        parametersVersion = record.parametersVersion
        parameters = record.parameters
        createdAt = record.createdAt
    }

    func makeRecord() -> FinanceCalculationRecord {
        let record = FinanceCalculationRecord(kind: FinanceCalculationKind(rawValue: kindRaw) ?? .savingsPlan, title: title,
                                              parameters: parameters, createdAt: createdAt)
        record.id = id
        record.kindRaw = kindRaw
        record.parametersVersion = parametersVersion
        return record
    }
}

/// The `finance…` settings of `AppSettings` (the table of the design lists fifteen fields). They belong to the finance data, so they
/// travel only in the finance part of an encrypted file and never in `AppSettingsBackup`. Every field is optional so a later
/// version can add fields and still read this one; a missing field leaves the value on the device alone.
struct FinanceSettingsBackup: Codable, Equatable {
    var enabled: Bool?
    var introShown: Bool?
    var encryptionPromptShown: Bool?
    var lockEnabled: Bool?
    var inBackup: Bool?
    var variableSpendingCents: Int?
    var variableMarginPercent: Int?
    var bufferCents: Int?
    var cancelTaskOffered: Bool?
    var balanceTaskOffered: Bool?
    var balanceTaskKey: String?
    var taxRateMilliPercent: Int?
    var taxAllowanceCents: Int?
    var taxPartialExemptionPercent: Int?
    var taxValuesDayKey: String?

    init(_ settings: AppSettings) {
        enabled = settings.financeEnabled
        introShown = settings.financeIntroShown
        encryptionPromptShown = settings.financeEncryptionPromptShown
        lockEnabled = settings.financeLockEnabled
        inBackup = settings.financeInBackup
        variableSpendingCents = settings.financeVariableSpendingCents
        variableMarginPercent = settings.financeVariableMarginPercent
        bufferCents = settings.financeBufferCents
        cancelTaskOffered = settings.financeCancelTaskOffered
        balanceTaskOffered = settings.financeBalanceTaskOffered
        balanceTaskKey = settings.financeBalanceTaskKey
        taxRateMilliPercent = settings.financeTaxRateMilliPercent
        taxAllowanceCents = settings.financeTaxAllowanceCents
        taxPartialExemptionPercent = settings.financeTaxPartialExemptionPercent
        taxValuesDayKey = settings.financeTaxValuesDayKey
    }

    func apply(to settings: AppSettings) {
        if let enabled { settings.financeEnabled = enabled }
        if let introShown { settings.financeIntroShown = introShown }
        if let encryptionPromptShown { settings.financeEncryptionPromptShown = encryptionPromptShown }
        if let lockEnabled { settings.financeLockEnabled = lockEnabled }
        if let inBackup { settings.financeInBackup = inBackup }
        if let variableSpendingCents { settings.financeVariableSpendingCents = variableSpendingCents }
        if let variableMarginPercent { settings.financeVariableMarginPercent = variableMarginPercent }
        if let bufferCents { settings.financeBufferCents = bufferCents }
        if let cancelTaskOffered { settings.financeCancelTaskOffered = cancelTaskOffered }
        if let balanceTaskOffered { settings.financeBalanceTaskOffered = balanceTaskOffered }
        if let balanceTaskKey { settings.financeBalanceTaskKey = balanceTaskKey }
        if let taxRateMilliPercent { settings.financeTaxRateMilliPercent = taxRateMilliPercent }
        if let taxAllowanceCents { settings.financeTaxAllowanceCents = taxAllowanceCents }
        if let taxPartialExemptionPercent { settings.financeTaxPartialExemptionPercent = taxPartialExemptionPercent }
        if let taxValuesDayKey { settings.financeTaxValuesDayKey = taxValuesDayKey }
    }
}

struct HabitBackup: BackupEntity {
    static let modelName = "HabitRecord"
    var id: UUID
    var name: String
    var symbol: String
    var order: Int
    var source: String
    var daysPerWeek: Int
    var daylightMinutes: Int
    var startYear: Int
    var startMonth: Int
    var startDay: Int
    var pausedSinceKey: String?
    var pausesData: Data?
    var createdAt: Date

    init(_ record: HabitRecord) {
        id = record.id
        name = record.name
        symbol = record.symbol
        order = record.order
        source = record.source
        daysPerWeek = record.daysPerWeek
        daylightMinutes = record.daylightMinutes
        startYear = record.startYear
        startMonth = record.startMonth
        startDay = record.startDay
        pausedSinceKey = record.pausedSinceKey
        pausesData = record.pausesData
        createdAt = record.createdAt
    }

    func makeRecord() -> HabitRecord {
        let record = HabitRecord(Habit(id: id, name: name, symbol: symbol, order: order, start: PlanDay(year: startYear, month: startMonth, day: startDay)), createdAt: createdAt)
        record.id = id
        record.name = name
        record.symbol = symbol
        record.order = order
        record.source = source
        record.daysPerWeek = daysPerWeek
        record.daylightMinutes = daylightMinutes
        record.startYear = startYear
        record.startMonth = startMonth
        record.startDay = startDay
        record.pausedSinceKey = pausedSinceKey
        record.pausesData = pausesData
        record.createdAt = createdAt
        return record
    }
}

struct HabitCheckBackup: BackupEntity {
    static let modelName = "HabitCheckRecord"
    var habitID: UUID
    var year: Int
    var month: Int
    var day: Int
    var checkedAt: Date

    init(_ record: HabitCheckRecord) {
        habitID = record.habitID
        year = record.year
        month = record.month
        day = record.day
        checkedAt = record.checkedAt
    }

    func makeRecord() -> HabitCheckRecord {
        let record = HabitCheckRecord(habitID: habitID, day: PlanDay(year: year, month: month, day: day), checkedAt: checkedAt)
        record.habitID = habitID
        record.year = year
        record.month = month
        record.day = day
        record.checkedAt = checkedAt
        return record
    }
}

struct RoutineDayBackup: BackupEntity {
    static let modelName = "RoutineDayRecord"
    var dayKey: String
    var year: Int
    var month: Int
    var day: Int
    var gratitudeData: Data?
    var startCompletedAt: Date?
    var startDismissed: Bool
    var closeCompletedAt: Date?
    var checkedItemIDsData: Data?

    init(_ record: RoutineDayRecord) {
        dayKey = record.dayKey
        year = record.year
        month = record.month
        day = record.day
        gratitudeData = record.gratitudeData
        startCompletedAt = record.startCompletedAt
        startDismissed = record.startDismissed
        closeCompletedAt = record.closeCompletedAt
        checkedItemIDsData = record.checkedItemIDsData
    }

    func makeRecord() -> RoutineDayRecord {
        let record = RoutineDayRecord(day: PlanDay(year: year, month: month, day: day))
        record.dayKey = dayKey
        record.year = year
        record.month = month
        record.day = day
        record.gratitudeData = gratitudeData
        record.startCompletedAt = startCompletedAt
        record.startDismissed = startDismissed
        record.closeCompletedAt = closeCompletedAt
        record.checkedItemIDsData = checkedItemIDsData
        return record
    }
}

struct EveningChecklistItemBackup: BackupEntity {
    static let modelName = "EveningChecklistItemRecord"
    var id: UUID
    var title: String
    var order: Int
    var offsetMinutes: Int?
    var createdAt: Date

    init(_ record: EveningChecklistItemRecord) {
        id = record.id
        title = record.title
        order = record.order
        offsetMinutes = record.offsetMinutes
        createdAt = record.createdAt
    }

    func makeRecord() -> EveningChecklistItemRecord {
        let record = EveningChecklistItemRecord(ChecklistItem(id: id, title: title, order: order, offsetMinutes: offsetMinutes), createdAt: createdAt)
        record.id = id
        record.title = title
        record.order = order
        record.offsetMinutes = offsetMinutes
        record.createdAt = createdAt
        return record
    }
}

struct FocusMarkBackup: BackupEntity {
    static let modelName = "FocusMarkRecord"
    var taskKey: String
    var year: Int
    var month: Int
    var day: Int
    var order: Int
    var doneAt: Date?
    var createdAt: Date
    var title: String

    init(_ record: FocusMarkRecord) {
        taskKey = record.taskKey
        year = record.year
        month = record.month
        day = record.day
        order = record.order
        doneAt = record.doneAt
        createdAt = record.createdAt
        title = record.title
    }

    func makeRecord() -> FocusMarkRecord {
        let record = FocusMarkRecord(taskKey: taskKey, title: title, day: PlanDay(year: year, month: month, day: day), order: order, createdAt: createdAt)
        record.taskKey = taskKey
        record.year = year
        record.month = month
        record.day = day
        record.order = order
        record.doneAt = doneAt
        record.createdAt = createdAt
        record.title = title
        return record
    }
}

/// A finished focus timer session (plan P3). A session that is still running is not part of the backup: its timer state is bound to
/// this device (Live Activity, notification), so only sessions with an outcome are written. `activityID` is device-bound too.
struct FocusSessionBackup: BackupEntity {
    static let modelName = "FocusSessionRecord"
    var id: UUID
    var taskKey: String?
    var blockEventID: String?
    var title: String
    var start: Date
    var pausesJSON: Data?
    var pausedSince: Date?
    var skipsJSON: Data?
    var settingsJSON: Data?
    var endedAt: Date?
    var outcomeRaw: String?
    var focusedSeconds: Int

    init(_ record: FocusSessionRecord) {
        id = record.id
        // Reading context stays on the device. Export only an anonymous focus interval.
        taskKey = record.readingID == nil ? record.taskKey : nil
        blockEventID = record.readingID == nil ? record.blockEventID : nil
        title = record.readingID == nil ? record.title : ""
        start = record.start
        pausesJSON = record.pausesJSON
        pausedSince = record.pausedSince
        skipsJSON = record.skipsJSON
        settingsJSON = record.settingsJSON
        endedAt = record.endedAt
        outcomeRaw = record.outcomeRaw
        focusedSeconds = record.focusedSeconds
    }

    func makeRecord() -> FocusSessionRecord {
        let record = FocusSessionRecord(id: id, taskKey: taskKey, blockEventID: blockEventID, title: title, state: FocusTimerState(start: start, settings: FocusTimerSettings()))
        record.id = id
        record.taskKey = taskKey
        record.blockEventID = blockEventID
        record.title = title
        record.start = start
        record.pausesJSON = pausesJSON
        record.pausedSince = pausedSince
        record.skipsJSON = skipsJSON
        record.settingsJSON = settingsJSON
        record.endedAt = endedAt
        record.outcomeRaw = outcomeRaw
        record.focusedSeconds = focusedSeconds
        record.activityID = nil
        return record
    }
}

struct EffortSampleBackup: BackupEntity {
    static let modelName = "EffortSampleRecord"
    var id: UUID
    var taskKey: String
    var sourceRaw: String
    var labelsJSON: Data?
    var estimateMinutes: Int?
    var actualMinutes: Int
    var methodRaw: String
    var completedAt: Date
    var trimmedEventID: String?
    var trimmedOriginalEnd: Date?
    var trimmedNewEnd: Date?

    init(_ record: EffortSampleRecord) {
        id = record.id
        taskKey = record.taskKey
        sourceRaw = record.sourceRaw
        labelsJSON = record.labelsJSON
        estimateMinutes = record.estimateMinutes
        actualMinutes = record.actualMinutes
        methodRaw = record.methodRaw
        completedAt = record.completedAt
        trimmedEventID = record.trimmedEventID
        trimmedOriginalEnd = record.trimmedOriginalEnd
        trimmedNewEnd = record.trimmedNewEnd
    }

    func makeRecord() -> EffortSampleRecord {
        let record = EffortSampleRecord(taskKey: taskKey, source: .local, labels: [], estimateMinutes: estimateMinutes, actualMinutes: actualMinutes,
                                        method: .focus, completedAt: completedAt)
        record.id = id
        record.taskKey = taskKey
        record.sourceRaw = sourceRaw
        record.labelsJSON = labelsJSON
        record.estimateMinutes = estimateMinutes
        record.actualMinutes = actualMinutes
        record.methodRaw = methodRaw
        record.completedAt = completedAt
        record.trimmedEventID = trimmedEventID
        record.trimmedOriginalEnd = trimmedOriginalEnd
        record.trimmedNewEnd = trimmedNewEnd
        return record
    }
}

struct WeekReflectionBackup: BackupEntity {
    static let modelName = "WeekReflectionRecord"
    var weekKey: String
    var wentWell: String
    var burdens: String
    var plannedAppointments: Bool
    var plannedHabits: Bool
    var plannedTasks: Bool
    var updatedAt: Date
    /// Optional, so a backup written before the original weekly template still decodes.
    var goalsProgress: String?
    var gratitudeTaken: Bool?

    init(_ record: WeekReflectionRecord) {
        weekKey = record.weekKey
        wentWell = record.wentWell
        burdens = record.burdens
        plannedAppointments = record.plannedAppointments
        plannedHabits = record.plannedHabits
        plannedTasks = record.plannedTasks
        updatedAt = record.updatedAt
        goalsProgress = record.goalsProgress
        gratitudeTaken = record.gratitudeTaken
    }

    func makeRecord() -> WeekReflectionRecord {
        let record = WeekReflectionRecord(weekStart: PlanDay(year: 1970, month: 1, day: 1), updatedAt: updatedAt)
        record.weekKey = weekKey
        record.wentWell = wentWell
        record.burdens = burdens
        record.plannedAppointments = plannedAppointments
        record.plannedHabits = plannedHabits
        record.plannedTasks = plannedTasks
        record.updatedAt = updatedAt
        record.goalsProgress = goalsProgress ?? ""
        record.gratitudeTaken = gratitudeTaken ?? false
        return record
    }
}

struct ReminderOverrideBackup: BackupEntity {
    static let modelName = "ReminderOverrideRecord"
    var key: String
    var itemKey: String
    var scopeRaw: String
    var scopeValue: String?
    var storageRaw: String
    var offsetsData: Data
    var updatedAt: Date
    /// Missing in a backup written before the anchor existed.
    var anchorDueData: Data?

    init(_ record: ReminderOverrideRecord) {
        key = record.key
        itemKey = record.itemKey
        scopeRaw = record.scopeRaw
        scopeValue = record.scopeValue
        storageRaw = record.storageRaw
        offsetsData = record.offsetsData
        updatedAt = record.updatedAt
        anchorDueData = record.anchorDueData
    }

    func makeRecord() -> ReminderOverrideRecord {
        // The stored values are kept as they are; the record is built from a placeholder and then overwritten.
        let record = ReminderOverrideRecord(ReminderOverride(itemKey: itemKey, scope: .always, offsets: []), updatedAt: updatedAt)
        record.key = key
        record.scopeRaw = scopeRaw
        record.scopeValue = scopeValue
        record.storageRaw = storageRaw
        record.offsetsData = offsetsData
        record.anchorDueData = anchorDueData
        return record
    }
}

/// The settings that travel with a backup. Left out: the model list from ChatGPT (a cache) and everything that names a place on
/// this device (the backup folder and its state). Secrets are not in the database at all; they live in the Keychain.
/// One goal plan ("Zielstand"): the goals that hold from `validFromKey` on.
struct GoalPlanBackup: BackupEntity {
    static let modelName = "GoalPlanRecord"
    var id: UUID
    var validFromKey: String
    var kcal: Int
    var proteinGrams: Int?
    var carbsGrams: Int?
    var fatGrams: Int?
    var fiberGrams: Int?
    var sugarLimitGrams: Int?
    var waterMilliliters: Int
    var stepsPerDay: Int
    var workoutMinutesPerWeek: Int
    var activeKcalPerDay: Int
    var targetWeightKg: Double?
    var paceKgPerWeek: Double?
    var originRaw: String
    var note: String

    init(_ record: GoalPlanRecord) {
        id = record.id
        validFromKey = record.validFromKey
        kcal = record.kcal
        proteinGrams = record.proteinGrams
        carbsGrams = record.carbsGrams
        fatGrams = record.fatGrams
        fiberGrams = record.fiberGrams
        sugarLimitGrams = record.sugarLimitGrams
        waterMilliliters = record.waterMilliliters
        stepsPerDay = record.stepsPerDay
        workoutMinutesPerWeek = record.workoutMinutesPerWeek
        activeKcalPerDay = record.activeKcalPerDay
        targetWeightKg = record.targetWeightKg
        paceKgPerWeek = record.paceKgPerWeek
        originRaw = record.originRaw
        note = record.note
    }

    func makeRecord() -> GoalPlanRecord {
        let record = GoalPlanRecord(GoalPlan(id: id, validFrom: PlanDay(dayKey: validFromKey) ?? PlanDay(year: 1970, month: 1, day: 1),
                                             kcal: kcal, waterMilliliters: waterMilliliters, stepsPerDay: stepsPerDay,
                                             workoutMinutesPerWeek: workoutMinutesPerWeek))
        record.id = id
        record.validFromKey = validFromKey
        record.kcal = kcal
        record.proteinGrams = proteinGrams
        record.carbsGrams = carbsGrams
        record.fatGrams = fatGrams
        record.fiberGrams = fiberGrams
        record.sugarLimitGrams = sugarLimitGrams
        record.waterMilliliters = waterMilliliters
        record.stepsPerDay = stepsPerDay
        record.workoutMinutesPerWeek = workoutMinutesPerWeek
        record.activeKcalPerDay = activeKcalPerDay
        record.targetWeightKg = targetWeightKg
        record.paceKgPerWeek = paceKgPerWeek
        record.originRaw = originRaw
        record.note = note
        return record
    }
}

/// The Health values Tagwerk keeps of one day (active energy, other apps' nutrition), so past days stay stable.
struct DayHealthBackup: BackupEntity {
    static let modelName = "DayHealthRecord"
    var dayKey: String
    var activeKcal: Double?
    var creditPercent: Int
    var foreignKcal: Double?
    var foreignProtein: Double?
    var foreignCarbs: Double?
    var foreignFat: Double?
    var foreignFiber: Double?
    var foreignSugar: Double?
    var foreignSaturatedFat: Double?
    var foreignSalt: Double?
    var foreignWaterMilliliters: Double?
    var foreignSources: [String]
    var updatedAt: Date

    init(_ record: DayHealthRecord) {
        dayKey = record.dayKey
        activeKcal = record.activeKcal
        creditPercent = record.creditPercent
        foreignKcal = record.foreignKcal
        foreignProtein = record.foreignProtein
        foreignCarbs = record.foreignCarbs
        foreignFat = record.foreignFat
        foreignFiber = record.foreignFiber
        foreignSugar = record.foreignSugar
        foreignSaturatedFat = record.foreignSaturatedFat
        foreignSalt = record.foreignSalt
        foreignWaterMilliliters = record.foreignWaterMilliliters
        foreignSources = record.foreignSources
        updatedAt = record.updatedAt
    }

    func makeRecord() -> DayHealthRecord {
        let record = DayHealthRecord(DayHealth(day: PlanDay(dayKey: dayKey) ?? PlanDay(year: 1970, month: 1, day: 1), activeKcal: activeKcal,
                                               creditPercent: creditPercent), updatedAt: updatedAt)
        record.dayKey = dayKey
        record.activeKcal = activeKcal
        record.creditPercent = creditPercent
        record.foreignKcal = foreignKcal
        record.foreignProtein = foreignProtein
        record.foreignCarbs = foreignCarbs
        record.foreignFat = foreignFat
        record.foreignFiber = foreignFiber
        record.foreignSugar = foreignSugar
        record.foreignSaturatedFat = foreignSaturatedFat
        record.foreignSalt = foreignSalt
        record.foreignWaterMilliliters = foreignWaterMilliliters
        record.foreignSources = foreignSources
        record.updatedAt = updatedAt
        return record
    }
}

/// One entry of the local activity log of the project progress (#332). It cannot be rebuilt from GitHub or Reminders, so it is backed up.
struct TaskActivityBackup: BackupEntity {
    static let modelName = "TaskActivityRecord"
    var id: UUID
    var taskKey: String
    var title: String
    var kindRaw: String
    var fromValue: String?
    var toValue: String?
    var projectKeys: [String]
    var occurredAt: Date

    init(_ record: TaskActivityRecord) {
        id = record.id
        taskKey = record.taskKey
        title = record.title
        kindRaw = record.kindRaw
        fromValue = record.fromValue
        toValue = record.toValue
        projectKeys = record.projectKeys
        occurredAt = record.occurredAt
    }

    func makeRecord() -> TaskActivityRecord {
        let record = TaskActivityRecord(TaskActivityEntry(kind: .created, taskKey: taskKey, title: title, projectKeys: projectKeys,
                                                          occurredAt: occurredAt), id: id)
        record.kindRaw = kindRaw
        record.fromValue = fromValue
        record.toValue = toValue
        return record
    }
}

/// The local rating of the cognitive load of a task (day planner S2). It cannot be rebuilt from the sources, so it is backed up.
struct TaskLoadBackup: BackupEntity {
    static let modelName = "TaskLoadRecord"
    var taskKey: String
    var levelRaw: String
    var sourceRaw: String
    var updatedAt: Date

    init(_ record: TaskLoadRecord) {
        taskKey = record.taskKey
        levelRaw = record.levelRaw
        sourceRaw = record.sourceRaw
        updatedAt = record.updatedAt
    }

    func makeRecord() -> TaskLoadRecord {
        let record = TaskLoadRecord(taskKey: taskKey, level: .medium, source: .manual, updatedAt: updatedAt)
        record.levelRaw = levelRaw
        record.sourceRaw = sourceRaw
        return record
    }
}

/// One food of "Meine Lebensmittel".
struct FoodBackup: BackupEntity {
    static let modelName = "FoodRecord"
    var id: UUID
    var name: String
    var referenceRaw: String
    var pieceGrams: Double?
    var kcal: Double
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var fiber: Double?
    var sugar: Double?
    var saturatedFat: Double?
    var salt: Double?
    var originRaw: String
    var barcode: String?
    var sourceNote: String?
    var createdAt: Date

    init(_ record: FoodRecord) {
        id = record.id
        name = record.name
        referenceRaw = record.referenceRaw
        pieceGrams = record.pieceGrams
        kcal = record.kcal
        protein = record.protein
        carbs = record.carbs
        fat = record.fat
        fiber = record.fiber
        sugar = record.sugar
        saturatedFat = record.saturatedFat
        salt = record.salt
        originRaw = record.originRaw
        barcode = record.barcode
        sourceNote = record.sourceNote
        createdAt = record.createdAt
    }

    func makeRecord() -> FoodRecord {
        let record = FoodRecord(FoodValue(id: id, name: name, reference: FoodReference(storageKind: referenceRaw, pieceGrams: pieceGrams),
                                          kcal: kcal), createdAt: createdAt)
        record.protein = protein
        record.carbs = carbs
        record.fat = fat
        record.fiber = fiber
        record.sugar = sugar
        record.saturatedFat = saturatedFat
        record.salt = salt
        record.originRaw = originRaw
        record.barcode = barcode
        record.sourceNote = sourceNote
        return record
    }
}

/// The origin is mandatory on the wire. Imported or unrecognized samples may
/// neither become Tagwerk recordings nor be replaced by a colliding UUID.
struct SleepNightBackup: BackupEntity {
    static let modelName = "SleepNightRecord"
    let source: String
    let night: Night

    init(_ record: SleepNightRecord) {
        source = record.sourceRaw
        night = record.night
    }

    private init(_ night: Night) {
        source = SleepNightRecord.tagwerk
        self.night = night
    }

    func makeRecord() -> SleepNightRecord {
        let record = SleepNightRecord(night)
        record.sourceRaw = source
        return record
    }

    @MainActor
    static func collect(in context: ModelContext) throws -> [Self] {
        try SleepHistoryStore(context: context).nights().map(Self.init)
    }

    static func validate(_ values: [Self]) throws {
        var seen = Set<UUID>()
        for value in values {
            guard value.source == SleepNightRecord.tagwerk, value.night.isValid,
                  seen.insert(value.night.id).inserted else { throw SleepHistoryStore.Failure.invalidData }
        }
    }

    /// Stage the replacement in the caller's transaction, including explicit empty arrays.
    @MainActor
    static func replace(_ values: [Self], in context: ModelContext) throws {
        try validate(values)
        var incoming = Dictionary(uniqueKeysWithValues: values.map { ($0.night.id, $0) })
        let records = try context.fetch(FetchDescriptor<SleepNightRecord>())
        for record in records where record.sourceRaw != SleepNightRecord.tagwerk && incoming[record.id] != nil {
            throw SleepHistoryStore.Failure.conflictingID
        }
        for record in records where record.sourceRaw == SleepNightRecord.tagwerk {
            guard let value = incoming.removeValue(forKey: record.id) else {
                context.delete(record)
                continue
            }
            if value.night != record.night {
                record.start = value.night.start
                record.end = value.night.end
                record.snores = value.night.snores
                record.timeZoneID = value.night.timeZoneID
            }
        }
        for value in incoming.values { context.insert(value.makeRecord()) }
    }
}
