import Foundation
import Security
import Testing
@testable import AIKit

private func encoded(_ bytes: Data) -> String {
    bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

private final class SigningFixture: @unchecked Sendable {
    // The test key is immutable and never leaves this process.
    static let shared = SigningFixture()
    let key: SecKey
    let jwks: String

    private init() {
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                        kSecAttrKeySizeInBits as String: 2048]
        let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, nil)!
        key = privateKey
        let der = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(privateKey)!, nil)! as Data
        // PKCS#1 for a 2048-bit RSA key with public exponent 65537.
        precondition(der.count == 270 && der.suffix(5) == Data([2, 3, 1, 0, 1]))
        let modulus = encoded(der.subdata(in: 9..<265))
        jwks = #"{"keys":[{"kid":"test","kty":"RSA","alg":"RS256","use":"sig","n":"\#(modulus)","e":"AQAB"}]}"#
    }
}

var testJWKS: String { SigningFixture.shared.jwks }

func makeJWT(_ claims: [String: Any], algorithm: String = "RS256") -> String {
    let defaults: [String: Any] = ["iss": "https://auth.openai.com", "aud": "oaiapp_new", "sub": "fixture",
                                   "exp": fixedNow.timeIntervalSince1970 + 300, "iat": fixedNow.timeIntervalSince1970]
    let payload = defaults.merging(claims) { _, value in value }
    let header = encoded(try! JSONSerialization.data(withJSONObject: ["alg": algorithm, "kid": "test"]))
    let message = header + "." + encoded(try! JSONSerialization.data(withJSONObject: payload))
    let signature = SecKeyCreateSignature(SigningFixture.shared.key, .rsaSignatureMessagePKCS1v15SHA256,
                                          Data(message.utf8) as CFData, nil)!
    return message + "." + encoded(signature as Data)
}

struct ChatGPTIdentityTests {
    @Test func rejectsInvalidSignaturesAndClaims() async {
        let good = makeJWT(["nonce": "login"])
        let other = makeJWT(["nonce": "login", "sub": "another"])
        let tampered = good.split(separator: ".").prefix(2).joined(separator: ".") + "." + String(other.split(separator: ".").last!)
        for token in [tampered, "bad", makeJWT([:], algorithm: "none"), makeJWT(["iss": "wrong"]),
                      makeJWT(["exp": fixedNow.timeIntervalSince1970]), makeJWT(["aud": "other"]),
                      makeJWT(["azp": "other"]), makeJWT(["sub": ""]), makeJWT(["iat": fixedNow.timeIntervalSince1970 + 120])] {
            let transport = StubAITransport()
            transport.enqueueJSON(ChatGPTIdentity.keysURL.path, testJWKS)
            await #expect(throws: ChatGPTAuthError.invalidIdentity) {
                try await ChatGPTIdentity.verify(token, clientID: "oaiapp_new", nonce: nil,
                                                  transport: transport, now: { fixedNow })
            }
        }
    }
}
