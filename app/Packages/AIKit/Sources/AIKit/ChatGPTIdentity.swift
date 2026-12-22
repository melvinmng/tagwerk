import Foundation
import Security

/// Only the issuer's published keys may authorize a session. Never follow key URLs from a token.
enum ChatGPTIdentity {
    static let keysURL = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    static let planScope = "chatgpt.tokens.use.direct"

    struct Claims: Decodable, Sendable {
        let iss: String
        let sub: String
        let aud: Audience
        let azp: String?
        let exp: Double
        let iat: Double
        let nbf: Double?
        let nonce: String?
        let email: String?
        let auth: Account?
        struct Account: Decodable, Sendable { let chatgpt_account_id: String? }
        enum CodingKeys: String, CodingKey {
            case iss, sub, aud, azp, exp, iat, nbf, nonce, email
            case auth = "https://api.openai.com/auth"
        }
    }

    struct Audience: Decodable, Sendable {
        let values: [String]
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) { values = [value] }
            else { values = try container.decode([String].self) }
        }
    }

    private struct Header: Decodable {
        let alg: String
        let kid: String
        let crit: [String]?
    }

    private static func decode(_ value: String) throws -> Data {
        guard !value.isEmpty, value.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { throw ChatGPTAuthError.invalidIdentity }
        var encoded = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded) else { throw ChatGPTAuthError.invalidIdentity }
        return data
    }

    // Security imports RSA public keys as a PKCS#1 sequence of two positive DER integers.
    private static func der(_ tag: UInt8, _ bytes: Data) -> Data {
        let count = bytes.count
        let length: [UInt8] = count < 128 ? [UInt8(count)] :
            (count < 256 ? [0x81, UInt8(count)] : [0x82, UInt8(count >> 8), UInt8(count & 255)])
        return Data([tag] + length) + bytes
    }

    private static func publicKey(_ data: Data, kid: String) throws -> SecKey {
        guard let set = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let keys = set["keys"] as? [[String: Any]] else { throw ChatGPTAuthError.invalidIdentity }
        let matches = keys.filter { $0["kid"] as? String == kid }
        guard matches.count == 1, let key = matches.first, key["kty"] as? String == "RSA",
              key["alg"] as? String == "RS256", key["use"] as? String == "sig",
              let n = key["n"] as? String, let e = key["e"] as? String else { throw ChatGPTAuthError.invalidIdentity }
        let modulus = try decode(n)
        let exponent = try decode(e)
        guard (256...1024).contains(modulus.count), modulus[0] >= 128,
              (1...8).contains(exponent.count), exponent[0] > 0 else { throw ChatGPTAuthError.invalidIdentity }
        let positiveExponent = exponent[0] >= 128 ? Data([0]) + exponent : exponent
        let bytes = der(0x30, der(2, Data([0]) + modulus) + der(2, positiveExponent))
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        guard let result = SecKeyCreateWithData(bytes as CFData, attributes as CFDictionary, nil) else {
            throw ChatGPTAuthError.invalidIdentity
        }
        return result
    }

    static func verify(_ token: String, clientID: String, nonce: String?,
                       transport: AIHTTPTransport, now: @Sendable () -> Date) async throws -> Claims {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let header = try? JSONDecoder().decode(Header.self, from: decode(parts[0])),
              header.alg == "RS256", !header.kid.isEmpty, header.crit == nil else {
            throw ChatGPTAuthError.invalidIdentity
        }
        let signature = try decode(parts[2])
        let (data, response) = try await transport.data(for: URLRequest(url: keysURL, cachePolicy: .reloadIgnoringLocalCacheData))
        guard response.statusCode == 200, response.url == keysURL else { throw ChatGPTAuthError.network }
        let key = try publicKey(data, kid: header.kid)
        let message = Data((parts[0] + "." + parts[1]).utf8)
        let time = now().timeIntervalSince1970
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil),
              let claims = try? JSONDecoder().decode(Claims.self, from: decode(parts[1])),
              claims.iss == "https://auth.openai.com", !claims.sub.isEmpty,
              claims.aud.values.contains(clientID),
              (claims.azp == nil && claims.aud.values.count == 1) || claims.azp == clientID,
              claims.exp > time, claims.iat <= time + 60, claims.iat < claims.exp,
              (claims.nbf ?? 0) <= time else { throw ChatGPTAuthError.invalidIdentity }
        if let nonce, claims.nonce != nonce { throw ChatGPTAuthError.nonceMismatch }
        return claims
    }
}
