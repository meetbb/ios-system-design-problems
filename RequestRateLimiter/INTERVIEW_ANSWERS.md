# Request Rate Limiter: Follow-up Interview Answers

Answers to the follow-up questions in [README.md](README.md), section 6, based on the implementation in this project:

- `RateLimitConfiguration`, `RateLimitResult` and `RateLimiter` in `RequestRateLimiter/Core/`
- `NetworkManager` in `RequestRateLimiter/Networking/`

Each answer starts with a **short version** (what to say first, in about 30 seconds), followed by details to use if the interviewer digs deeper.

Notation used below: **m** = `maxRequests`, **E** = number of endpoints.

---

## 1. Why did you choose an actor instead of a serial DispatchQueue?

**Short version:** Both make access one-at-a-time, but an actor is checked by the compiler and fits async/await. With a queue, safety depends on me remembering to always go through the queue. With an actor, the compiler refuses code that touches `timestamps` from outside.

**Details:**
- **Compiler-checked safety.** In Swift 6, accessing actor state from outside without `await` is a compile error, and values crossing into the actor must be `Sendable`. A queue protects data only by convention: one forgotten `queue.sync` is a data race the compiler never reports.
- **No blocked threads.** `queue.sync` blocks the calling thread while it waits. Calling it from the main thread can freeze the UI, and calling it from the queue itself deadlocks. An actor *suspends* the caller instead (`await`), so the thread is free to do other work.
- **Fits the rest of the code.** `NetworkManager` is already `async`. A queue would mean either `sync` (blocking) or `async` with a completion handler, mixing two concurrency styles.
- **The catch: reentrancy.** An actor only guarantees one-at-a-time *between* `await`s. If `evaluate` had an `await` between "check for room" and "record the request", two callers could both pass the check. That's why `evaluate` is deliberately **not `async`**: the check and the record run as one uninterrupted step. The test that fires 10 requests at once with a limit of 5, run 100 times, proves it.
- **When I'd choose something else:** if the API had to be synchronous (no `await` at the call site), I'd use a `Mutex` (Swift's Synchronization module) or a lock around the dictionary. For a critical section this tiny, that's also fast. An actor is the better fit here because every caller is already async.

---

## 2. What is the time and space complexity of your implementation?

**Short version:** O(m) time per request in the worst case, and O(E × m) space. Since m is a small, fixed limit (5 in the README), each request is effectively constant time.

**Details (per `evaluate` call):**

| Step | Cost |
|---|---|
| Look up configuration and timestamp list (dictionary) | O(1) average |
| Find first timestamp still in the window (`firstIndex`) | O(m) worst case; scans only the expired entries plus one |
| Remove expired entries from the front (`removeFirst(k)`) | O(m): an `Array` shifts the remaining elements forward |
| Check count and append | O(1) amortized |
| Save the list back | O(1) |

- **Space:** O(m) per endpoint, so O(E × m) in total. A list can never hold more than m entries, because a request is only recorded when there's room, and rejected requests are never recorded.
- **A subtlety worth mentioning (copy-on-write):** `var log = timestamps[endpoint, default: []]` makes a copy that shares storage with the dictionary. The first change to `log` then copies the whole array, which is O(m). It doesn't change the big-O here, but it can be avoided by removing the list from the dictionary before changing it, or by changing it in place through the dictionary.

**How to improve it if asked:**
- **Binary search** for the cutoff: the list is sorted by time, so finding the first valid entry becomes O(log m).
- **Ring buffer** (fixed-capacity circular array of size m) with a head index: removing from the front just moves the index, which is O(1), and no elements shift. Each timestamp is added once and removed once, so the total work averages out to **O(1) per request**.
- **Token bucket** (question 6) needs only two numbers per endpoint, so it's O(1) time and O(1) space per endpoint.

---

## 3. How would you prevent memory growth from expired timestamps?

**Short version:** Each endpoint's list is already capped at m entries, because expired entries are trimmed on every call and rejected requests are never stored. The only thing that can still grow is the *number of endpoints*, and a periodic sweep plus normalized endpoint keys fixes that.

**Details:**
- **Already handled per endpoint:**
  - Expired timestamps are removed every time that endpoint is checked.
  - Rejected requests aren't stored, so a client that retries in a loop can't make the list grow.
  - So one endpoint holds at most m timestamps.
- **What can still grow:**
  - **Endpoints that are never called again** keep up to m stale timestamps forever, because trimming only happens when that endpoint is checked.
  - **Dynamic keys:** if the key includes IDs (`/users/123`, `/users/124`, …), the dictionary grows without limit.
- **Fixes:**
  - **Normalize keys** to route templates (`/users/{id}`), or to a fixed `Endpoint` enum, so the number of keys is bounded by the API's design.
  - **Add a sweep function**, such as `purgeExpired(at:)`, that trims every list and **removes keys whose list is now empty**. Call it on a timer, every N requests, or when the app gets a memory warning or goes to the background.
  - **Optional hard cap:** limit the number of tracked endpoints and evict the least-recently-used one (an LRU cache).
- **Why removing a key is safe:** an empty list and a missing key behave identically. `timestamps[endpoint, default: []]` treats a missing key as an empty list.

---

## 4. How would you persist rate-limit state across application launches?

**Short version:** `ContinuousClock` instants only mean something within one boot of the device, so I'd convert them to wall-clock `Date`s when saving and back when loading, dropping anything expired or impossible. But first I'd ask whether persistence is needed at all, because the server is the real authority.

**Details:**
- **Do we need it?** If the app is killed and relaunched, the worst case is that a few extra requests reach the server, which then answers 429 (already handled by `NetworkError.serverRateLimited`). Persistence matters when hitting the server limit is costly: a long ban, money (paid APIs), or limits on OTP/SMS sends.
- **The clock problem:** `ContinuousClock.Instant` counts from device boot, isn't `Codable`, and restarts after a reboot. A saved instant is meaningless in a later launch.
- **Saving:**
  - For each timestamp: `date = Date.now - (ContinuousClock.now - instant)`.
  - Store `[endpoint: [Date]]` as JSON in a file in Application Support, or in `UserDefaults`, since the data is tiny.
  - Save when the app moves to the background (`scenePhase`), and optionally after changes, batched so the disk isn't written on every request.
- **Loading (at launch, before the first request):**
  - Convert back: `instant = ContinuousClock.now - (Date.now - date)`.
  - **Drop** entries older than the window, and **ignore entries in the future**: that means the wall clock was moved back, so don't trust them.
- **Limitations to say out loud:**
  - The restored state relies on the wall clock, so a user who changes the device time can get around it.
  - Deleting the app wipes it, unless it's stored in the Keychain, which survives reinstalls.
  - This is fine, because a client-side limiter is a courtesy to the server, not a security boundary.
- **Alternative:** store only a summary per endpoint (for example "blocked until <date>"), which is smaller and simpler, at the cost of precision.

---

## 5. How would you coordinate rate limits across multiple devices?

**Short version:** A device can't know what other devices are doing, so the server must enforce the shared limit. The client's job is to respect what the server tells it: the 429 status, the `Retry-After` header and the rate-limit headers.

**Details:**
- **Server side (the real limit):**
  - Limit per user or API key at the API gateway or backend, with the counters in a shared, fast store such as **Redis**.
  - Redis can do exactly this algorithm: a sorted set per user/endpoint, where each request adds a timestamp, old ones are removed by score, and the set is counted. Run those steps as one atomic operation (a Lua script or a transaction) so two servers can't both let a request through. That's the same reason `evaluate` isn't `async` here.
  - At scale, a **sliding window counter** (two counters, weighted) or a **token bucket** uses less memory than storing every timestamp.
- **Client side (cooperating):**
  - On **429**, wait for `Retry-After`, then retry with **exponential backoff plus random jitter**, so that many devices don't all retry at the same moment.
  - **Sync the local limiter from response headers** such as `RateLimit-Remaining` / `RateLimit-Reset` (or the common `X-RateLimit-*` versions). If the server says 0 remaining, block locally until the reset time. That stops requests being sent that are bound to fail.
  - Keep the local limiter as a first line of defence: it catches bugs like a retry loop, saves battery and data, and reduces load, but it isn't the final word.
- **Possible but usually not worth it:** the server hands each device a share of the quota (for example, 2 of the user's 10 per minute). This guarantees no device goes over, but wastes quota on idle devices and adds a lot of complexity.

---

## 6. How would you modify this design to support token bucket?

**Short version:** Replace the timestamp list with two numbers per endpoint: the current token count and the last refill time. Refill based on elapsed time, then spend one token per request. Thanks to the `RateLimiting` protocol, `NetworkManager` doesn't change at all.

**The algorithm (per endpoint):**
- **State:** `tokens: Double`, starting full at `capacity`, and `lastRefill: ContinuousClock.Instant`.
- **Settings:**
  - `capacity = maxRequests`: the largest burst allowed.
  - `refillRate = maxRequests / timeWindow`: for 5 per 60 s, one token every 12 s.
- **On each request:**
  1. `tokens = min(capacity, tokens + elapsedSeconds × refillRate)`, then set `lastRefill = now`. The refill happens lazily, on demand, so no timer is needed.
  2. If `tokens >= 1`: subtract 1 and return `.allowed(remaining: Int(tokens))`.
  3. Otherwise return `.rejected(retryAfter: (1 − tokens) / refillRate)`: the time until one whole token has refilled.
- **Cost:** O(1) time and O(1) space per endpoint.

**Design changes:**
- **Keep `RateLimitResult` and the `RateLimiting` protocol unchanged.** `NetworkManager` and its tests keep working as they are.
- Either:
  - add a separate `actor TokenBucketRateLimiter: RateLimiting` (simplest; pick one when creating `NetworkManager`), or
  - make the algorithm configurable per endpoint with an enum such as `RateLimitPolicy { case slidingWindow(RateLimitConfiguration), case tokenBucket(capacity:refillRate:) }`, where the actor stores a matching state enum per endpoint.
- The `evaluate(endpoint:at:)` shape stays the same, so the same tests (with fixed times, no sleeping) apply.

**A trade-off to mention:**
- A token bucket **does not** guarantee the README's rule of "at most 5 in *any* rolling 60 s". A full bucket can be emptied at once (5 requests), refill over the next 60 s, and be emptied again. That's nearly **2 × m** requests within about one window.
- It's smoother and allows short bursts, but it's a different rule. If the server enforces a strict sliding window, a token bucket on the client could still trigger 429s. In that case, keep the sliding log, or use a smaller capacity.

---

## 7. What happens if the device clock changes?

**Short version:** Nothing, because the limiter uses `ContinuousClock`. It only ever moves forward, and changing the date or time zone in Settings doesn't affect it. Had I used `Date()`, changing the clock would break the limiter in both directions.

**Details:**
- **With `Date()` (what not to do):**
  - **Clock moved forward** (manually, or by a network time correction): all stored timestamps suddenly look old and are treated as expired. The limit is bypassed, and a user could do this deliberately.
  - **Clock moved back:** stored timestamps are now "in the future". They don't expire until the clock catches up, so requests can be blocked for hours, and `retryAfter` shows nonsense values. It also breaks the assumption that the list is sorted by time, which the trimming step depends on.
  - Time zone and daylight-saving changes don't affect `Date` itself (it's an absolute moment), but a manual time change or a network time correction does.
- **With `ContinuousClock` (this implementation):**
  - It measures time since boot and is unaffected by date, time or time-zone changes.
  - **Why not `SuspendingClock`?** It stops counting while the device sleeps. After sleeping for 10 minutes, the limiter would think almost no time had passed and keep blocking requests. `ContinuousClock` keeps counting during sleep, which matches how a server measures time.
- **Remaining edge cases:**
  - **Reboot:** the clock restarts, but the limiter's in-memory state is gone anyway, so nothing breaks.
  - **Persistence (question 4)** brings the wall clock back, which is why loading saved state ignores future timestamps.
- **Testability:** passing time in (`evaluate(endpoint:at:)`) means tests never depend on the real clock. Different times can be simulated precisely and without waiting.
