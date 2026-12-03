# bx-monitor emitter: design

Approved by Robert on 2026-12-03. The source of truth for requirements is the handoff ("Handoff: bx-monitor (emitter module)"); this records the decisions made on top of it.

## Intent

A BoxLang runtime module that pushes registration, heartbeats and errors to a self-hosted collector. Push, because servers sit behind NAT, tunnels or Lambda. Self-hosted, because the target users won't send telemetry to a third party, so everything that leaves the server must be visible, documented and controllable.

## Goals

- Outbound only. No listener, no route.
- Never hurt the host: no exception reaches application code, startup is not blocked, requests are not slowed. All network I/O is on a background thread with timeouts.
- Bounded memory: bounded error buffer, per-interval request aggregation.
- Redaction in v1.
- `enabled: false` or an empty `collectorUrl` means the module loads, logs one line and does nothing.

## Non-goals

Metrics history, alerting, sampling configuration. Those belong in v2 or the collector.

## Anti-goals

- A secret reaching the collector because redaction missed an obvious shape (`password=...` in a message, a bearer token, a query string).
- The host app failing or slowing because the collector is down, slow or returning garbage.

## Constraints

- BoxLang 1.19.0 minimum (what is installed locally and what bx-unfurl targets).
- No dependencies beyond the BoxLang runtime and the JDK.
- Wire protocol v1 as in `docs/PROTOCOL.md`; any change bumps `protocolVersion` in both repos.
- Don't create the GitHub repo or push without asking Robert.

## Approaches

**Background loop**

1. *Single-thread executor running a loop* (chosen). `executorNew( "bx-monitor", "single" )` runs `while running: delay = cycle(); wait( delay )`, where the wait is a `CountDownLatch.await( delay )` that `stop()` releases. The delay changes every cycle (collector-set interval, backoff), which a loop handles naturally.
2. *Scheduled task with `.every()`*. The documented DSL, but it is fixed-rate; a changing interval means cancelling and recreating the task on every change.
3. *`runAsync` with a loop*. Works, but uses a shared pool the module doesn't own and can't shut down cleanly.

**Request percentiles**

1. *Fixed-bucket histogram per route* (chosen). Truly bounded, lock-free with `AtomicLongArray`, and histograms from missed intervals merge by addition. p50/p95 are reported as the upper bound of the bucket, so they are approximate.
2. *Bounded sample of durations*. Exact on small sets, but biased once the sample is full and awkward to merge.

**HTTP client**

1. *`java.net.http.HttpClient` through interop* (chosen). Exact connect and request timeouts, no reliance on the `http` component's behaviour across runtimes.
2. *BoxLang `http` component*. More idiomatic, less control over timeouts.

**Stub collector for specs**: the JDK's `com.sun.net.httpserver.HttpServer`, the same pattern as bx-unfurl's `tests/helpers/PageServer.bx`. No BoxExpress dependency.

## Decisions (my calls, not discussed in detail)

- Module name `bxMonitor`, slug `bx-monitor`, layout and test harness copied from bx-unfurl (`setup-tests.bxs`, `run-tests.bxs`, `scripts/test.sh`, plain and bx-compat-cfml test homes).
- One `Agent` object owns the buffers, checks and reporter. It lives in `server.bxMonitorAgent` so interceptors and BIFs reach the same instance.
- `errorDetail: "full"` sends message, detail, stack and context unredacted (truncation still applies). `"redacted"` is the default.
- Redaction key matching is by substring, case-insensitive (`dbPassword` matches `password`). This over-redacts (`sessionCount` matches `session`), which is the safe side.
- Besides struct keys, query strings and `redactPatterns`, strings also get `key=value` / `key: value` redaction for every `redactKeys` entry, and `Bearer` / `Basic` tokens are redacted.
- Internal frames for fingerprinting are those whose class starts with `ortus.boxlang.`, `java.`, `javax.`, `jdk.`, `sun.` or `com.sun.`.
- Tracked routes are capped in memory at ten times `maxRoutesPerHeartbeat`; further routes are counted under `<other>`.
- New settings beyond the handoff: `diskDegradedPct: 10`, `diskDownPct: 3`, `checkTimeoutMs: 5000`.
- Heartbeat interval from the collector is clamped to 5–3600 s; anything else is ignored.
- `426` is treated like `401`: logged once at ERROR, then backoff at the cap.
- On `413` the resend keeps `occurredAt`, `fingerprint` and `type` per error and blanks the rest. A second `413` drops the errors and adds them to `droppedErrors`.
- Agent id fallback is a name-based UUID (`UUID.nameUUIDFromBytes`) of `serverName|environment`.

## To verify on a real runtime (during the build)

- `onRuntimeStart` reaches a module interceptor. If not, the reporter starts from `onLoad`.
- `onRequestStart` / `onRequestEnd` / `onError` fire on MiniServer with and without an `Application.bx`, and what their event data holds.
- An interceptor method for an undeclared point (`onExpressError`) is silently ignored.
- `server` scope is writable from a module.
- The executor's threads don't keep a CLI runtime alive.

## Left to the builder

Everything else: internal method bodies, log wording, README structure.
