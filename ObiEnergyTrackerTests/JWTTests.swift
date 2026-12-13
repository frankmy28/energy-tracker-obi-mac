import Foundation
import Testing
@testable import ObiEnergyTracker

struct JWTTests {
    @Test func decodesAccountIdAndExpiry() throws {
        let token = TestJWT.make(["accountId": "acc-123", "sub": "subject", "exp": 1_800_000_000])
        let payload = try JWTPayload.decode(token)
        #expect(payload.accountId == "acc-123")
        #expect(payload.userId == "acc-123")
        #expect(payload.expiresAt == Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func fallsBackToSubject() throws {
        let payload = try JWTPayload.decode(TestJWT.make(["sub": "subject-only"]))
        #expect(payload.accountId == nil)
        #expect(payload.userId == "subject-only")
        #expect(payload.expiresAt == nil)
    }

    @Test func numericAccountIdBecomesString() throws {
        let payload = try JWTPayload.decode(TestJWT.make(["accountId": 42]))
        #expect(payload.userId == "42")
    }

    @Test func handlesBase64URLCharactersAndMissingPadding() throws {
        // "?>?" style bytes produce '-' and '_' in Base64URL; the claim length forces padding.
        let claims: [String: Any] = ["accountId": "ü~~~>>>???", "x": "a"]
        let token = TestJWT.make(claims)
        let payloadPart = String(token.split(separator: ".")[1])
        #expect(!payloadPart.contains("="))
        #expect(try JWTPayload.decode(token).accountId == "ü~~~>>>???")
    }

    @Test func base64URLDecodeAddsPadding() {
        #expect(JWTPayload.base64URLDecode("YQ") == Data("a".utf8))
        #expect(JWTPayload.base64URLDecode("YWI") == Data("ab".utf8))
        #expect(JWTPayload.base64URLDecode("YWJj") == Data("abc".utf8))
        #expect(JWTPayload.base64URLDecode("_-8") == Data([0xFF, 0xEF]))
        #expect(JWTPayload.base64URLDecode("Y") == nil)
    }

    @Test func rejectsMalformedTokens() {
        #expect(throws: JWTError.malformed) { try JWTPayload.decode("no-dots") }
        #expect(throws: JWTError.malformed) { try JWTPayload.decode("header..sig") }
        #expect(throws: JWTError.invalidBase64) { try JWTPayload.decode("h.!!!!.s") }
        #expect(throws: JWTError.invalidJSON) { try JWTPayload.decode("h.bm90IGpzb24.s") } // "not json"
    }
}
