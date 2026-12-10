# bx-monitor wire protocol v1

The protocol is the product boundary: anyone should be able to write their own collector from this document alone. A change that an existing collector or emitter could not read bumps `protocolVersion` and is made in **both** repos. A new **optional** field does not: a collector ignores fields it doesn't know, and an emitter must not rely on a collector reading them. The optional fields are listed under [Optional fields](#optional-fields).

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

`startedAt` is when the runtime started, and is the same on every registration of that run, including one sent after a `409`. `agentId` is a UUID that stays the same across restarts (see the emitter handoff for where it is stored). Response `200`:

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

### Optional fields

Added since the first release of v1. An emitter sends each only when it has something to say; a collector that predates them ignores them.

**Register**

- `fingerprint`: `{ "config": "9f2c…", "sections": { "datasources": "…", "caches": "…" }, "jvmArgs": "…", "timezone": "America/New_York" }`. Each hash is 16 lower-case hexadecimal characters and is the same for the same content: `sections` has one per top-level section of the runtime's configuration, `config` is the hash of those together, `jvmArgs` of the JVM's input arguments. A collector compares them between servers; it cannot read a value from them.
- `appVersion` (string, up to 100 characters): the version of the application the server runs, as its operator names it (`2026.12.1`, a git sha). With `startedAt` it lets a collector mark on its charts where a new version started.

**Heartbeat**

```json
{
  "jvm": {
    "gcCount": 3,
    "gcTimeMs": 41,
    "threads": { "runnable": 9, "blocked": 0, "waiting": 31, "timedWaiting": 20, "peak": 64, "daemon": 41, "deadlocked": 2 },
    "pools": [ { "name": "G1 Old Gen", "usedBytes": 0, "maxBytes": 0 } ]
  },
  "inFlight": { "count": 2, "oldestMs": 41250, "oldestRoute": "GET /reports/:id" },
  "os": {
    "cpuCount": 4, "loadAverage": 1.82, "systemCpuLoad": 0.41,
    "memoryTotalBytes": 0, "memoryFreeBytes": 0, "openFiles": 212, "maxFiles": 10240,
    "container": { "memoryLimitBytes": 536870912, "memoryUsedBytes": 0 }
  },
  "connectionPools": [ { "datasource": "main", "active": 3, "idle": 7, "total": 10, "waiting": 0, "max": 10 } ],
  "logs": { "warnCount": 0, "errorCount": 0, "byLog": [ { "name": "payments", "warnCount": 0, "errorCount": 0 } ] },
  "threadDump": { "takenAt": "…", "threadCount": 60, "truncated": false, "text": "\"main\" RUNNABLE\n\tat …" },
  "requests": {
    "dbCount": 0,
    "dbMs": 0,
    "status4xx": 0,
    "status5xx": 0,
    "byRoute": [ { "route": "GET /api/feeds/:id", "count": 0, "errorCount": 0, "p95Ms": 0, "dbCount": 0, "dbMs": 0, "status4xx": 0, "status5xx": 0 } ],
    "slowest": [ { "route": "GET /reports/:id", "durationMs": 4210, "status": 200, "dbMs": 3900, "dbCount": 12, "occurredAt": "…" } ]
  },
  "queries": {
    "count": 0,
    "errorCount": 0,
    "totalMs": 0,
    "p95Ms": 0,
    "rollbacks": 0,
    "byDatasource": [ { "name": "main", "count": 0, "errorCount": 0, "totalMs": 0, "p95Ms": 0 } ],
    "slowest": [ { "sql": "SELECT * FROM feeds WHERE id = ?", "datasource": "main", "durationMs": 1830, "route": "GET /reports/:id", "occurredAt": "…" } ],
    "failed": [ { "sql": "INSERT INTO users VALUES ( ?, ? )", "message": "Duplicate entry ? for key ?", "datasource": "main", "durationMs": 12, "route": "POST /users", "occurredAt": "…" } ]
  },
  "http": {
    "count": 0,
    "errorCount": 0,
    "totalMs": 0,
    "p95Ms": 0,
    "byHost": [ { "name": "api.example.com", "count": 0, "errorCount": 0, "totalMs": 0, "p95Ms": 0 } ],
    "slowest": [ { "host": "api.example.com", "method": "POST", "path": "/v1/users/7", "status": 200, "durationMs": 1450, "route": "GET /reports/:id", "occurredAt": "…" } ]
  },
  "tasks": {
    "byTask": [ { "scheduler": "AppScheduler", "name": "nightly", "count": 0, "errorCount": 0, "totalMs": 0, "maxMs": 0, "lastRunAt": "…" } ]
  }
}
```

