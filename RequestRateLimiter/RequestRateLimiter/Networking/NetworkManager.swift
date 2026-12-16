//
//  NetworkManager.swift
//  RequestRateLimiter
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Foundation

// MARK: - Rate limiting abstraction

/// What `NetworkManager` needs from a rate limiter.
/// Depending on a protocol (not `RateLimiter` directly) lets tests pass in a fake limiter,
/// and lets you swap the algorithm later (e.g. a token bucket) without touching `NetworkManager`.
/// `nonisolated` so it isn't tied to the main actor by the project default.
nonisolated protocol RateLimiting: Sendable {
    func evaluate(endpoint: String) async -> RateLimitResult
}

/// The real limiter satisfies the protocol. A default argument (`at: = .now`) doesn't count
/// as matching a protocol requirement, so this small wrapper is needed.
extension RateLimiter: RateLimiting {
    func evaluate(endpoint: String) -> RateLimitResult {
        evaluate(endpoint: endpoint, at: .now)
    }
}

// MARK: - HTTP abstraction

/// What `NetworkManager` needs to perform a request. Tests pass a fake client,
/// so they never touch the real network.
nonisolated protocol HTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

/// `URLSession`'s own method has an extra `delegate:` parameter with a default value,
/// which doesn't count as matching the protocol, so this wrapper forwards to it.
nonisolated extension URLSession: HTTPClient {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request, delegate: nil)
    }
}

// MARK: - Errors

/// Errors a caller of `NetworkManager` can receive.
nonisolated enum NetworkError: Error, Equatable {
    /// Blocked on the device by our own rate limiter; the request was never sent.
    /// Here a rejection becomes an error, because from the caller's point of view the request failed.
    case rateLimited(retryAfter: Duration)
    /// The server itself answered 429 (Too Many Requests). Our client-side limit is only a best effort:
    /// other devices, or limits we don't know about, can still trigger the server's limit.
    /// `retryAfter` comes from the server's `Retry-After` header, if it sent one.
    case serverRateLimited(retryAfter: Duration?)
    /// The response wasn't an HTTP response.
    case invalidResponse
    /// Any other non-2xx status code.
    case httpStatus(Int)
}

// MARK: - NetworkManager

/// Sends requests, asking the rate limiter for permission first.
///
/// Flow: View → NetworkManager → RateLimiter → allowed: send the request / rejected: throw `.rateLimited`.
///
/// A `struct`, not an actor: it holds no changing state (all `let`s), so there's nothing to protect.
/// The only shared, changing state lives in the `RateLimiter` actor.
nonisolated struct NetworkManager: Sendable {
    private let baseURL: URL
    private let rateLimiter: any RateLimiting
    private let client: any HTTPClient

    /// `client` defaults to the real `URLSession.shared`; tests pass a fake.
    init(baseURL: URL, rateLimiter: any RateLimiting, client: any HTTPClient = URLSession.shared) {
        self.baseURL = baseURL
        self.rateLimiter = rateLimiter
        self.client = client
    }

    /// Requests `endpoint` (a path such as "/login") and returns the response body.
    ///
    /// `@concurrent` runs this function off the main thread, even when a SwiftUI view calls it.
    /// (With this project's "approachable concurrency" setting, an `async` function would otherwise
    /// run on the caller's actor, i.e. the main actor.)
    @concurrent
    func send(endpoint: String) async throws -> Data {
        // 1. Ask permission. The `await` here is only for entering the limiter actor.
        //    The network call happens AFTER this returns, outside the actor:
        //    never wait on the network inside the actor, or every other caller would be stuck waiting too.
        let decision = await rateLimiter.evaluate(endpoint: endpoint)

        // 2. Rejected → turn it into an error the caller can handle (e.g. show "try again in 12 s").
        if case .rejected(let retryAfter) = decision {
            throw NetworkError.rateLimited(retryAfter: retryAfter)
        }

        // 3. Allowed → send the request.
        //    Trade-off: permission is used up even if the request then fails. That's fine,
        //    because the server counts requests it RECEIVES, not ones that succeed.
        let request = URLRequest(url: baseURL.appending(path: endpoint))
        let (data, response) = try await client.data(for: request)

        // 4. Check the response.
        guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
        switch http.statusCode {
        case 200..<300:
            return data
        case 429:
            // `Retry-After` is usually a number of seconds. (It can also be a date; not handled here.)
            let seconds = http.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }
            throw NetworkError.serverRateLimited(retryAfter: seconds.map { .seconds($0) })
        default:
            throw NetworkError.httpStatus(http.statusCode)
        }
    }
}
