#  Request Rate Limiter
> Problem statement: You are developing an iOS application that communicates with a backend API. The backend has rate limits. Your networking layer should prevent excessive requests from being sent within a specified time window. Implement a reusable rate limiter that controls how frequently requests can be executed.

## 1. Functional requirements
Your implementation must support:
1. A configurable maximum number of requests.
2. A configurable time window.
3. Multiple API endpoints.
4. Independent rate limits for different endpoints.
5. Concurrent request attempts.
6. A clear result indicating whether a request is allowed or rejected.

Example configuration:

`RateLimitConfiguration(maxRequests: 5, timeWindow: 60)`

This means an endpoint can receive at most five permitted requests in a rolling 60-second window.

## 2. Expected architecture
I would expect something resembling this:
ViewController/SwiftUI View(Makes API request) -> NetworkManager(Requests permission before execution) -> RateLimiter(Evaluates request eligibility) -> Either Allowed(Execute API request) OR Rejected(Return rate-limit error)

## 3. Technical expectation
I would expect you to use:

| **Component**  | **Responsibility**  |
|:----------|:----------|
| `RateLimitConfiguration`    | Stores limit and time window    |
| `RateLimiter`    | Evaluates request eligibility    |
| `RateLimitResult`    | Represents allowed/rejected outcomes    |
| `NetworkManager`    | Integrates rate limiting with requests    |

Use Swift concurrency appropriately. An `actor` is a reasonable choice for protecting mutable rate-limiting state against concurrent access.

## 4. Acceptance criteria
Your implementation should pass these scenarios:

| **Scenario**  | **Expected result**  |
|:----------|:----------|
| First five requests    | Allowed    |
| Sixth request immediately    | Rejected    |
| Request after an old timestamp expires     | Allowed    |
| Different endpoint    | Independent limit    |
| Ten simultaneous requests with limit five    | Exactly five allowed    |
| Invalid configuration    | Rejected during initialization    |

**Important:** Use a rolling-window algorithm rather than a fixed-window counter. This makes the exercise more interesting.

## 5. Suggested project structure

```
RateLimiterDemo/
│
├── Core/
│   ├── RateLimiter.swift
│   ├── RateLimitConfiguration.swift
│   └── RateLimitResult.swift
│
├── Networking/
│   └── NetworkManager.swift
│
├── Tests/
│   └── RateLimiterTests.swift
│
└── RateLimiterDemoApp.swift
```

## 6. Interview questions after implementation
Follow-up questions after the project completion:

1. Why did you choose an actor instead of a serial DispatchQueue?
2. What is the time and space complexity of your implementation?
3. How would you prevent memory growth from expired timestamps?
4. How would you persist rate-limit state across application launches?
5. How would you coordinate rate limits across multiple devices?
6. How would you modify this design to support token bucket?
7. What happens if the device clock changes?
