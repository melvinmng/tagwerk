import Foundation
import Observation

/// Anything that streams a model response; `ChatGPTClient` in the app, a fake in tests.
public protocol ResponseStreaming: Sendable {
    func respond(model: String, instructions: String, input: [InputItem], tools: [ToolDefinition],
                 jsonSchema: (name: String, schema: Data)?) -> AsyncThrowingStream<StreamEvent, Error>
}

extension ChatGPTClient: ResponseStreaming {}

/// A function call the model asked for.
public struct ToolCall: Sendable, Identifiable, Equatable {
    /// The `call_id` of the call.
    public let id: String
    public let name: String
    public let arguments: Data

    public init(id: String, name: String, arguments: Data) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

/// Read functions run at once; write functions wait for the user's confirmation.
public enum ToolKind: Sendable {
    case read
    case write
}

/// Executes the app functions offered to the model. Errors are returned as output text,
/// so the model learns about them and can react.
@MainActor
public protocol ToolHandler: AnyObject {
    var definitions: [ToolDefinition] { get }
    func kind(of name: String) -> ToolKind
    func run(_ call: ToolCall) async -> String
    func requestInput(_ history: [InputItem]) throws -> [InputItem]
    /// What a stored chat keeps of one call: its arguments and its output (`nil` while the call is still open).
    /// The default keeps both unchanged. A tool whose output must not outlive the session (note text) shortens it here.
    func storedForm(of call: ToolCall, output: String?) -> (arguments: String, output: String?)
    /// Whether a read call is shown as a line in the chat (for example "Gelesen: …"). The default is `false`:
    /// read calls are invisible.
    func showsActivity(_ name: String) -> Bool
}

extension ToolHandler {
    public func requestInput(_ history: [InputItem]) throws -> [InputItem] { history }

    public func storedForm(of call: ToolCall, output: String?) -> (arguments: String, output: String?) {
        (String(decoding: call.arguments, as: UTF8.self), output)
    }

    public func showsActivity(_ name: String) -> Bool { false }
}

/// One entry of the visible chat.
public struct ChatMessage: Identifiable, Equatable, Sendable {
    public enum ActionStatus: Equatable, Sendable {
        case pending
        case running
        case done(String)
        case declined
        /// The user asked to revise the open cards (`Conversation.revise`); the model proposes a new set.
        case revised
    }

    public enum Content: Equatable, Sendable {
        case user(String)
        case assistant(String)
        /// A write function as an action card.
        case action(ToolCall, ActionStatus)
        /// A read function the tool handler shows as a line (`ToolHandler.showsActivity`); `output` is `nil` while it runs.
        case activity(ToolCall, output: String?)
    }

    public let id: Int
    public let content: Content
}

/// A chat with the model that can call app functions.
///
/// - The whole (truncated) history is sent with every call; the view context goes into `instructions`.
/// - Read calls run immediately, write calls wait for `confirm` or `decline`.
/// - Once every call of a round has an output, the next call follows; at most 8 calls per user message.
@MainActor
@Observable
public final class Conversation {
    public enum State: Equatable, Sendable {
        case idle
        case streaming
        case waitingForConfirmation
        case runningAction
        case failed(ChatGPTError)
    }

    public static let maxRounds = 8
    public static let maxInputItems = 40
    public static let maxOutputBytes = 16_384
    public static let declinedOutput = #"{"status":"declined","message":"Vom Nutzer abgelehnt."}"#
    /// `status` of the output that closes an open card when the user asks to revise all open cards.
    public static let revisionStatus = "revision_requested"
    public static let roundLimitOutput = #"{"status":"not_run","message":"Nicht ausgeführt: Grenze an Funktionsaufrufen erreicht."}"#
    public static let interruptedOutput = #"{"status":"not_run","message":"Nicht ausgeführt: Das Gespräch wurde unterbrochen."}"#
    public static let clippedNotice = "\n[gekürzt: Die Ausgabe war länger als 16 KB.]"