- `jvm.gcCount`, `jvm.gcTimeMs`: garbage collections, and the time they took, since the previous heartbeat that was accepted; the first heartbeat of a run counts from when the emitter started. `jvm.pools`: each heap memory pool as it is now (non-heap pools are not listed); `maxBytes` is left out when the pool has no limit.
- `inFlight`: requests that have started and not ended, at the moment the heartbeat was built. `oldestMs` is how long the oldest has been running and `oldestRoute` its route as far as it is known. `oldestMs` and `oldestRoute` are left out when `count` is 0. Present whenever the emitter sees requests start, including with `count: 0`; it does not depend on `requests`.
- `requests.dbCount`, `requests.dbMs`, and the same two on a `byRoute` entry: queries run by those requests, and the total time they took, in milliseconds. Left out when the emitter saw no queries. They count only queries run inside a request, so they are never more than `queries.count` and `queries.totalMs`.
- `requests.slowest`: up to five requests of the interval that took longer than the emitter's threshold, slowest first. `occurredAt` is when the request finished. `status` is left out when the emitter doesn't know it; `dbMs` and `dbCount` when it saw no queries for that request.
- `queries`: every query the emitter saw in the interval, whether or not a request ran it. Present only when there was at least one. `p95Ms` is a histogram bucket's upper bound, like the request percentiles. `slowest` is up to five queries over the emitter's threshold, slowest first; `occurredAt` is when the query finished. `sql` has every literal replaced with `?` and is at most 500 characters; it is left out when the emitter is set to send no error detail. `datasource` is `<inline>` when the query defined its own datasource instead of naming one. `route` is left out when no request ran the query.
- `queries.errorCount`, and the same on a `byDatasource` entry: queries the database refused; they are part of `count`. `queries.failed` is up to five of them, the slowest first: `message` is what the database said, with every literal replaced with `?` like `sql`, and both are left out when the emitter is set to send no error detail. `queries.rollbacks` is the transactions rolled back in the interval, left out when 0; a `queries` block with a `count` of 0 is sent when a rollback is all there was.
- `jvm.threads`: live threads by state when the heartbeat was built, the peak since the JVM started, and how many are daemons. `deadlocked` is how many are in a deadlock and is left out when none are. A deadlock is also reported once, as an entry in `errors` with `type` `bx-monitor.Deadlock`: its `message` names the threads, its `stackTrace` is each thread's state, the lock it waits for, who holds it and its top frames, and its `context` is `{ "threads": [ names ] }`.
- `os`: the machine as the JVM sees it. Every field is left out when the platform does not give it (`loadAverage` and the file counts on Windows). `systemCpuLoad` is 0 to 1. `container` is present when a cgroup memory file is found; `memoryLimitBytes` is left out when the container has no limit.
- `connectionPools`: one entry per datasource that has run a query since the emitter started and whose pool is open, read when the heartbeat was built. `waiting` is threads waiting for a connection. `datasource` is `<inline>` for one defined in the call; there can be several such entries. At most 20 datasources are followed.
- `requests.status4xx`, `requests.status5xx`, and the same two on a `byRoute` entry: requests answered with a status of 400 to 499 and of 500 to 599. Each is left out when 0, and both when the emitter does not know the status. `errorCount` is unchanged: it also counts a request that threw.
- `logs`: the warnings and errors the app logged in the interval, by log name (`<default>` when it named none). Present only when there was at least one. No line's text is sent.
- `threadDump`: sent once, with the heartbeat after one the collector answered with a request for it (see below). `text` is every thread, separated by an empty line: its name in quotes, its state, the lock it waits for and who holds it, then its frames. `truncated` is true when threads were left out to keep it under the emitter's limit. An emitter drops it from a heartbeat the collector answers with `413`.
- `http`: every HTTP call the server made in the interval, whether or not a request made it. Present only when there was at least one. `errorCount` counts calls answered with `5xx` and calls that got no answer (connection refused, timeout). `byHost[].name` is the host in lower case, with `:port` when the URL named one, or `<unknown>` when the URL could not be read; at most 200 hosts are told apart in one interval, the rest are `<other>`. `p95Ms` is a histogram bucket's upper bound. `slowest` is up to five calls over the emitter's threshold, slowest first; `occurredAt` is when the call ended. `path` has no query string or fragment and is at most 200 characters; it is left out when the emitter is set to send no error detail. `status` is left out when the emitter doesn't know it; an emitter may send the status its HTTP client made up for a call that got no answer (BoxLang: `502`, `408`). `route` is left out when no request made the call.
- `tasks`: the scheduled task runs that ended in the interval. Present only when there was at least one. `byTask` is sorted by `scheduler`, then `name`; `scheduler` is `""` when the task has none. A BoxExpress `app.schedule()` job is listed with `scheduler` `"BoxExpress"` and its job name. `errorCount` counts runs that threw. `totalMs` and `maxMs` are the total and the longest run of the interval, and `lastRunAt` is when the latest one ended. At most 100 tasks are told apart in one interval; the rest are summed under `scheduler` `""`, `name` `<other>`. A run that threw is also an entry in `errors`, with the task's exception and a `context` of `{ "scheduler", "task" }`.
- **A long-running request** is reported once per request, as an entry in `errors` with `type` `bx-monitor.LongRequest`: its `stackTrace` is where the request's thread was when the heartbeat was built, and its `context` is `{ "route", "method", "runningMs" }`, where `runningMs` is how long it had been running when it was reported. Its fingerprint groups requests stuck in the same place. A collector that treats it as any other error will count it among errors and announce it as a new one; that is intended, but a collector may label it differently.

### Asking the emitter for something

A collector may answer a heartbeat with `200` and a JSON body instead of `204`:

```json
{ "requests": [ "threadDump" ] }
```

The emitter then adds `threadDump` to its next heartbeat. This is the only request there is; an emitter ignores one it does not know, and may refuse one it knows (bx-monitor does when `allowThreadDump` is false or `errorDetail` is `none`), in which case the next heartbeat simply has no `threadDump`. A collector that wants another dump asks again.

### Status semantics (computed by the collector)

| Collector state | Rule |
|---|---|
| `online` | last heartbeat within 2× interval; shown with the emitter's reported `status` |
| `stale` | last heartbeat 2×–5× interval ago |
| `lost` | no heartbeat for more than 5× interval, and no deregister received |
| `stopped` | deregister received, and no heartbeat since |
