# 02 — AI-powered Conversational Interface

**Status:** High-level design complete; implementation and validation deferred.

## Objective and scope

Design an iOS conversational interface that streams AI-generated responses and supports independent generations across conversations. This spike focuses on architecture, ownership, networking and recovery rather than Swift implementation or detailed API contracts.

## Requirements

- Create conversations, browse existing conversations and reopen their history.
- Send text and attach files; search conversation history. Attachment transport and search indexing are deferred.
- Render responses incrementally; stop generation while retaining partial text and its interrupted status.
- Allow follow-up prompts and an explicit continuation of an interrupted response (potentially a new generation using the partial text as context).
- Support independent generations across conversations, with at most one current queued or running generation per conversation.
- Continue server-side generation when the user navigates away or the client disconnects; recover the latest response on reconnection.

Quality goals: responsive UI, bounded memory and generation concurrency, reliable recovery, and user-session isolation. Quantitative latency, memory and throughput targets remain undefined.

## High-level architecture

```mermaid
flowchart TD
    subgraph IOS[ iOS client ]
        List[Conversation List]
        View[ChatView]
        Screen[ConversationStore - screen scope]
        Manager[ConversationManager - session scope]
        Content[ConversationContentStore - session scope]
        REST[REST API Client]
        SSE[SSE Streaming Service]
        List --> Manager
        View --> Screen
        Screen --> Content
        Manager -->|Deletion and lifecycle coordination| Content
        Manager --> REST
        Content --> REST
        Content --> SSE
    end
    subgraph Backend[ Backend ]
        API[API and Event Delivery]
        DB[(Conversation and Generation Database)]
        Scheduler[Generation Scheduler and Queue]
        Workers[Generation Workers]
        API --> DB
        API --> Scheduler
        Scheduler --> Workers
        Workers -->|Persist output and status| DB
        Workers -->|Publish events| API
    end
    REST <-->|Commands and snapshots| API
    SSE <-->|Subscribe and receive events| API
    Workers <-->|Generate response| LLM[LLM Provider]
```

| Component | Responsibility |
| --- | --- |
| ConversationManager | Conversation metadata, listing, creation and deletion; coordinate removal of active content. |
| ConversationContentStore | Client-side owner of loaded messages, statuses and active stream subscriptions; session-scoped cache and operation coordination. |
| ConversationStore | Screen-specific state, derived presentation data and user actions. Does not own long-lived generation tasks. |
| REST API / SSE Service | Commands, history snapshots and streaming transport; separate from state ownership. |
| Backend | Authoritative conversation and generation state, durable output, scheduling, cancellation and event delivery. |

Dependencies are assembled at the session boundary and injected into screens (SwiftUI Environment and constructor injection). Screen recreation must not restart a generation. Logout invalidates the session and cancels local subscriptions; server authorization remains mandatory.

## Core data flow

```mermaid
sequenceDiagram
    participant UI as Chat UI / ContentStore
    participant API as Backend API
    participant W as Scheduler / Worker
    participant DB as Database
    UI->>API: Send prompt with stable request ID
    API->>DB: Persist prompt and generation record
    API->>W: Enqueue generation
    API-->>UI: Generation ID and status
    UI->>API: Subscribe to generation events (SSE)
    W->>DB: Persist output / status
    W-->>API: Publish response updates
    API-->>UI: Ordered response events
    Note over UI,API: Connection may be interrupted
    W->>DB: Continue and persist generation
    UI->>API: Reconnect and fetch snapshot / revision
    API-->>UI: Latest response and status
    UI->>API: Resume events from snapshot revision if still active
```

A stopped generation retains its partial response. Stop is an explicit, idempotent backend command; cancelling a local stream alone does not stop server work. Server status is authoritative when a stop and completion race. A snapshot revision and resumable event delivery (or equivalent gap-free reconciliation) prevent missed or duplicated chunks after reconnect. The exact event contract is deferred.

Conceptual lifecycle: `queued → generating → completed`; queued or generating work can also become `interrupted` (user stop) or `failed`. A disconnected client is not necessarily a failed generation. Local operation identity protects state and task cleanup from stale callbacks; server generation identity identifies durable work.

## Architectural decisions and trade-offs

- **Combined content ownership:** merge message history and client generation coordination in one session-scoped store. This reduces duplicated state and coordination, but the store may need decomposition as the feature grows.
- **REST + SSE:** commands and history use REST; incremental responses use SSE. WebSocket is a viable alternative but full-duplex communication is not required for this MVP.
- **Server-driven generation:** workers continue independently of client connections. This improves recovery but requires durable server-side state and scheduling.
- **Lazy loading and session cache:** load histories on demand and reuse them during the session. Evict recoverable inactive data when needed; never discard unconfirmed work blindly.
- **Bounded concurrency + queue:** a provisional limit of three running generations per user, with FIFO scheduling for queued requests and cancellation while queued. Queue bounds, global capacity and fairness need validation. The server enforces the limit and one current generation per conversation.
- **Idempotency and reconciliation:** retry submission and stop commands safely; validate generation identity and reconcile from server snapshots after interruptions.

## Open risks and follow-up

- Define event sequencing, replay retention, and snapshot/stream handoff semantics.
- Validate server crash recovery, queue durability and the cost of abandoned generations.
- Measure UI update frequency, memory use and time to first response; define cache and queue budgets.
- Specify attachment upload, search, authentication and data retention behavior.
- Test cancellation, concurrent generations, duplicate requests and reconnection races.

No production implementation, benchmarks or runtime tests were performed as part of this high-level spike.
