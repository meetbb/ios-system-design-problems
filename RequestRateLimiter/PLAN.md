# Request Rate Limiter: Implementation Plan

## Checkpoint 0: Two project settings to know first

1. **The project makes everything run on the main thread by default.** The setting `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` treats every type you write as main-actor code unless you say otherwise.
   - **Problem:** `RateLimitConfiguration` and `RateLimitResult` will be passed into and out of your `actor`, but they'll be tied to the main actor.
   - **Hint:** mark these model types `nonisolated` and make them `Sendable`. Do the same for `NetworkManager` so network work doesn't run on the main thread.
   - **Interview value:** being able to explain this setting shows you understand current Swift.
2. **Where files go.** Xcode automatically picks up any folder you create inside `RequestRateLimiter/RequestRateLimiter/`, such as `Core/` and `Networking/`, so you don't add them by hand. Tests go in the existing `RequestRateLimiterTests/` folder, not in the app folder as the README's structure suggests. That folder already belongs to the test target.
3. **Optional:** the project uses `SWIFT_VERSION = 5.0`. Switching to Swift 6 language mode makes the compiler check thread safety strictly. That's a good way to show the design really is safe.

**✅ Check:** the project still builds after you create the folders.

---

## Checkpoint 1: `RateLimitConfiguration`

- **"Rejected during initialization"** → use a **`throws` init with an error enum**, such as `invalidMaxRequests` or `invalidTimeWindow`. Avoid a failable init (`init?`). Be ready to say why: the error tells the caller what was wrong, while `nil` doesn't.
- **What to validate:** `maxRequests > 0`, and a time window that is greater than 0 and finite.
- **Hint:** consider storing the window as Swift's `Duration` type (`.seconds(60)`) instead of `TimeInterval`. It fits better with the clock in Checkpoint 3.
- Make it `Sendable`, `Equatable` and `nonisolated`.

**✅ Check:** you can name every invalid input: 0, negative values, and for the window also infinity and NaN.

---

## Checkpoint 2: `RateLimitResult`

- An enum with **data attached to each case**, not a `Bool`:
  - `allowed`, optionally with `remaining` requests
  - `rejected(retryAfter:)`
- **What `retryAfter` means:** the time until the *oldest* recorded timestamp leaves the window, which is `oldest + window - now`. That's what makes the result useful to the caller.
- Make it `Equatable` so tests can compare results directly.

**✅ Check:** you can explain why `retryAfter` comes from the *oldest* timestamp.

---

## Checkpoint 3: `RateLimiter` (the main part)

### Data structure
- Store a dictionary from **endpoint key → list of timestamps for allowed requests** (this approach is called a "sliding log").
- **Endpoint key:** a `String` works, but a `Hashable` `Endpoint` type is cleaner.
- **Per-endpoint limits:** a default configuration plus an optional dictionary of per-endpoint overrides covers requirements 3 and 4.

### Algorithm for one `evaluate(endpoint)` call
1. `now` = current time from the clock.
2. Remove timestamps where `timestamp <= now - window`. **Decide whether the boundary is `<` or `<=`**, write it down, and test it. Interviewers like to ask about this.
3. If `count < maxRequests`, record `now` and return allowed. Otherwise return rejected with `retryAfter`.
4. **Rejected attempts are not recorded.** Be ready to explain why: recording them would let a client that keeps retrying lock itself out forever.

### ⚠️ The most important hint: actor reentrancy
- An `actor` only protects you **between `await` points**.
- If `evaluate` contains *any* `await` between "check the count" and "record the timestamp", two tasks can both pass the check. Then the "10 simultaneous → exactly 5" test will fail now and then, not every time.
- **Keep the check-and-record step synchronous inside the actor.**

### Clock (this also answers follow-up Q7)
- **Don't use `Date()`.** It follows the wall clock, which jumps when the user changes the time or the network syncs it.
- Use a **steady clock that only moves forward**. Swift's `ContinuousClock` keeps counting while the device sleeps, which matches how a server measures time. `SuspendingClock` pauses during sleep.
- **Inject the clock** into the limiter, either as a generic `Clock` parameter or a closure that returns the current time. Tests can then use a manual clock you advance yourself, so the "after expiry" test needs **no `sleep`**.

