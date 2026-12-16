//
//  RateLimitConfiguration.swift
//  RequestRateLimiter
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Foundation // Needed for `TimeInterval` in the convenience init. `Duration` is in the standard library.

/// How many requests an endpoint may make within a rolling time window.
///
/// Example: `RateLimitConfiguration(maxRequests: 5, timeWindow: 60)` means
/// at most 5 allowed requests in any 60-second period.
///
/// - `nonisolated`: this project makes every type main-actor by default. Without this keyword the
///   struct would be tied to the main thread, and Swift 6 would complain when the `RateLimiter` actor uses it.
/// - `Sendable`: it is safe to pass into and out of the actor.
/// - `Equatable`: tests and per-endpoint overrides can compare configurations.
nonisolated struct RateLimitConfiguration: Sendable, Equatable {
    // `let`, not `var`: once created, a configuration can't be changed,
    // so the validation in `init` can never be bypassed. Every configuration that exists is valid.
    let maxRequests: Int
    let timeWindow: Duration

    /// Main initializer. It lives inside the struct body (not in an extension) on purpose:
    /// writing our own init here stops Swift from generating its memberwise init,
    /// which would skip validation and allow `maxRequests: 0`.
    ///
    /// `throws(RateLimitConfigurationError)` is Swift 6 "typed throws": callers know the exact
    /// error type, which is also why `throw .invalidMaxRequests` needs no type name.
    ///
    /// Why throw instead of `init?` or `precondition`?
    /// - `init?` returns `nil` and doesn't say *what* was wrong; an error does.
    /// - `precondition` crashes the app; if limits ever come from a server, a bad value should be recoverable.
    init(maxRequests: Int, timeWindow: Duration) throws(RateLimitConfigurationError) {
        // Read each guard as "make sure ___, otherwise throw". The condition describes a VALID value.
        // At least 1 request per window. 0 would reject everything forever.
        guard maxRequests > 0 else { throw .invalidMaxRequests }
        // Durations compare directly with each other, so there's no need to unpack units.
        // `Duration` stores whole numbers internally, so it can never be infinity or NaN:
        // zero and negative are the only invalid values.
        guard timeWindow > .zero else { throw .invalidTimeWindow }

        // Validate first, then build.
        self.maxRequests = maxRequests
        self.timeWindow = timeWindow
    }
}

// The extension must also be `nonisolated`: extensions do NOT inherit it from the struct.
// Without it, this init would be main-actor only and couldn't be called from inside an actor.
nonisolated extension RateLimitConfiguration {
    /// Convenience init so the README's `timeWindow: 60` compiles.
    /// `60` can be a `Double` (`TimeInterval`) but not a `Duration`, so Swift picks this init for plain numbers.
    /// Idea: accept `Double` for convenience, store `Duration` internally, check at the boundary.
    init(maxRequests: Int, timeWindow: TimeInterval) throws(RateLimitConfigurationError) {
        // Check BEFORE converting: `.seconds(_:)` crashes on infinity or NaN instead of throwing.
        // `isFinite` rules out infinity and NaN; `> 0` rules out zero and negatives.
        // (NaN would also fail `> 0`, because every comparison with NaN is false.)
        guard timeWindow.isFinite, timeWindow > 0 else {
            throw .invalidTimeWindow
        }
        // Hand off to the main init. `maxRequests` is passed through, not re-checked,
        // so that rule lives in one place only.
        // A struct init that calls `self.init(...)` must not also assign properties itself.
        try self.init(maxRequests: maxRequests, timeWindow: .seconds(timeWindow))
    }
}

/// Why a configuration was rejected.
/// Named "Configuration" error to avoid confusion with "this request was rate-limited",
/// which is `NetworkError.rateLimited` in the networking layer.
/// `Equatable` lets tests check for the exact case, not just "some error was thrown".
nonisolated enum RateLimitConfigurationError: Error, Equatable {
    case invalidMaxRequests
    case invalidTimeWindow
}
