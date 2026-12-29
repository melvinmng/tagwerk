import AIKit
import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// A responder whose stream never ends, for the timeout.
private final class HangingResponder: ResponseStreaming, @unchecked Sendable {
    func respond(model: String, instructions: String, input: [InputItem], tools: [ToolDefinition],
                 jsonSchema: (name: String, schema: Data)?) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { _ in }
    }
}

/// All data is invented; addresses use example.com.
@MainActor
final class MailTaskModelTests {
    let responder = FakePlanResponder()
    var consent = true
    var consentGrants = 0
    var modelCalls = 0
    static let answer = #"{"title":"Angebot bis Freitag senden","summary":"Erika bittet um das Angebot.","due":"2026-11-27"}"#

    let mail = MailMessage(subject: "Angebot", senderName: "Erika Muster", senderAddress: "erika@example.com",
                           date: Date(timeIntervalSince1970: 1_800_000_000), messageID: "abc123@mail.example.com",
                           bodyText: "Hallo Max, bitte schick mir das Angebot bis Freitag, den 27.11.2026.")

    private func makeSummarizer(_ responder: any ResponseStreaming, timeout: Duration = .seconds(30)) -> MailSummarizer {
        MailSummarizer(responder: responder, model: { [unowned self] in modelCalls += 1; return "gpt-test" },
                       hasConsent: { [unowned self] in consent }, timeout: timeout, language: { .german },
                       calendar: { makeTestCalendar() }, now: { Self.now })
    }