### Memory (this also answers follow-up Q3)
- Because rejected requests aren't recorded, each endpoint stores **at most `maxRequests` timestamps**, so memory is bounded per endpoint.
- Removing old entries from the front of an `Array` costs O(n) per removal. Timestamps are sorted, so better options are:
  - find where to cut, then remove everything before it in one step, or
  - a **fixed-size circular buffer** of capacity `maxRequests`, which makes each operation O(1).
- **Delete an endpoint's key once its list is empty**, so a long-running app with many endpoints doesn't keep growing.

**✅ Check:** you can say the time cost (O(k) removal per call, or O(1) amortized with a circular buffer) and the memory (O(E × maxRequests) for E endpoints).

---

## Checkpoint 4: `NetworkManager`

- **Depend on protocols:**
  - a `RateLimiting` protocol, so tests can pass in a fake limiter
  - a protocol over `URLSession`, or `URLProtocol`, so tests don't need the network
- **Flow:** `await limiter.evaluate(endpoint)` → if rejected, throw `NetworkError.rateLimited(retryAfter:)` → if allowed, make the request.
- **Never wait on the network inside the actor.** Get permission first, then do the network call outside it.
- **Know this trade-off:** permission is used up even if the request fails afterwards. That's fine, because the server counts requests it *receives*, not ones that succeed.
- **Bonus:** if the server still returns HTTP 429 (Too Many Requests), read its `Retry-After` header and feed that back to the limiter. This shows you know the client-side limit is only a best effort.

**✅ Check:** `NetworkManager` is not an actor and holds no shared mutable state. Be ready to explain why it doesn't need to be an actor.

---

## Checkpoint 5: Tests (one test per acceptance criterion)

The test target already uses Swift Testing (`import Testing`, `#expect`).

| Scenario | Hint |
|---|---|
| First 5 allowed / 6th rejected | One loop, then one assertion on the 6th result |
| After expiry | Manual clock: advance by the window plus a little, then expect allowed. No `sleep` |
| Boundary | Advance by *exactly* the window, then check against your `<` or `<=` decision |
| Different endpoint | Use up endpoint A's limit, then expect B allowed |
| 10 simultaneous → exactly 5 | `withTaskGroup`, collect results, count allowed == 5 and rejected == 5. **Run it repeatedly** (Xcode can repeat a test, e.g. 100 times) to catch reentrancy bugs |
| Invalid config | `#expect(throws:)` with the specific error case |
| `retryAfter` value | Check it equals `oldest + window - now` |

**✅ Check:** every row in the README's acceptance table has a test, and the whole suite runs in well under a second because nothing sleeps.

---

## Checkpoint 6: Small demo UI (keep it last and minimal)

- Two or three buttons, one per endpoint, plus a list of results showing "allowed", or "rejected, retry in Xs".
- A "fire 10 at once" button is a good live demonstration of the concurrency guarantee.
- Don't spend interview time on styling.

---

## Short answers to the follow-up questions

1. **Actor vs serial DispatchQueue:** the compiler checks thread safety, there are no callbacks, and it fits naturally with async/await. A serial queue works too but isn't checked by the compiler. Mention actor reentrancy as the catch.
2. **Complexity:** see the ✅ in Checkpoint 3.
3. **Memory growth:** removing old entries on every call, storage capped at `maxRequests` per endpoint, deleting empty keys, and an optional periodic sweep.
4. **Persistence:** a steady clock's timestamps mean nothing after the app restarts. Persist wall-clock times instead, such as remaining budget plus a reset time, and accept that the wall clock can be changed. Store it with UserDefaults or a file. Keep it simple, or decide that resetting on launch is acceptable.
5. **Multiple devices:** this can't be solved on the device. Share limits through the server (per-account limits, Redis-based sliding window, `Retry-After` / `X-RateLimit-*` headers), with the client following what the server tells it.
6. **Token bucket:** store `tokens` and `lastRefill` per endpoint instead of a timestamp list, and refill lazily on each call. That's O(1) time and space, and allows short bursts. A protocol for the algorithm lets you swap implementations.
7. **Clock changes:** the steady clock you injected handles this. Explain why `Date()` would break.
