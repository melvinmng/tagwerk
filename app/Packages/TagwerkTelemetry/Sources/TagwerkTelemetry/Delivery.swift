import CryptoKit
import Foundation

public enum DeliveryResult: Sendable {
    case accepted, retry, rejected
}

public protocol TelemetryTransport: Sendable {
    func deliver(_ body: Data) async -> DeliveryResult
}

/// One connection per batch. A redirect must never forward a signed body to a second origin.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The test service uses HMAC. The private pilot authenticates at the tailnet boundary.
public struct PrivateTelemetryTransport: TelemetryTransport {
    private let endpoint: URL
    private let key: SymmetricKey?

    public init?(pilot: TelemetryPilot) {
        guard let url = URL(string: pilot.origin) else { return nil }
        endpoint = url.appending(path: "v1/events")
        key = nil
    }

    public init?(origin: String, admissionKey: Data) {
        guard let parts = URLComponents(string: origin), parts.scheme == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, parts.path.isEmpty, let url = parts.url,
              admissionKey.count == 32 else { return nil }
        endpoint = url.appending(path: "v1/events")
        key = SymmetricKey(data: admissionKey)
    }

    func request(_ body: Data, day: Int) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.httpShouldHandleCookies = false
        if let key {
            // The verifier accepts today and yesterday. No clock value or additional ID travels on the wire.
            let message = Data("tagwerk-v1/\(day)\n".utf8) + body
            let signature = HMAC<SHA256>.authenticationCode(for: message, using: key)
            request.setValue(Data(signature).base64EncodedString(), forHTTPHeaderField: "X-Tagwerk-Signature")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Tagwerk", forHTTPHeaderField: "User-Agent")
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        return request
    }

    public func deliver(_ body: Data) async -> DeliveryResult {
        guard body.count <= 8192, !Task.isCancelled else { return .rejected }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let day = Int(Date.now.timeIntervalSince1970 / 86400)
            let (_, response) = try await session.data(for: request(body, day: day))
            guard let http = response as? HTTPURLResponse else { return .retry }
            switch http.statusCode {
            case 204: return .accepted
            case 408, 425, 429, 500...599: return .retry
            default: return .rejected
            }
        } catch {
            return .retry
        }
    }
}
