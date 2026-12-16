//
//  RateLimitConfiguration.swift
//  RequestRateLimiter
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Foundation

nonisolated struct RateLimitConfiguration: Sendable, Equatable {
    let maxRequests: Int
    let timeWindow: Duration
    
    init(maxRequests: Int, timeWindow: Duration) throws(RateLimitConfigurationError) {
        guard maxRequests > 0 else { throw .invalidMaxRequests }
        guard timeWindow > .zero else { throw .invalidTimeWindow }
        self.maxRequests = maxRequests
        self.timeWindow = timeWindow
    }
}

nonisolated extension RateLimitConfiguration {
    init(maxRequests: Int, timeWindow: TimeInterval) throws(RateLimitConfigurationError) {
        guard timeWindow.isFinite, timeWindow > 0 else {
            throw .invalidTimeWindow
        }
        try self.init(maxRequests: maxRequests, timeWindow: .seconds(timeWindow))
    }
}

nonisolated enum RateLimitConfigurationError: Error, Equatable {
    case invalidMaxRequests
    case invalidTimeWindow
}
