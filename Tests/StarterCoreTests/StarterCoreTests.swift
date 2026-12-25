import Foundation
import XCTest
@testable import StarterCore

final class StarterCoreTests: XCTestCase {
    func testJSONValueRoundTripKeepsIntegerNumbers() throws {
        let value: JSONValue = .object([
            "count": .number(3),
            "ratio": .number(1.5),
            "nested": .array([.string("a"), .null, .bool(true)]),
        ])

        let data = try value.encodedData()
        let decoded = try JSONValue.decode(from: data)

        XCTAssertEqual(decoded["count"]?.intValue, 3)
        if case .number(let ratio) = decoded["ratio"] {
            XCTAssertEqual(ratio, 1.5, accuracy: 0.0001)
        } else {
            XCTFail("Expected ratio to decode as a number")
        }
        XCTAssertEqual(decoded["nested"]?.arrayValue?.count, 3)
        XCTAssertEqual(decoded["nested"]?.arrayValue?[0].stringValue, "a")
        XCTAssertEqual(decoded["nested"]?.arrayValue?[1], .null)
        XCTAssertEqual(decoded["nested"]?.arrayValue?[2].boolValue, true)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"count\":3"), "Integer JSON numbers should not become 3.0: \(json)")
        XCTAssertFalse(json.contains("3.0"))
    }

    func testISO8601ParsesFractionalAndPlainTimestamps() throws {
        let fractional = try XCTUnwrap(ISO8601Date.parse("2026-12-25T10:20:30.123Z"))
        let plain = try XCTUnwrap(ISO8601Date.parse("2026-12-25T10:20:30Z"))
        XCTAssertEqual(fractional.timeIntervalSince1970, plain.timeIntervalSince1970, accuracy: 0.5)

        let encoded = ISO8601Date.string(from: fractional)
        let reparsed = try XCTUnwrap(ISO8601Date.parse(encoded))
        XCTAssertEqual(reparsed.timeIntervalSince1970, fractional.timeIntervalSince1970, accuracy: 0.001)
    }

    func testAPIErrorSurfacesBackendCodes() {
        let quota = APIError.quotaExceeded(resource: "storage")
        XCTAssertEqual(quota.errorDescription, "Quota exceeded (storage).")
        XCTAssertFalse(quota.isUnauthorized)

        let conflict = APIError.conflict(message: "Version mismatch", code: "CONFLICT")
        XCTAssertEqual(conflict.code, "CONFLICT")
        XCTAssertEqual(conflict.errorDescription, "Version mismatch")

        XCTAssertTrue(APIError.unauthorized.isUnauthorized)
        XCTAssertEqual(APIError.validation(message: "Validation failed", errors: ["name": "Required"]).errorDescription, "Validation failed")
    }

    func testStarterLegalLinksRequirePrivacyAndTermsForSubscriptions() throws {
        let empty = StarterConfiguration(apiBaseURL: URL(string: "https://example.test/api/v1")!)
        XCTAssertEqual(empty.legalLinks, StarterLegalLinks())
        XCTAssertFalse(empty.legalLinks.hasSubscriptionDisclosureLinks)
        XCTAssertEqual(empty.legalLinks.missingSubscriptionLinks, ["privacyPolicyURL", "termsOfUseURL"])

        let privacyOnly = StarterLegalLinks(privacyPolicyURL: URL(string: "https://app.test/privacy")!)
        XCTAssertFalse(privacyOnly.hasSubscriptionDisclosureLinks)
        XCTAssertEqual(privacyOnly.missingSubscriptionLinks, ["termsOfUseURL"])

        let complete = StarterLegalLinks(
            privacyPolicyURL: URL(string: "https://app.test/privacy")!,
            termsOfUseURL: URL(string: "https://app.test/terms")!,
            supportURL: URL(string: "https://app.test/support")!
        )
        XCTAssertTrue(complete.hasSubscriptionDisclosureLinks)
        XCTAssertEqual(complete.missingSubscriptionLinks, [])
        XCTAssertEqual(
            StarterConfiguration(apiBaseURL: URL(string: "https://example.test/api/v1")!, legalLinks: complete).legalLinks,
            complete
        )
    }

    func testInMemorySecureStoreRoundTrip() throws {
        let store = InMemorySecureStore()
        let value = Data("value".utf8)
        try store.save(value, account: "token")
        XCTAssertEqual(try store.read(account: "token"), value)
        XCTAssertNil(try store.read(account: "missing"))
        try store.delete(account: "token")
        XCTAssertNil(try store.read(account: "token"))
    }

    @MainActor
    func testAPIClientRefreshesTokenOnceOn401AndRetries() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            MockURLProtocol.handler = nil
            session.invalidateAndCancel()
        }

        MockURLProtocol.handler = { request in
            let authorization = request.value(forHTTPHeaderField: "Authorization")
            if authorization == "Bearer new-token" {
                return (200, Data(#"{"id":"user-1"}"#.utf8))
            }
            return (401, Data(#"{"message":"Unauthorized"}"#.utf8))
        }

        let provider = FakeTokenProvider(token: "old-token")
        let client = APIClient(
            baseURL: URL(string: "https://example.test/api/v1")!,
            session: session,
            tokenProvider: provider
        )

        struct Me: Decodable, Sendable {
            let id: String
        }

        let me = try await client.send(APIRequest(method: "GET", path: "tenant/auth/me"), as: Me.self)
        XCTAssertEqual(me.id, "user-1")
        XCTAssertEqual(provider.refreshCount, 1)
        XCTAssertEqual(provider.token, "new-token")
    }

    func testLegalLinksRejectNonHTTPSURLs() {
        let insecure = StarterLegalLinks(
            privacyPolicyURL: URL(string: "http://app.test/privacy")!,
            termsOfUseURL: URL(string: "http://app.test/terms")!
        )
        XCTAssertFalse(insecure.hasSubscriptionDisclosureLinks)
        XCTAssertEqual(insecure.missingSubscriptionLinks, ["privacyPolicyURL", "termsOfUseURL"])

        let missingHost = StarterLegalLinks(
            privacyPolicyURL: URL(string: "https://app.test/privacy")!,
            termsOfUseURL: URL(string: "https://")
        )
        XCTAssertFalse(missingHost.hasSubscriptionDisclosureLinks)
        XCTAssertEqual(missingHost.missingSubscriptionLinks, ["termsOfUseURL"])

        let placeholder = StarterLegalLinks(
            privacyPolicyURL: URL(string: "https://example.com/ios-starter/privacy")!,
            termsOfUseURL: URL(string: "https://app.test/terms")!
        )
        XCTAssertFalse(placeholder.hasSubscriptionDisclosureLinks)
        XCTAssertEqual(placeholder.missingSubscriptionLinks, ["privacyPolicyURL"])
    }

    func testJSONValueIntValueRejectsFractionalNumbers() {
        XCTAssertEqual(JSONValue.number(3).intValue, 3)
        XCTAssertNil(JSONValue.number(1.5).intValue)
    }

    @MainActor
    func testAPIClientPreservesBaseQueryAndNormalizesValidationErrors() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            let dispose = session
            Task { dispose.invalidateAndCancel() }
        }

        let captured = URLBox()
        MockURLProtocol.handler = { request in
            captured.value = request.url?.absoluteString
            if request.url?.path.hasSuffix("/invalid") == true {
                return (422, Data(#"{"message":"Validation failed","errors":{"email":["invalid","taken"],"age":3}}"#.utf8))
            }
            return (200, Data("{}".utf8))
        }
        defer { MockURLProtocol.handler = nil }

        let client = APIClient(
            baseURL: URL(string: "https://example.test/api/v1?tenant=abc")!,
            session: session
        )

        _ = try await client.send(
            APIRequest(method: "GET", path: "ping", query: [URLQueryItem(name: "since", value: "1")]),
            as: EmptyResponse.self
        )
        let url = try XCTUnwrap(captured.value)
        XCTAssertTrue(url.contains("tenant=abc"), url)
        XCTAssertTrue(url.contains("since=1"), url)

        do {
            _ = try await client.send(APIRequest(method: "POST", path: "invalid"), as: EmptyResponse.self)
            XCTFail("Expected validation error")
        } catch let error as APIError {
            guard case .validation(let message, let errors) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(message, "Validation failed")
            XCTAssertEqual(errors["email"], "invalid, taken")
            XCTAssertEqual(errors["age"], "3")
        }
    }
}

private final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: String?

    var value: String? {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); defer { lock.unlock() }; _value = newValue }
    }
}

@MainActor
private final class FakeTokenProvider: AuthTokenProviding {
    var token: String
    var refreshCount = 0

    init(token: String) {
        self.token = token
    }

    func currentAccessToken() async -> String? {
        token
    }

    func refreshAccessToken() async throws -> String {
        refreshCount += 1
        token = "new-token"
        return token
    }
}

private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}