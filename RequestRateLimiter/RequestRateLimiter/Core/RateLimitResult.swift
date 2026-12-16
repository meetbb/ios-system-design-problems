//
//  RateLimitResult.swift
//  RequestRateLimiter
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Foundation

nonisolated enum RateLimitResult: Sendable, Equatable {
    case allowed(remaining: Int)
    case rejected(retryAfter: Duration)
}

nonisolated extension RateLimitResult {
    var isAllowed: Bool {
        if case .allowed = self {
            return true
        } else { return false }
    }
}
