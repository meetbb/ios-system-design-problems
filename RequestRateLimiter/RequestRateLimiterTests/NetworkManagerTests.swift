//
//  NetworkManagerTests.swift
//  RequestRateLimiterTests
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Foundation
import Testing
@testable import RequestRateLimiter

// MARK: - Test doubles

/// A limiter that always gives the same answer, so NetworkManager can be tested on its own.
private struct FixedLimiter: RateLimiting {
    let result: RateLimitResult
    func evaluate(endpoint: String) async -> RateLimitResult { result }
}

/// Counts how many requests were really sent. An actor, because tests read it after async work.
private actor CallCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

/// A fake network: returns a chosen status code and headers, and never touches the internet.
private struct FakeHTTPClient: HTTPClient {
    var statusCode = 200
    var headers: [String: String] = [:]
    var body = Data("ok".utf8)
    let counter = CallCounter()
    
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        await counter.increment()
        let response = HTTPURLResponse(
            url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: headers
        )!
        return (body, response)
    }
}

// MARK: - Tests

@Suite("NetworkManager")
struct NetworkManagerTests {
    private let baseURL = URL(string: "https://api.example.com")!
    
    @Test("Allowed request is sent and returns the body")
    func allowedRequestIsSent() async throws {
        let client = FakeHTTPClient()
        let manager = NetworkManager(
            baseURL: baseURL, rateLimiter: FixedLimiter(result: .allowed(remaining: 4)), client: client
        )
        
        let data = try await manager.send(endpoint: "/login")
        
        #expect(data == Data("ok".utf8))
        #expect(await client.counter.count == 1)
    }
    
    @Test("Rejected request throws rateLimited and is never sent")
    func rejectedRequestIsNotSent() async {
        let client = FakeHTTPClient()
        let manager = NetworkManager(
            baseURL: baseURL, rateLimiter: FixedLimiter(result: .rejected(retryAfter: .seconds(12))), client: client
        )
        
        await #expect(throws: NetworkError.rateLimited(retryAfter: .seconds(12))) {
            try await manager.send(endpoint: "/login")
        }
        #expect(await client.counter.count == 0)
    }
    
    @Test("Server 429 is reported with its Retry-After value")
    func server429() async {
        let client = FakeHTTPClient(statusCode: 429, headers: ["Retry-After": "30"])
        let manager = NetworkManager(
            baseURL: baseURL, rateLimiter: FixedLimiter(result: .allowed(remaining: 4)), client: client
        )
        
        await #expect(throws: NetworkError.serverRateLimited(retryAfter: .seconds(30))) {
            try await manager.send(endpoint: "/login")
        }
    }
    
    @Test("Other error status codes are reported")
    func serverError() async {
        let client = FakeHTTPClient(statusCode: 500)
        let manager = NetworkManager(
            baseURL: baseURL, rateLimiter: FixedLimiter(result: .allowed(remaining: 4)), client: client
        )
        
        await #expect(throws: NetworkError.httpStatus(500)) {
            try await manager.send(endpoint: "/login")
        }
    }
    
    @Test("End to end: the real limiter blocks the sixth request before it is sent")
    func realLimiterEndToEnd() async throws {
        let client = FakeHTTPClient()
        let limiter = RateLimiter(
            defaultConfiguration: try RateLimitConfiguration(maxRequests: 5, timeWindow: .seconds(60))
        )
        let manager = NetworkManager(baseURL: baseURL, rateLimiter: limiter, client: client)
        
        for _ in 1...5 { _ = try await manager.send(endpoint: "/login") }
        await #expect(throws: NetworkError.self) {
            try await manager.send(endpoint: "/login")
        }
        #expect(await client.counter.count == 5)
    }
}
