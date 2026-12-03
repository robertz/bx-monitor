# bx-monitor wire protocol v1

The protocol is the product boundary: anyone should be able to write their own collector from this document alone. Any change bumps `protocolVersion` and is made in **both** repos.

### Transport and auth

- JSON over HTTPS, `Content-Type: application/json`.
- Every request carries `Authorization: Bearer <apiKey>`.
- Emitter → collector only. The emitter never opens a listener and never accepts inbound requests.
- Every payload carries `protocolVersion: 1`. The collector rejects unknown major versions with `426` and a JSON body naming the versions it supports.

### `POST /api/v1/register`

Sent on runtime start, and again whenever the collector answers a heartbeat with `409`.

```json
{
  "protocolVersion": 1,
  "agentId": "6f1c2c1e-6a4e-4f0e-9a5e-2d8c3b1f7a10",
  "name": "feedhouse-prod",
  "environment": "production",
  "tags": ["boxexpress", "docker"],
  "host": "robert-mbp.local",
  "runtime": { "boxlangVersion": "1.x.x", "javaVersion": "21.0.x", "os": "Mac OS X 15.x", "runtimeType": "miniserver|commandbox|cli|servlet|lambda|unknown" },
  "modules": [ { "name": "bx-mysql", "version": "1.x.x" } ],
  "startedAt": "2026-12-03T20:00:00Z",
  "agentVersion": "0.1.0"
}
```

`agentId` is a UUID that stays the same across restarts (see the emitter handoff for where it is stored). Response `200`:

```json
{ "serverId": "…", "heartbeatIntervalSec": 30 }
```

The emitter uses the interval the collector returns, so the collector controls the pacing.

### `POST /api/v1/heartbeat`

```json
{
  "protocolVersion": 1,
  "agentId": "…",
  "sentAt": "2026-12-03T20:00:30Z",
  "uptimeSec": 30,
  "status": "ok|degraded|down",
  "jvm": { "heapUsedBytes": 0, "heapMaxBytes": 0, "nonHeapUsedBytes": 0, "threadCount": 0, "processCpuLoad": 0.12 },
  "requests": { "count": 0, "errorCount": 0, "p50Ms": 0, "p95Ms": 0, "byRoute": [ { "route": "GET /api/feeds/:id", "count": 0, "errorCount": 0, "p95Ms": 0 } ] },
  "checks": [ { "name": "datasource:main", "status": "ok|degraded|down", "latencyMs": 3, "detail": "" } ],
  "errors": [
    {
      "occurredAt": "…",
      "fingerprint": "sha1 of type + top 5 app frames",
      "type": "database",
      "message": "…",
      "detail": "…",
      "stackTrace": "… (redacted, truncated)",
      "context": { "route": "GET /api/feeds/:id", "method": "GET" }
    }
  ],
  "droppedErrors": 0
}
```

- `requests` is **optional**. It is only present when the emitter receives request events (from BoxExpress, or from the `Application.bx` lifecycle). Each field covers the interval since the previous heartbeat, not a running total.
- `status` is the worst status among `checks`. With no checks it is `ok`.
- Responses: `204` accepted. `409` unknown `agentId` (for example, the collector database was wiped), so the emitter re-registers and then resends. `401` bad key, so the emitter logs it once and backs off. `413` payload too large, so the emitter drops error bodies and retries.

### `POST /api/v1/deregister`

Sent from the module's `onUnload` on a graceful shutdown. Best effort, with a 2 s timeout.

```json
{ "protocolVersion": 1, "agentId": "…", "reason": "shutdown" }
```

This lets the dashboard show the difference between "stopped" (deregistered) and "lost" (heartbeats stopped arriving).

### Status semantics (computed by the collector)

| Collector state | Rule |
|---|---|
| `online` | last heartbeat within 2× interval; shown with the emitter's reported `status` |
| `stale` | last heartbeat 2×–5× interval ago |
| `lost` | no heartbeat for more than 5× interval, and no deregister received |
| `stopped` | deregister received, and no heartbeat since |
