# 03 — Offline-first Messaging

**Status:** High-level design complete; implementation and validation deferred.

## Objective and scope

Design an iOS messenger that remains useful with intermittent connectivity and preserves pending user actions across application restarts. The spike focuses on local-first architecture, durable synchronization, idempotency and conflict resolution.

## Requirements

- Browse conversations and previously synchronized message history without a network connection.
- Send and receive messages online; show outgoing messages immediately, including while offline.
- Persist pending messages across restarts and automatically retry when connectivity and execution opportunities return.
- Synchronize missed server changes incrementally and deliver online updates in real time.
- Expose pending, accepted/sent and failed states; distinguish server acceptance from recipient delivery and read receipts if supported.
- Support an extensible operation model for future editing, deletion and reactions.

Quality goals: responsive local reads, durable pending writes, duplicate-free effects, eventual convergence and bounded synchronization overhead. Quantitative targets and detailed receipt semantics remain undefined.

## High-level architecture

```mermaid
flowchart TD
    subgraph IOS[ iOS client ]
        UI[Conversation List / ChatView]
        Store[MessagingStore]
        subgraph Local[Local Database]
            Messages[(Messages and Conversations)]
            Outbox[(Persistent Outbox)]
            Cursor[(Sync Cursor)]
        end
        Sync[Synchronization Engine - session scope]
        REST[REST API Client]
        WS[WebSocket Service]
        UI <-->|Observe state / user actions| Store
        Store -->|Atomic local write| Messages
        Store -->|Same transaction| Outbox
        Messages -->|Observable local data| Store
        Sync <-->|Read and acknowledge| Outbox
        Sync <-->|Apply remote changes| Messages
        Sync <-->|Persist checkpoint| Cursor
        Sync <--> REST
        Sync <--> WS
    end
    subgraph Backend[ Backend ]
        API[Messaging API]
        Events[Real-time Event Delivery]
        DB[(Authoritative Message Database)]
        Log[(Ordered Change Log)]
        API --> DB
        API --> Log
        Log --> Events
    end
    REST <--> API
    WS <-->|Real-time events| Events
```

| Component | Responsibility |
| --- | --- |
| MessagingStore | UI state, derived presentation data and user actions. |
| Local Database | Durable source of truth for the UI, including optimistic local changes. |
| Persistent Outbox | Durable pending operations with stable identifiers and retry metadata. |
| Synchronization Engine | Drain outbox, fetch missing changes, deduplicate events, reconcile local state and manage reconnection. |
| REST / WebSocket | REST for history, commands and recovery; WebSocket for online events. |
| Backend | Authoritative committed message state, authorization, idempotent processing and ordered change history. |

## Offline send and recovery

```mermaid
sequenceDiagram
    participant UI as Chat UI
    participant DB as Local Database
    participant S as Sync Engine
    participant API as Backend
    UI->>DB: Transaction: insert pending message and outbox operation
    DB-->>UI: Show message immediately
    Note over DB,S: Pending work survives app restart
    S->>DB: Read pending operation when execution is possible
    S->>API: Send with stable message / operation ID
    API->>API: Atomically persist or return existing result
    API-->>S: Acknowledgement and authoritative state
    S->>DB: Transaction: reconcile message and remove acknowledged outbox entry
    DB-->>UI: Observe updated status
```

On an ambiguous network failure, retain the outbox entry and retry with the same identifier. Backend uniqueness and idempotent processing prevent duplicate messages even if the original acknowledgement was lost. Apply REST and WebSocket data through the same reconciliation path, not directly to UI state.

## Incremental synchronization

The server exposes a durable change feed and a cursor. The client fetches changes since its last applied cursor, applies them transactionally with the new cursor, and deduplicates replayed events. Deletes must be represented in the feed. A gap-free subscription/replay strategy is required when switching between REST catch-up and WebSocket delivery. Full synchronization is the fallback for initial bootstrap or expired cursors and must preserve pending local operations.

## Architectural decisions and trade-offs

- **Local-first:** the UI observes local database state regardless of connection status. This improves responsiveness and availability but introduces reconciliation complexity.
- **Persistent outbox:** keep pending operations separately from message state. Updating local messages and the outbox in one transaction prevents lost work after a crash. This scales to future operation types, with added storage and lifecycle complexity.
- **Incremental synchronization:** fetch changes rather than repeatedly fetching full history. Requires server change history, checkpoints and a fallback path.
- **REST + WebSocket:** durable commands and recovery over REST; low-latency events over WebSocket. WebSocket is not a substitute for reliable catch-up. Typing indicators can remain transient rather than being persisted as message history.
- **Idempotent processing:** use a client-generated stable message ID for sends and distinct operation IDs where needed for subsequent mutations. Enforce uniqueness atomically on the server and return the original authoritative outcome on retry. Authorize and scope IDs to the appropriate user/resource.
- **Last Write Wins (LWW):** for concurrent edits, the last mutation accepted in server order wins; use server revisions, not unsynchronized device clocks. This is simple and deterministic but may discard a user's earlier edit or allow a late offline edit to overwrite a newer user action. A proposed additional policy is delete-wins over stale edits, using a tombstone or equivalent server state.
- **Eventual consistency:** clients converge to the authoritative committed state after successful synchronization, assuming connectivity, eventual processing and no further mutations. Pending local changes remain visible until reconciled.

## Open risks and follow-up

- Define per-conversation message order, outbox dependencies (e.g. send before edit), retry/backoff, and terminal failure handling.
- Specify change-feed retention, cursor expiration, conflict policy for reactions and deletion retention.
- Validate crash recovery, duplicate and out-of-order events, and multi-device conflicts.
- Define storage budgets, history pagination, privacy, authorization and session isolation.
- iOS background execution is not guaranteed: pending work is durable and retried when the app can run, rather than promising immediate delivery while the app is terminated.

No production implementation, benchmarks or runtime tests were performed as part of this high-level spike.