    public private(set) var history: [InputItem]
    public private(set) var pendingActions: [ToolCall] = []
    public private(set) var state: State = .idle
    /// Latest display preview. The full answer is committed directly to history.
    public private(set) var streamingText = ""
    /// True once older messages are no longer sent to the model.
    public private(set) var truncatedNotice = false
    /// True when the last user message hit the limit of function call rounds.
    public private(set) var roundLimitReached = false

    @ObservationIgnored private let responder: ResponseStreaming
    @ObservationIgnored private let tools: ToolHandler
    @ObservationIgnored private let model: @MainActor () async throws -> String
    @ObservationIgnored private let instructions: @MainActor () -> String
    @ObservationIgnored private var rounds = 0
    @ObservationIgnored private var runningCallID: String?
    /// The arguments the model proposed for each pending call the user has adjusted; kept in memory only.
    @ObservationIgnored private var proposedArguments: [String: Data] = [:]

    /// Restores a conversation. Calls without an output (the app ended while a card was open)
    /// are closed with a fixed output, so the history is always valid input.
    public init(responder: ResponseStreaming, tools: ToolHandler, model: @escaping @MainActor () async throws -> String,
                instructions: @escaping @MainActor () -> String, history: [InputItem] = []) {
        self.responder = responder
        self.tools = tools
        self.model = model
        self.instructions = instructions
        self.history = history
        self.truncatedNotice = history.count > Self.maxInputItems
        closeOpenCalls(output: Self.interruptedOutput)
    }

    // MARK: Actions

    /// True while an answer streams or an action runs; sending is not possible then.
    public var isBusy: Bool { state == .streaming || state == .runningAction }

    public func send(_ text: String) async {
        guard !isBusy else { return }
        closeOpenCalls(output: Self.declinedOutput)
        history.append(.user(text))
        rounds = 0
        roundLimitReached = false
        await runRound()
    }

    /// Like `send`, but the open cards are not rejected: each gets the output "revision_requested" with its current
    /// arguments (in the stored form of the tool, so no note text leaves the stored history twice) and whether the user
    /// changed them, and the model answers the message with a new set (plan ki-vorschlaege-anpassen, task B5, AN5a).
    /// The old cards stay in the chat as "revised". Nothing runs.
    public func revise(comment text: String) async {
        guard !isBusy else { return }
        for call in pendingActions {
            history.append(.functionOutput(callID: call.id, output: revisionOutput(for: call)))
        }
        // Anything else still open (cards the list does not know) is closed like for `send`.
        closeOpenCalls(output: Self.declinedOutput)
        history.append(.user(text))
        rounds = 0
        roundLimitReached = false
        await runRound()
    }

    /// `{"adjusted_by_user":…,"current":{…},"status":"revision_requested"}`. `current` holds the full arguments, so the model
    /// proposes the set anew from the real values (a note text shortened for storage would be written back as it is);
    /// `storableHistory` reduces it to the stored form of the call.
    private func revisionOutput(for call: ToolCall) -> String {
        let current = (try? JSONSerialization.jsonObject(with: call.arguments)) ?? String(decoding: call.arguments, as: UTF8.self)
        return Self.clipped(Self.revisionOutput(current: current, adjusted: isAdjusted(call)))
    }