    static var now: Date { makeTestCalendar().date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 12))! }

    private func makeModel(mail: MailMessage? = nil, text: String? = nil, responder: (any ResponseStreaming)? = nil,
                           timeout: Duration = .seconds(30)) -> MailTaskModel {
        let summarizer = makeSummarizer(responder ?? self.responder, timeout: timeout)
        let hasConsent: @MainActor () -> Bool = { [unowned self] in consent }
        let grant: @MainActor () -> Void = { [unowned self] in consent = true; consentGrants += 1 }
        if let text { return MailTaskModel(text: text, summarizer: summarizer, hasConsent: hasConsent, grantConsent: grant) }
        return MailTaskModel(mail: mail ?? self.mail, summarizer: summarizer, hasConsent: hasConsent, grantConsent: grant)
    }

    /// Waits until the request of the model is done (it runs in a task).
    private func settle(_ model: MailTaskModel) async {
        for _ in 0..<200 where model.phase == .loading || model.phase == .idle && responder.calls.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        for _ in 0..<50 where model.phase == .loading { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func withoutConsent_neverCallsTheResponder() async {
        consent = false
        let model = makeModel()
        model.summarize()
        #expect(model.showsConsent)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(responder.calls.isEmpty)
        #expect(modelCalls == 0)
        // The sheet shows the subject as the title and the link back to the mail.
        #expect(model.title == "Angebot")
        #expect(model.prefill.notes.contains("message://%3Cabc123@mail.example.com%3E"))
    }

    @Test func withConsent_callsOnce() async throws {
        responder.enqueue(Self.answer)
        let model = makeModel()
        model.summarize()
        model.summarize()  // a second tap while loading changes nothing
        await settle(model)
        #expect(responder.calls.count == 1)
        #expect(model.title == "Angebot bis Freitag senden")
        #expect(model.due == DueDate(year: 2026, month: 11, day: 27))
        #expect(model.notes == "Erika bittet um das Angebot.")
        #expect(model.prefill.notes.hasPrefix("Erika bittet um das Angebot."))
        #expect(model.suggestedFields == [.title, .notes, .due])
        #expect(try #require(responder.calls.first).schema == "mail_task")
    }

    @Test func consentGiven_storesTheConsentAndCallsOnce() async {
        consent = false
        responder.enqueue(Self.answer)
        let model = makeModel()
        model.summarize()
        #expect(responder.calls.isEmpty)
        model.consentGiven()
        await settle(model)
        #expect(consentGrants == 1)
        #expect(!model.showsConsent)
        #expect(responder.calls.count == 1)
    }

    @Test func userEditedTitle_isNotOverwritten() async {
        responder.enqueue(Self.answer)
        let model = makeModel()
        model.editTitle("Mein Titel")
        model.summarize()
        await settle(model)
        #expect(model.title == "Mein Titel")
        #expect(!model.suggestedFields.contains(.title))
        #expect(model.suggestedFields.contains(.notes))
    }

    @Test func confirmedSuggestion_losesItsMark() async {
        responder.enqueue(Self.answer)
        let model = makeModel()
        model.summarize()
        await settle(model)
        model.confirm(.due)
        #expect(!model.suggestedFields.contains(.due))
        model.editNotes("Eigene Notiz")
        #expect(!model.suggestedFields.contains(.notes))
        #expect(model.notes == "Eigene Notiz")
    }

    @Test func dueTimeToggle_restoresTheLatestTimeOnTheSelectedDay() {
        let model = makeModel()
        model.editDue(DueDate(year: 2026, month: 11, day: 27, hour: 15, minute: 40))
        model.editDue(DueDate(year: 2026, month: 11, day: 27, hour: 0, minute: 25))

        model.setDueTimeEnabled(false)
        #expect(model.prefill.due == DueDate(year: 2026, month: 11, day: 27))
        model.editDue(DueDate(year: 2026, month: 12, day: 1))
        model.setDueTimeEnabled(true)

        #expect(model.prefill.due == DueDate(year: 2026, month: 12, day: 1, hour: 0, minute: 25))
    }

    @Test(arguments: [
        DueDate(year: 2026, month: 3, day: 29),
        DueDate(year: 2026, month: 10, day: 25)
    ])
    func dueTimeToggle_defaultsToNineLocalTimeOnClockChangeDays(_ day: DueDate) throws {
        let model = makeModel()
        let calendar = makeTestCalendar()
        model.editDue(day)

        model.setDueTimeEnabled(true)

        let due = try #require(model.prefill.due)
        var expected = day.dayComponents()
        expected.hour = 9
        expected.minute = 0
        #expect(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due.startDate(in: calendar)) == expected)
    }

    @Test func dueTimeToggle_restoresTheTimeFromASuggestion() async {
        responder.enqueue(#"{"title":"Send the quote","summary":"Confirm the price.","due":"2026-11-27T16:45"}"#)
        let model = makeModel()
        model.summarize()
        await settle(model)
        #expect(model.suggestedFields.contains(.due))

        model.setDueTimeEnabled(false)
        #expect(model.prefill.due == DueDate(year: 2026, month: 11, day: 27))
        #expect(!model.suggestedFields.contains(.due))

        model.setDueTimeEnabled(true)
        #expect(model.prefill.due == DueDate(year: 2026, month: 11, day: 27, hour: 16, minute: 45))
    }

    @Test func removingTheDueDate_clearsTheRememberedTime() {
        let model = makeModel()
        model.editDue(DueDate(year: 2026, month: 11, day: 27, hour: 16, minute: 45))
        model.setDueTimeEnabled(false)
        model.editDue(nil)
        model.editDue(DueDate(year: 2026, month: 12, day: 1))
        model.setDueTimeEnabled(true)

        #expect(model.prefill.due == DueDate(year: 2026, month: 12, day: 1, hour: 9, minute: 0))
    }

    @Test func invalidAnswer_showsNotRecognized() async {
        responder.enqueue("das ist kein JSON")
        let model = makeModel()
        model.summarize()
        await settle(model)
        #expect(model.phase == .failed(MailSummarizer.Failure.notRecognized.message))
        #expect(model.title == "Angebot")
    }

    @Test func emptyTitleAnswer_showsNotRecognized() async {
        responder.enqueue(#"{"title":"  ","summary":"x","due":null}"#)
        let model = makeModel()
        model.summarize()
        await settle(model)
        #expect(model.phase == .failed(MailSummarizer.Failure.notRecognized.message))
    }

    @Test func timeout_showsTimeout() async {
        let model = makeModel(responder: HangingResponder(), timeout: .milliseconds(50))
        model.summarize()
        for _ in 0..<100 where model.phase == .loading || model.phase == .idle { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(model.phase == .failed(MailSummarizer.Failure.timeout.message))
        #expect(model.canContinue)
    }

    @Test func networkFailure_showsNetwork() async {
        responder.enqueueFailure(.network)
        let model = makeModel()
        model.summarize()
        await settle(model)
        #expect(model.phase == .failed(MailSummarizer.Failure.network.message))
    }

    @Test func prefill_keepsSenderAndLinkInTheNotes() {
        let model = makeModel()
        #expect(model.prefill.notes == "Von: Erika Muster\nmessage://%3Cabc123@mail.example.com%3E")
        var withoutID = mail
        withoutID.messageID = nil
        #expect(makeModel(mail: withoutID).prefill.notes == "Von: Erika Muster")
    }

    @Test func notes_withoutSummary_isEmpty() {
        let model = makeModel()
        #expect(model.notes.isEmpty)
        #expect(!model.suggestedFields.contains(.notes))
    }

    @Test func editNotes_thenSummary_keepsTheUsersText() async {
        responder.enqueue(Self.answer)
        let model = makeModel()
        model.editNotes("Meine Notiz")
        model.summarize()
        await settle(model)
        #expect(model.notes == "Meine Notiz")
        #expect(!model.suggestedFields.contains(.notes))
        #expect(model.title == "Angebot bis Freitag senden")
    }

    @Test func prefill_afterEditingNotes_stillAppendsSenderAndLink() {
        let model = makeModel()
        model.editNotes("Eigener Text")
        #expect(model.prefill.notes == "Eigener Text\n\nVon: Erika Muster\nmessage://%3Cabc123@mail.example.com%3E")
        // Emptying the field leaves sender and link, without a leading gap.
        model.editNotes("")
        #expect(model.prefill.notes == "Von: Erika Muster\nmessage://%3Cabc123@mail.example.com%3E")
    }

    @Test func senderNote_neverContainsTheAddress() {
        let model = makeModel()
        #expect(model.senderNote == "Von: Erika Muster")
        #expect(model.hasMailLink)
        // Without a name the row stays empty instead of falling back to the address, which would reach the notes.
        var anonymous = mail
        anonymous.senderName = nil
        let unnamed = makeModel(mail: anonymous)
        #expect(unnamed.senderNote == nil)
        #expect(!unnamed.prefill.notes.contains("erika@example.com"))
        #expect(!(model.senderNote ?? "").contains("@"))
    }

    @Test func plainText_hasNoSenderNoteAndNoLink() {
        let model = makeModel(text: "Rechnung 4711 offen\nBitte bis Montag zahlen.")
        #expect(model.senderNote == nil)
        #expect(!model.hasMailLink)
    }

    @Test func bodyPreview_cutsAtWordBoundary() {
        var long = mail
        long.bodyText = (1...60).map { "Wort\($0)" }.joined(separator: " ")
        let model = makeModel(mail: long)
        let preview = model.bodyPreview
        #expect(preview.count <= MailTaskModel.previewLength)
        #expect(long.bodyText.hasPrefix(preview))
        // The cut falls on a space: the next character of the mail is white space.
        let next = long.bodyText[long.bodyText.index(long.bodyText.startIndex, offsetBy: preview.count)]
        #expect(next == " ")
        #expect(model.bodyIsTruncated)
        // A short mail is shown whole.
        let short = makeModel()
        #expect(short.bodyPreview == mail.bodyText)
        #expect(!short.bodyIsTruncated)
        // A text without any space is cut hard instead of being dropped.
        long.bodyText = String(repeating: "x", count: 400)
        #expect(makeModel(mail: long).bodyPreview.count == MailTaskModel.previewLength)
    }

    @Test func sentInput_excludesAddressesAndMessageID() async throws {
        responder.enqueue(Self.answer)
        var long = mail
        long.bodyText = "Kontakt: erika@example.com. " + String(repeating: "x", count: 13_000)
        let model = makeModel(mail: long)
        model.summarize()
        await settle(model)
        let call = try #require(responder.calls.first)
        guard case .user(let sent) = try #require(call.input.first) else {
            Issue.record("Expected a user item")
            return
        }
        #expect(sent.hasPrefix("Betreff: Angebot\nVon: Erika Muster\nText:\n"))
        #expect(!sent.contains("abc123@mail.example.com"))
        #expect(!sent.contains("message://"))
        // The sender's address is not sent as a header; the cut text is limited.
        #expect(!sent.contains("Von: Erika Muster <"))
        #expect(!sent.contains("erika@example.com"))
        #expect(sent.contains("Kontakt: [Adresse]."))
        #expect(sent.count <= 12_000 + 80)
        #expect(responder.instructions.first == MailTaskSuggestion.instructions(language: .german, today: Self.now, calendar: makeTestCalendar()))
    }

    @Test func pastedText_usesFirstLineAsTitle() {
        let model = makeModel(text: "\n  Rechnung 4711 offen\nBitte bis Montag zahlen.")
        #expect(model.title == "Rechnung 4711 offen")
        #expect(model.mailLink == nil)
        #expect(model.notes.isEmpty)
        #expect(model.prefill == .init(title: "Rechnung 4711 offen", notes: "", due: nil))
    }

    @Test func prefill_carriesTheFieldsToTheNewTaskSheet() async {
        responder.enqueue(Self.answer)
        let model = makeModel()
        model.summarize()
        await settle(model)
        #expect(model.prefill.title == "Angebot bis Freitag senden")
        #expect(model.prefill.due == DueDate(year: 2026, month: 11, day: 27))
        #expect(model.prefill.notes.contains("message://"))
    }
}

/// Gregorian calendar in Berlin, like the app's own.
private func makeTestCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}
