//
//  RateLimitConfigurationTests.swift
//  RequestRateLimiterTests
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Testing
@testable import RequestRateLimiter

@Suite("RateLimitConfiguration")
struct RateLimitConfigurationTests {
    
    
    @Test("Valid configuration keeps its value")
    func validConfiguration() throws {
        let config = try RateLimitConfiguration(maxRequests: 5, timeWindow: .seconds(60))
        #expect(config.maxRequests == 5)
        #expect(config.timeWindow == .seconds(60))
    }
    
    @Test("Example with a plain number compiles and converts to Duration")
    func exampleWithPlainNumber() async throws {
        let config = try RateLimitConfiguration(maxRequests: 5, timeWindow: .seconds(60))
        #expect(config.timeWindow == .seconds(60))
    }
    
    @Test("Smallest valid values are accepted")
    func smallestValidValues() throws {
        let config = try RateLimitConfiguration(maxRequests: 1, timeWindow: 0.001)
        #expect(config.maxRequests == 1)
    }
    
    @Test("Invalid maxRequests is rejected", arguments: [0, -1, Int.min])
    func invalidMaxRequests(maxRequests: Int) {
        #expect(throws: RateLimitConfigurationError.invalidMaxRequests, performing: {
            try RateLimitConfiguration(maxRequests: maxRequests, timeWindow: .seconds(60))
        })
    }
    
    @Test("Invalid Duration window is rejected", arguments: [Duration.zero, .seconds(-5)])
    func invalidDurationWindow(window: Duration) {
        #expect(throws: RateLimitConfigurationError.invalidTimeWindow, performing: {
            try RateLimitConfiguration(maxRequests: 5, timeWindow: window)
        })
    }
    
    @Test("Invalid Double window is rejected without crashing", arguments: [0.0, -1.0, .infinity, .nan])
    func invalidDoubleWindow(window: Double) {
        #expect(throws: RateLimitConfigurationError.invalidTimeWindow, performing: {
            try RateLimitConfiguration(maxRequests: 5, timeWindow: window)
        })
    }
}
