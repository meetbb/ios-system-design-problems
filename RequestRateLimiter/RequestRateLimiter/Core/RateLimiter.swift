//
//  RateLimiter.swift
//  RequestRateLimiter
//
//  Created by Meet Brahmbhatt on 16/12/26.
//

import Foundation

/// Decides whether a request to an endpoint may go ahead, using a rolling ("sliding log") window.
///
/// For each endpoint it keeps the times of ALLOWED requests, oldest first. A request is allowed
/// if fewer than `maxRequests` of those times fall within the last `timeWindow`.
///
/// Why an `actor`? It guarantees only one caller at a time touches `timestamps`,
/// and the compiler enforces that. (A serial DispatchQueue would work too, but isn't compiler-checked.)
/// No `nonisolated` here: an actor provides its own isolation, so the project's main-actor default doesn't apply.
///
/// Cost: O(maxRequests) at worst per call (searching and trimming the front of the list).
/// Memory: at most `maxRequests` timestamps per endpoint, because rejected requests are never recorded.
actor RateLimiter {
    /// The limit used by any endpoint without its own setting.
    private let defaultConfiguration: RateLimitConfiguration
    /// Per-endpoint limits, e.g. `["/search": 1 per 60 s]`. Each endpoint is limited independently.
    private let overrides: [String: RateLimitConfiguration]
    /// For each endpoint, the times of allowed requests, oldest first.
    /// `var`: this is the limiter's changing state. It always starts empty, so callers don't pass it in.
    /// `ContinuousClock`, not `Date`: it keeps moving forward even if the user changes the device's time.
    private var timestamps: [String: [ContinuousClock.Instant]] = [:]

    /// Doesn't throw: every `RateLimitConfiguration` was already validated when it was created,
    /// so the limiter can't receive a bad one. Validation happens once, when the configuration is built.
    /// `overrides` defaults to `[:]`, so `RateLimiter(defaultConfiguration: config)` works on its own.
    init(defaultConfiguration: RateLimitConfiguration,
         overrides: [String: RateLimitConfiguration] = [:]) {
        self.defaultConfiguration = defaultConfiguration
        self.overrides = overrides
    }

    /// Decides whether one request to `endpoint` may go ahead, and records it if so.
    ///
    /// Deliberately NOT `async`. Inside an actor, a function without `async` can't be paused partway
    /// through, so "check for room" and "record the request" run as one uninterrupted step.
    /// If an `await` were added in here, two tasks could both pass the room check, and
    /// "10 at once with a limit of 5" would sometimes allow more than 5.
    /// (Callers outside the actor still write `await limiter.evaluate(...)`: that `await` is for entering the actor.)
    ///
    /// `at now:` lets tests pass exact times (`start`, `start + .seconds(61)`, ...), so nothing needs to sleep.
    /// Real code leaves it out and gets the current time. Times must only move forward; ContinuousClock guarantees that.
    func evaluate(endpoint: String, at now: ContinuousClock.Instant = .now) -> RateLimitResult {
        let config = configuration(for: endpoint)
        // A working COPY of this endpoint's list (Swift arrays are values),
        // or an empty list the first time an endpoint is seen.
        var log = timestamps[endpoint, default: []]

        // The cutoff: anything at or before this moment no longer counts.
        // With a 60 s window at 12:01:00, the cutoff is 12:00:00.
        let windowStart = now - config.timeWindow

        // Drop timestamps that have left the window. The list is in time order,
        // so expired entries are all at the front: find the first one still inside
        // the window and remove everything before it. If none are inside, empty the list.
        // `>` keeps entries AFTER the cutoff, i.e. an entry exactly one window old has expired.
        // That makes `retryAfter` exact: waiting exactly that long works.
        if let firstValid = log.firstIndex(where: { $0 > windowStart }) {
            log.removeFirst(firstValid)
        } else {
            log.removeAll()
        }

        if log.count < config.maxRequests {
            // There's room: record now, save the list, and say how much room is left
            // (counted AFTER appending, so the last allowed request reports 0).
            log.append(now)
            timestamps[endpoint] = log // Save the copy back, or the limiter forgets this request.
            return .allowed(remaining: config.maxRequests - log.count)
        } else {
            // No room. The rejected request is NOT recorded; otherwise a client that keeps
            // retrying would lock itself out forever.
            timestamps[endpoint] = log // Still save: the list may have been trimmed above.
            // The oldest entry is the next to expire, at `log[0] + window`; subtracting now gives the wait.
            // `log[0]` can't be missing here, because the list is full (and maxRequests is at least 1).
            let retryAfter = (log[0] + config.timeWindow) - now
            return .rejected(retryAfter: retryAfter)
        }
    }

    /// The endpoint's own limit if it has one, otherwise the default.
    private func configuration(for endpoint: String) -> RateLimitConfiguration {
        overrides[endpoint] ?? defaultConfiguration
    }
}
