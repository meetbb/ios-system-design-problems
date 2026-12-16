//
//  RateLimiterTests.swift
//  RequestRateLimiterTests
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Testing
@testable import RequestRateLimiter

@Suite("RateLimiter")
struct RateLimiterTests {
    
    private func makeLimiter(overrides: [String: RateLimitConfiguration] = [:]) throws -> RateLimiter {
        RateLimiter(defaultConfiguration: try RateLimitConfiguration(maxRequests: 5, timeWindow: .seconds(60)), overrides: overrides)
    }
    
    @Test("First five requests are allowed, counting down remaining")
    func firstFiveAllowed() async throws {
        let limiter = try makeLimiter()
        let start = ContinuousClock.now
        
        var results: [RateLimitResult] = []
        for _ in 1...5 {
            results.append(await limiter.evaluate(endpoint: "/login", at: start))
        }
        
        #expect(results == [
            .allowed(remaining: 4), .allowed(remaining: 3), .allowed(remaining: 2),
            .allowed(remaining: 1), .allowed(remaining: 0)
        ])
    }
    
    @Test("Sixth request immediately is rejected with the full window to wait")
    func sixthRejected() async throws {
        let limiter = try makeLimiter()
        let start = ContinuousClock.now
        for _ in 1...5 {
            _ = await limiter.evaluate(endpoint: "/login", at: start)
        }
        
        let sixth = await limiter.evaluate(endpoint: "/login", at: start)
        
        #expect(sixth == .rejected(retryAfter: .seconds(60)))
    }
    
    @Test("Sixth request allowed after the old timestamp expires")
    func allowedAfterExpiry() async throws {
        let limiter = try makeLimiter()
        let start = ContinuousClock.now
        for _ in 1...5 {
            _ = await limiter.evaluate(endpoint: "/login", at: start)
        }
        
        let later = await limiter.evaluate(endpoint: "/login", at: start + .seconds(61))
        
        #expect(later.isAllowed)
    }
    
    @Test("Boundary: a timestamp exactly one window old has expired")
    func exactBoundaryIsAllowed() async throws {
        let limiter = try makeLimiter()
        let start = ContinuousClock.now
        for _ in 1...5 { _ = await limiter.evaluate(endpoint: "/login", at: start) }
        
        #expect(await limiter.evaluate(endpoint: "/login", at: start + .seconds(59)) == .rejected(retryAfter: .seconds(1)))
        #expect(await limiter.evaluate(endpoint: "/login", at: start + .seconds(60)).isAllowed)
    }
    
    @Test("Rolling window: only the oldest request expires, not the whole window")
    func rollingNotFixedWindow() async throws {
        let limiter = RateLimiter(
            defaultConfiguration: try RateLimitConfiguration(maxRequests: 2, timeWindow: .seconds(60))
        )
        let start = ContinuousClock.now
        _ = await limiter.evaluate(endpoint: "/feed", at: start)                   // t = 0
        _ = await limiter.evaluate(endpoint: "/feed", at: start + .seconds(30))    // t = 30
        
        // t = 60: the request at 0 has expired, the one at 30 still counts → 1 slot free.
        #expect(await limiter.evaluate(endpoint: "/feed", at: start + .seconds(60)) == .allowed(remaining: 0))
        // t = 61: full again (30 and 60). The request at 30 frees up at 90 → wait 29 s.
        // A fixed-window counter would have reset everything at t = 60 instead.
        #expect(await limiter.evaluate(endpoint: "/feed", at: start + .seconds(61)) == .rejected(retryAfter: .seconds(29)))
    }
    
    @Test("Different endpoint has an independent limit")
    func differentEndpointIndependent() async throws {
        let limiter = try makeLimiter()
        let start = ContinuousClock.now
        for _ in 1...5 { _ = await limiter.evaluate(endpoint: "/login", at: start) }
        
        #expect(await limiter.evaluate(endpoint: "/login", at: start).isAllowed == false)
        #expect(await limiter.evaluate(endpoint: "/profile", at: start) == .allowed(remaining: 4))
    }
    
    @Test("Endpoint override uses its own limit")
    func overrideUsesOwnLimit() async throws {
        let limiter = try makeLimiter(overrides: [
            "/search": try RateLimitConfiguration(maxRequests: 1, timeWindow: .seconds(10)),
        ])
        let start = ContinuousClock.now
        
        #expect(await limiter.evaluate(endpoint: "/search", at: start) == .allowed(remaining: 0))
        #expect(await limiter.evaluate(endpoint: "/search", at: start) == .rejected(retryAfter: .seconds(10)))
        #expect(await limiter.evaluate(endpoint: "/login", at: start) == .allowed(remaining: 4))
    }
    
    /// Runs 100 times (`arguments: 1...100`) because a concurrency bug may only show up occasionally.
    @Test("Ten simultaneous requests with limit five: exactly five allowed", arguments: 1...100)
    func tenSimultaneousExactlyFive(run: Int) async throws {
        let limiter = try makeLimiter()
        
        let allowedCount = await withTaskGroup(of: Bool.self) { group in
            for _ in 1...10 {
                group.addTask { await limiter.evaluate(endpoint: "/feed").isAllowed }
            }
            var count = 0
            for await allowed in group where allowed { count += 1 }
            return count
        }
        
        #expect(allowedCount == 5)
    }
}
