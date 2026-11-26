# 01 — Favorites System

**Platform:** iOS 17+ · **Language:** Swift 6 · **Status:** Design complete; reference implementation

## Overview

Allow authenticated users to save and remove hostels, view their favorites and maintain consistent favorite status across Search, Hostel Details and Favorites screens.

## Requirements

- Account-scoped persistence across launches and devices.
- Immediate feedback on favorite mutations.
- Consistent client-side state across screens.
- Predictable concurrent operations and graceful network failure handling.

Offline access, custom collections, sharing and real-time cross-device synchronization are outside the MVP scope.

## Architecture

```mermaid
flowchart TD
    Root[Session Composition Root] -. injects .-> Store
    Search[Search] <-->|State / Actions| Store
    Details[Hostel Details] <-->|State / Actions| Store
    Favorites[Favorites] <-->|State / Actions| Store
    Store["FavoritesStore<br/>MainActor · Observable"] <--> API[FavoritesAPI]
    API <--> HTTP[HTTP transport]
    HTTP --> Executor[RequestExecutor]
    Executor --> Policy[RetryPolicy]
    HTTP <--> Backend[Backend]
    Backend <--> DB[(Persistent storage)]
```

One Store instance per authenticated session owns the client-side favorite state. Screens observe it and submit user intents rather than maintaining separate copies. FavoritesAPI defines the domain contract; transport adapters map requests and errors. The retry executor and policy are transport-independent reference components; the HTTP adapter is intentionally omitted.

## State and data flow

The Store models initial loading as `idle`, `loading`, `loaded(Set<String>)` or `failed(Error)`. Favorite status is derived from the loaded IDs; unavailable or uncertain status is represented as `unknown`. Refresh activity and pending mutations are tracked separately.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Loading: load
    Loading --> Loaded: success
    Loading --> Failed: error
    Failed --> Loading: retry
    Loaded --> Loaded: refresh or mutation
```

### Optimistic mutation

```mermaid
sequenceDiagram
    actor User
    participant UI as Screen
    participant Store as FavoritesStore
    participant API as FavoritesAPI
    User->>UI: Tap favorite
    UI->>Store: toggleFavorite(id)
    Store->>Store: Validate and mark pending
    Store-->>UI: Optimistic state
    Store->>API: setFavorite(id, desired)
    alt Success
        API-->>Store: Confirmed
    else Confirmed rejection
        API-->>Store: Rejected
        Store->>Store: Restore affected ID
    else Unknown outcome after retry
        API-->>Store: Error
        Store->>Store: Mark ID uncertain
    end
    Store->>Store: Clear pending flag
    Store-->>UI: Observable state / error
```

A refresh preserves loaded data while requesting the current snapshot. It replaces the collection only on success. Unknown mutation outcomes require a subsequent successful refresh before that ID can be toggled again. The application must arrange refresh triggers and surface errors; these integrations are not included.

### Concurrency rules

| Operations | Concurrent? |
| --- | --- |
| Mutations on different IDs | Yes |
| Mutations on the same ID | No |
| Refresh and mutation | No |
| Multiple refreshes | No |

Validation and operation registration take place before suspension on MainActor. Deferred cleanup releases operation flags. Rollback affects only the relevant ID, preserving unrelated changes.

## Proposed API contract

| Method | Endpoint | Semantics |
| --- | --- | --- |
| GET | `/favorites` | Complete set of favorite hostel IDs |
| PUT | `/favorites/{hostelId}` | Set explicit desired favorite status |

Example mutation body: `{"isFavorite": true}`.

The mutation contract must be idempotent for identical desired values. Eligible transient failures may be retried with bounded exponential backoff and jitter. A rejection must only be classified as definitive if non-application is guaranteed across all attempts; otherwise the outcome remains unknown.

## Design decisions and trade-offs

| Decision | Rationale / trade-off |
| --- | --- |
| Session-scoped shared Store | Consistent state across screens; requires explicit session ownership |
| Remote persistence | Cross-device availability without local storage complexity; network dependent |
| Optimistic mutation | Responsive UI; needs rollback and reconciliation |
| Explicit desired-state API | Supports retries; requires backend idempotency |
| Conservative concurrency control | Prevents local stale-response conflicts; temporarily disables conflicting actions |
| Separate retry mechanism and policy | Reusable networking behavior; adds a small abstraction |

## Limitations and validation

- The backend contract is proposed, not implemented. Hostel details retrieval, authentication and session cancellation are integration concerns.
- Refresh provides best-effort reconciliation, not a guarantee against late server writes or concurrent changes from another device. Stronger guarantees require backend versioning or operation tracking.
- Complete ID snapshots assume a reasonably bounded collection; pagination would require a different state model.
- The retry executor is not wired to a concrete HTTP transport. Error classification must preserve ambiguous outcomes across retries and cancellation.
- Swift source files were type-checked together in Swift 6 mode on Linux. No iOS build, integration tests or runtime tests have been performed.

Recommended validation: initial loading and retry; optimistic addition/removal; scoped rollback; simultaneous mutations on distinct IDs; duplicate mutation rejection; refresh/mutation exclusion; refresh failure; unknown outcome reconciliation; retry exhaustion and cancellation.

## Reference implementation

- [FavoritesStore.swift](FavoritesStore.swift) — observable state, mutations and concurrency.
- [FavoritesState.swift](FavoritesState.swift) — state model.
- [FavoritesAPI.swift](FavoritesAPI.swift) — API contract and error semantics.
- [RetryPolicy.swift](RetryPolicy.swift) — retry policy and execution mechanism.

No Xcode project, UI or package is required to browse this case study.
