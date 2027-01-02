import Foundation
import TagwerkCore

/// Wire values for Jira's schema-dependent fields. Only known keys are projected into tasks and the cache.
enum JiraJSON: Codable, Equatable, Sendable {
    case object([String: JiraJSON]), array([JiraJSON]), string(String), integer(Int), decimal(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let text = try? value.decode(String.self) { self = .string(text) }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? value.decode(Int.self) { self = .integer(number) }
        else if let number = try? value.decode(Double.self) { self = .decimal(number) }
        else if let list = try? value.decode([JiraJSON].self) { self = .array(list) }
        else { self = .object(try value.decode([String: JiraJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .string(let text): try value.encode(text)
        case .integer(let number): try value.encode(number)
        case .decimal(let number): try value.encode(number)
        case .bool(let flag): try value.encode(flag)
        case .array(let list): try value.encode(list)
        case .object(let fields): try value.encode(fields)
        }
    }

    subscript(_ name: String) -> JiraJSON { fields?[name] ?? .null }
    var fields: [String: JiraJSON]? { if case .object(let fields) = self { fields } else { nil } }
    var values: [JiraJSON]? { if case .array(let list) = self { list } else { nil } }
    var text: String? { if case .string(let text) = self { text } else { nil } }
    var flag: Bool? { if case .bool(let flag) = self { flag } else { nil } }
    var number: Int? { if case .integer(let number) = self { number } else { nil } }
    var id: String? { text ?? number.map(String.init) }
    var numericID: String? {
        guard let id, !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return id
    }

    @concurrent static func decode(_ data: Data) async throws -> JiraJSON {
        if data.isEmpty { return .null }
        do { return try JSONDecoder().decode(Self.self, from: data) }
        catch { throw JiraFailure.invalidResponse }
    }
}

enum JiraFailure: Error, Equatable, Sendable {
    case invalidResponse, configuration, denied, expired, access, missing, rateLimit, network, invalidInput
    case unavailable, incomplete, multipleTransitions, transitionForm, noTransition, readOnly
    case changed, partialWrite, unknownWrite, keychain, created(String), required([String])

    var message: String {
        switch self {
        case .invalidResponse: String(localized: "Die Antwort von Jira ist unvollständig.")
        case .configuration: String(localized: "Für diese App-Version ist die Jira-Anmeldung noch nicht eingerichtet.")
        case .denied: String(localized: "Die Jira-Anmeldung wurde nicht bestätigt.")
        case .expired: String(localized: "Die Jira-Anmeldung ist abgelaufen.")
        case .access: String(localized: "Dir fehlt die Berechtigung für diese Aktion in Jira.")
        case .missing: String(localized: "Der Eintrag ist in Jira nicht mehr verfügbar oder für dich nicht sichtbar.")
        case .rateLimit: String(localized: "Jira begrenzt gerade die Anfragen. Versuche es später erneut.")
        case .network: String(localized: "Keine Verbindung zu Jira.")
        case .invalidInput: String(localized: "Jira akzeptiert diese Werte nicht. Prüfe die Felder und den Workflow im Vorgang.")
        case .unavailable: String(localized: "Jira ist gerade nicht erreichbar.")
        case .incomplete: String(localized: "Jira hat nicht alle Seiten geliefert. Der letzte vollständige Stand bleibt erhalten.")
        case .multipleTransitions: String(localized: "Mehrere Übergänge sind möglich. Wähle den gewünschten Schritt im Statusmenü.")
        case .transitionForm: String(localized: "Dieser Übergang verlangt weitere Angaben. Öffne den Vorgang in Jira.")
        case .noTransition: String(localized: "Der Jira-Workflow bietet dafür gerade keinen direkten Übergang an.")
        case .readOnly: String(localized: "Dieses Feld lässt sich bei diesem Vorgang in Jira nicht ändern.")
        case .changed: String(localized: "Der Jira-Vorgang hat sich inzwischen geändert. Lade ihn erneut.")
        case .partialWrite: String(localized: "Die Felder wurden gespeichert. Prüfe den Status in Jira, bevor du den Übergang wiederholst.")
        case .unknownWrite: String(localized: "Die Bestätigung von Jira fehlt. Prüfe den Vorgang vor einem weiteren Versuch.")
        case .keychain: String(localized: "Der Schlüsselbund ist gerade nicht verfügbar.")
        case .created(let key): String(localized: "Jira hat \(key) angelegt. Lade die Liste neu, bevor du weitere Vorgänge anlegst.")
        case .required(let names): String(localized: "Weitere Pflichtfelder in Jira: \(names.joined(separator: ", "))")
        }
    }

    static func mapped(_ error: Error) -> Error {
        guard let failure = error as? Self else { return error }
        switch failure {
        case .expired: return TaskWriteError.signedOut
        case .missing: return TaskWriteError.notFound
        default: return TaskWriteError.failed(failure.message)
        }
    }
}

struct JiraReply: Sendable {
    let status: Int
    let data: Data
    var location: URL? = nil
    var retryAt: Date? = nil

    func checked() async throws -> JiraJSON {
        switch status {
        case 200...299: return try await JiraJSON.decode(data)
        case 400, 422: throw JiraFailure.invalidInput
        case 401: throw JiraFailure.expired
        case 403: throw JiraFailure.access
        case 404, 410: throw JiraFailure.missing
        case 409, 412: throw JiraFailure.changed
        case 429: throw JiraFailure.rateLimit
        default: throw JiraFailure.unavailable
        }
    }
}

protocol JiraTransport: Sendable {
    func send(_ request: URLRequest) async throws -> JiraReply
}

/// No credentials, cookies, challenge responses or redirects are shared with other sessions.
final class JiraHTTPS: NSObject, JiraTransport, URLSessionTaskDelegate {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 35
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    deinit { session.invalidateAndCancel() }

    func send(_ request: URLRequest) async throws -> JiraReply {
        guard request.url?.scheme == "https" else { throw JiraFailure.configuration }
        do {
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw JiraFailure.invalidResponse }
            let location = http.statusCode == 302 ? http.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0) } : nil
            let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap { ISO8601DateFormatter().date(from: $0) }
            let retryAt = http.statusCode == 429 ? retry.map { Date().addingTimeInterval($0) } ?? reset : nil
            return JiraReply(status: http.statusCode, data: body, location: location, retryAt: retryAt)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is URLError {
            throw JiraFailure.network
        }
    }
}

extension URLRequest {
    static func jira(_ url: URL, method: String = "GET", token: String? = nil, body: JiraJSON? = nil) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}