    private static func revisionOutput(current: Any, adjusted: Bool) -> String {
        let object: [String: Any] = ["status": revisionStatus, "current": current, "adjusted_by_user": adjusted]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The same output with `current` in the stored form of the call; other outputs stay as they are.
    private func storedRevisionOutput(_ output: String, for call: ToolCall) -> String {
        guard Self.isRevisionOutput(output),
              let object = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else { return output }
        let stored = tools.storedForm(of: call, output: nil).arguments
        let current = (try? JSONSerialization.jsonObject(with: Data(stored.utf8))) ?? stored
        return Self.revisionOutput(current: current, adjusted: object["adjusted_by_user"] as? Bool ?? false)
    }

    /// Runs the pending call with the given ID. A view may still hold the call as the model proposed it, so the call
    /// that runs is always the current one, with the user's adjustments.
    public func confirm(_ call: ToolCall) async {
        guard let current = pendingActions.first(where: { $0.id == call.id }), runningCallID == nil else { return }
        runningCallID = current.id
        state = .runningAction
        var output = await tools.run(current)
        if let proposed = originalArguments(of: current) {
            output = Self.annotated(output, proposedArguments: proposed)
        }
        output = Self.clipped(output)
        runningCallID = nil
        resolve(current, output: output)
        await continueIfResolved()
    }

    public func decline(_ call: ToolCall) async {
        guard let current = pendingActions.first(where: { $0.id == call.id }), runningCallID != current.id else { return }
        resolve(current, output: Self.declinedOutput)
        await continueIfResolved()
    }

    // MARK: Adjusting pending calls

    /// Replaces the arguments of a pending call by the user's values, in the pending list and in the history, so the
    /// card, the stored form and the confirmation all see the same call. The arguments the model proposed are kept
    /// in memory for `resetAdjustment` and for the output of `confirm`. Returns the new call, or `nil` when the call is
    /// not pending, is running, or the arguments are not a JSON object. Nothing is sent and nothing runs.
    @discardableResult
    public func adjust(_ call: ToolCall, arguments: Data) -> ToolCall? {
        guard runningCallID != call.id,
              let index = pendingActions.firstIndex(where: { $0.id == call.id }),
              (try? JSONSerialization.jsonObject(with: arguments)) is [String: Any] else { return nil }
        let current = pendingActions[index]
        let original = proposedArguments[current.id] ?? current.arguments
        let adjusted = ToolCall(id: current.id, name: current.name, arguments: arguments)
        guard replaceArguments(of: adjusted) else { return nil }
        pendingActions[index] = adjusted
        // Adjusting back to the proposal is no adjustment.
        proposedArguments[current.id] = Self.sameJSON(original, arguments) ? nil : original
        return adjusted
    }

    /// Puts the arguments of the model back. `nil` when the call was not adjusted.
    @discardableResult
    public func resetAdjustment(_ call: ToolCall) -> ToolCall? {
        guard runningCallID != call.id, let original = proposedArguments[call.id],
              let index = pendingActions.firstIndex(where: { $0.id == call.id }) else { return nil }
        let restored = ToolCall(id: call.id, name: call.name, arguments: original)
        guard replaceArguments(of: restored) else { return nil }
        pendingActions[index] = restored
        proposedArguments[call.id] = nil
        return restored
    }

    /// The arguments of the model for a pending call the user adjusted; `nil` for a call that is not adjusted.
    public func originalArguments(of call: ToolCall) -> Data? {
        proposedArguments[call.id]
    }

    /// True while the pending call differs from what the model proposed.
    public func isAdjusted(_ call: ToolCall) -> Bool {
        proposedArguments[call.id] != nil
    }

    /// Swaps the arguments of the open call in the history.
    private func replaceArguments(of call: ToolCall) -> Bool {
        guard let index = history.lastIndex(where: {
            if case .functionCall(let id, _, _) = $0 { id == call.id } else { false }
        }) else { return false }
        history[index] = .functionCall(callID: call.id, name: call.name, arguments: String(decoding: call.arguments, as: UTF8.self))
        return true
    }

    /// Repeats the failed call with the same history.
    public func retry() async {
        guard case .failed = state else { return }
        rounds = max(0, rounds - 1)
        await runRound()
    }

    /// Clears the history; not while an answer or an action is running (it would land in the cleared history).
    public func clear() {
        guard !isBusy else { return }
        history = []
        pendingActions = []
        proposedArguments = [:]
        streamingText = ""
        truncatedNotice = false
        roundLimitReached = false
        rounds = 0
        state = .idle
    }

    // MARK: Stored form

    /// The history with every function call and output reduced by `ToolHandler.storedForm`; this is what gets saved.
    /// Order, items and call IDs stay, so indices into the history remain valid. `history` itself is not changed:
    /// during the session the model keeps seeing the full results.
    public var storableHistory: [InputItem] {
        var calls: [String: ToolCall] = [:]
        var outputs: [String: String] = [:]
        for item in history {
            switch item {
            case .functionCall(let id, let name, let arguments): calls[id] = ToolCall(id: id, name: name, arguments: Data(arguments.utf8))
            case .functionOutput(let id, let output): outputs[id] = output
            default: break
            }
        }
        return history.map { item in
            switch item {
            case .functionCall(let id, let name, _):
                guard let call = calls[id] else { return item }
                return .functionCall(callID: id, name: name, arguments: tools.storedForm(of: call, output: outputs[id]).arguments)
            case .functionOutput(let id, let output):
                guard let call = calls[id] else { return item }
                let reduced = tools.storedForm(of: call, output: output).output ?? output
                return .functionOutput(callID: id, output: storedRevisionOutput(reduced, for: call))
            default:
                return item
            }
        }
    }

    /// Replaces the history in memory by `storableHistory`: the chat goes on, what the model read earlier is gone
    /// (it ends a note session without ending the chat). Does nothing while a turn is running.
    public func reduceToStoredForm() {
        guard !isBusy else { return }
        closeOpenCalls(output: Self.declinedOutput)
        if state == .waitingForConfirmation { state = .idle }
        history = storableHistory
    }

    // MARK: Visible messages

    public var messages: [ChatMessage] {
        var outputs: [String: String] = [:]
        for case .functionOutput(let id, let output) in history { outputs[id] = output }
        var result: [ChatMessage] = []
        for (index, item) in history.enumerated() {
            switch item {
            case .user(let text), .userImage(let text, _), .userImages(let text, _):
                result.append(ChatMessage(id: index, content: .user(text)))
            case .assistant(let text):
                result.append(ChatMessage(id: index, content: .assistant(text)))
            case .functionCall(let id, let name, let arguments):
                let call = ToolCall(id: id, name: name, arguments: Data(arguments.utf8))
                if tools.kind(of: name) == .write {
                    result.append(ChatMessage(id: index, content: .action(call, status(of: id, output: outputs[id]))))
                } else if tools.showsActivity(name) {
                    result.append(ChatMessage(id: index, content: .activity(call, output: outputs[id])))
                }
            case .functionOutput:
                continue
            }
        }
        return result
    }

    private func status(of id: String, output: String?) -> ChatMessage.ActionStatus {
        if runningCallID == id { return .running }
        guard let output else { return .pending }
        if output == Self.declinedOutput { return .declined }
        return Self.isRevisionOutput(output) ? .revised : .done(output)
    }

    // MARK: Rounds

    private func runRound() async {
        rounds += 1
        state = .streaming
        streamingText = ""
        var calls: [ToolCall] = []
        let answer = StreamingAnswer { [weak self] in self?.streamingText = $0 }
        do {
            defer { answer.stop() }
            let model = try await model()
            let input = Self.truncated(try tools.requestInput(history))
            truncatedNotice = truncatedNotice || input.count < history.count
            let stream = responder.respond(model: model, instructions: instructions(), input: input,
                                           tools: tools.definitions, jsonSchema: nil)
            for try await event in stream {
                try Task.checkCancellation()
                switch event {
                case .textDelta(let delta):
                    answer.append(delta)
                case .functionCall(let id, let name, let arguments):
                    calls.append(ToolCall(id: id, name: name, arguments: Data(arguments.utf8)))
                case .completed:
                    break
                }
            }
            // A cancelled AsyncThrowingStream can also finish without throwing.
            try Task.checkCancellation()
        } catch is CancellationError {
            streamingText = ""
            state = .idle
            return
        } catch let error as URLError where error.code == .cancelled {
            streamingText = ""
            state = .idle
            return
        } catch {
            // Half answers and half calls are discarded; the user can retry.
            streamingText = ""
            state = Task.isCancelled ? .idle : .failed(error as? ChatGPTError ?? .network)
            return
        }

        if !answer.text.isEmpty { history.append(.assistant(answer.text)) }
        streamingText = ""
        for call in calls {
            history.append(.functionCall(callID: call.id, name: call.name, arguments: String(decoding: call.arguments, as: UTF8.self)))
        }
        guard !calls.isEmpty else {
            state = .idle
            return
        }
        if rounds >= Self.maxRounds {
            for call in calls { history.append(.functionOutput(callID: call.id, output: Self.roundLimitOutput)) }
            roundLimitReached = true
            state = .idle
            return
        }
        for call in calls where tools.kind(of: call.name) == .read {
            history.append(.functionOutput(callID: call.id, output: Self.clipped(await tools.run(call))))
        }
        pendingActions = calls.filter { tools.kind(of: $0.name) == .write }
        await continueIfResolved()
    }

    private func resolve(_ call: ToolCall, output: String) {
        history.append(.functionOutput(callID: call.id, output: output))
        pendingActions.removeAll { $0.id == call.id }
        proposedArguments[call.id] = nil
    }

    private func continueIfResolved() async {
        // A confirmed action may still be running; it continues the conversation when it ends.
        guard runningCallID == nil else { return }
        if pendingActions.isEmpty {
            await runRound()
        } else {
            state = .waitingForConfirmation
        }
    }

    private func closeOpenCalls(output: String) {
        for id in Self.openCallIDs(in: history) {
            history.append(.functionOutput(callID: id, output: output))
        }
        pendingActions = []
        proposedArguments = [:]
    }

    // MARK: Helpers

    /// Call IDs without an output, in history order.
    static func openCallIDs(in history: [InputItem]) -> [String] {
        var answered = Set<String>()
        for case .functionOutput(let id, _) in history { answered.insert(id) }
        var open: [String] = []
        for case .functionCall(let id, _, _) in history where !answered.contains(id) && !open.contains(id) {
            open.append(id)
        }
        return open
    }

    /// The last items, cut only at a user message so calls and their outputs stay together.
    /// A single turn longer than the limit is kept whole from its user message.
    static func truncated(_ history: [InputItem]) -> [InputItem] {
        guard history.count > maxInputItems else { return history }
        let earliest = history.count - maxInputItems
        let userIndices = history.indices.filter {
            switch history[$0] {
            case .user, .userImage, .userImages: true
            default: false
            }
        }
        if let start = userIndices.first(where: { $0 >= earliest }) {
            return Array(history[start...])
        }
        if let lastUser = userIndices.last {
            return Array(history[lastUser...])
        }
        return Array(history.suffix(maxInputItems))
    }

    /// Tells the model that the user changed the call: a JSON object output gets `adjusted_by_user` and `proposed`
    /// (the arguments of the model) next to its own fields, so errors stay readable on the top level; any other output
    /// gets a sentence.
    static func annotated(_ output: String, proposedArguments: Data) -> String {
        if let object = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any],
           let proposed = try? JSONSerialization.jsonObject(with: proposedArguments) {
            var annotated = object
            annotated["adjusted_by_user"] = true
            annotated["proposed"] = proposed
            if let data = try? JSONSerialization.data(withJSONObject: annotated, options: [.sortedKeys, .withoutEscapingSlashes]) {
                return String(decoding: data, as: UTF8.self)
            }
        }
        return output + "\nDer Nutzer hat die Werte geändert. Vorgeschlagen war: "
            + String(decoding: proposedArguments, as: UTF8.self)
    }

    /// True for the output that closes a card for `revise`.
    static func isRevisionOutput(_ output: String) -> Bool {
        guard output.contains(revisionStatus),
              let object = (try? JSONSerialization.jsonObject(with: Data(output.utf8))) as? [String: Any] else { return false }
        return object["status"] as? String == revisionStatus
    }

    /// Equal as JSON values, whatever the key order.
    static func sameJSON(_ a: Data, _ b: Data) -> Bool {
        guard let first = try? JSONSerialization.jsonObject(with: a), let second = try? JSONSerialization.jsonObject(with: b) else { return a == b }
        return (first as? NSObject) == (second as? NSObject)
    }

    /// Keeps a tool output within 16 KB (UTF-8), cut at a character boundary.
    static func clipped(_ output: String) -> String {
        guard output.utf8.count > maxOutputBytes else { return output }
        var clipped = ""
        var bytes = 0
        for character in output {
            let size = character.utf8.count
            guard bytes + size <= maxOutputBytes else { break }
            clipped.append(character)
            bytes += size
        }
        return clipped + clippedNotice
    }
}
