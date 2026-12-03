# bx-monitor Emitter Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A BoxLang runtime module that pushes register, heartbeat and deregister payloads (JVM, checks, request stats, redacted errors) to a self-hosted collector without ever affecting the host app.

**Architecture:** Plain model classes built from a settings struct (so specs construct them directly), owned by one `Agent` stored in `server.bxMonitorAgent`. Interceptors and BIFs are thin, try/catch-wrapped calls into the Agent that only touch in-memory buffers. A `Reporter` on a single-thread executor does all HTTP through `java.net.http.HttpClient`.

**Tech Stack:** BoxLang 1.19+, JDK interop (`java.net.http`, `java.lang.management`, `java.util.concurrent`), TestBox 7, `com.sun.net.httpserver` for the stub collector.

**Spec:** `docs/superpowers/specs/2026-12-03-bx-monitor-design.md`, plus the handoff's wire protocol (copied verbatim to `docs/PROTOCOL.md` in Task 1).

## Global Constraints

- Every public entry point reachable from the host app (interceptor methods, BIFs, `Agent` methods) is wrapped in try/catch and never throws.
- No network I/O outside the reporter thread, except `deregister` in `onUnload` (2000 ms timeout).
- Defaults, verbatim: `heartbeatIntervalSec: 30`, `timeoutMs: 5000`, `maxStackFrames: 40`, `maxBufferedErrors: 500`, `maxRoutesPerHeartbeat: 50`, `datasourceCheckSql: "SELECT 1"`, `errorDetail: "redacted"`, `redactKeys: [ "password", "passwd", "secret", "token", "apikey", "api_key", "authorization", "cookie", "session", "ssn" ]`, backoff 5 s doubling to a 5 min cap, disk degraded below 10% free and down below 3%.
- Redaction placeholder is exactly `[redacted]`. Folded route name is exactly `<other>`.
- `protocolVersion: 1`, `agentVersion` equals `this.version` (`0.1.0`).
- Robert's rules: never name a variable after a scope (`url`, `form`, `request`, `server`...); no `arguments.` prefix inside closures unless the value is an argument of that closure; no code comments unless the why is non-obvious.
- Classes are addressed as `bxModules.bxMonitor.models.X`. Tabs for indentation.
- Commit after every task. No GitHub repo, no push.

## Review Focus

1. `capture()` given something that isn't a BoxLang exception struct (a string, null, a raw Java `Throwable`): it is still recorded with a sensible `type`, and nothing throws. → Task 3
2. A `context` that is deeply nested, circular or huge: redaction stops at depth 6, strings are cut at 8000 characters, nothing loops forever. → Task 2
3. Secrets in free text rather than struct keys (`password=hunter2`, `Authorization: Bearer abc.def`): redacted by default, with no `redactPatterns` configured. → Task 2
4. `collectorUrl` with a trailing slash or a path prefix (`https://x/monitor/`): requests go to `https://x/monitor/api/v1/register`. → Task 7
5. The collector answers `200` with a non-JSON body, or with `heartbeatIntervalSec` of 0, negative or enormous: registration still succeeds and the current interval is kept (accepted range 5–3600). → Task 8

## File Structure

```
ModuleConfig.bx                  settings, interceptor declarations, onLoad/onUnload
box.json  .gitignore  .editorconfig  LICENSE  CHANGELOG.md  README.md
interceptors/RuntimeListener.bx  onRuntimeStart -> agent.start()
interceptors/ErrorListener.bx    onError, onExpressError -> agent.captureError()
interceptors/RequestListener.bx  onRequestStart/End, onExpressRequestStart/End -> agent.requestStarted()/requestEnded()
models/Agent.bx                  owns everything; the only thing interceptors and BIFs talk to
models/Redactor.bx
models/ErrorBuffer.bx
models/MetricsBuffer.bx
models/AgentIdentity.bx
models/Checks.bx
models/Transport.bx              HTTP POST with timeouts
models/Reporter.bx               payloads, state machine, loop
bifs/MonitorCaptureException.bx
bifs/MonitorRegisterCheck.bx
docs/PROTOCOL.md
examples/stub-collector.bxs      prints every request it receives
tests/helpers/StubCollector.bx
tests/specs/*Spec.bx
setup-tests.bxs  run-tests.bxs  scripts/test.sh
```

---

### Task 1: Scaffold, test harness, inert module

**Files:**
- Create: `ModuleConfig.bx`, `box.json`, `.gitignore`, `.editorconfig`, `LICENSE`, `docs/PROTOCOL.md`, `setup-tests.bxs`, `run-tests.bxs`, `scripts/test.sh`
- Test: `tests/specs/ModuleSpec.bx`

**Interfaces:**
- Produces: module `bxMonitor` with the settings struct from the handoff plus `diskDegradedPct: 10`, `diskDownPct: 3`, `checkTimeoutMs: 5000`. `bash scripts/test.sh` runs all specs in `.tmp/bxhome` and `.tmp/bxhome-compat` and exits non-zero on failure.

- [ ] **Step 1:** Copy `.editorconfig`, `LICENSE`, `setup-tests.bxs`, `run-tests.bxs`, `scripts/test.sh` from `~/Development/bx-unfurl`, replacing `bx-unfurl`/`bxUnfurl` with `bx-monitor`/`bxMonitor`. `.gitignore` as bx-unfurl's without the `docs/` line. `box.json`: name `BxMonitor`, slug `bx-monitor`, version `0.1.0`, `boxlang.minimumVersion` `1.19.0`, `boxlang.moduleName` `bxMonitor`, devDependencies `testbox ^7.0.0` and `bx-compat-cfml ^1.36.0` with bx-unfurl's `installPaths`, `ignore` as bx-unfurl's without `docs/**`. No `homepage`/`repository` yet (no GitHub repo).
- [ ] **Step 2:** `docs/PROTOCOL.md`: the handoff's "Wire protocol v1" section verbatim, under the title `# bx-monitor wire protocol v1`.
- [ ] **Step 3: Failing spec** `tests/specs/ModuleSpec.bx`:

```js
it( "registers its default settings", () => {
	var settings = getModuleInfo( "bxMonitor" ).settings
	expect( settings.enabled ).toBeTrue()
	expect( settings.collectorUrl ).toBe( "" )
	expect( settings.heartbeatIntervalSec ).toBe( 30 )
	expect( settings.timeoutMs ).toBe( 5000 )
	expect( settings.errorDetail ).toBe( "redacted" )
	expect( settings.redactKeys ).toBe( [ "password", "passwd", "secret", "token", "apikey", "api_key", "authorization", "cookie", "session", "ssn" ] )
	expect( settings.maxBufferedErrors ).toBe( 500 )
	expect( settings.maxRoutesPerHeartbeat ).toBe( 50 )
	expect( settings.maxStackFrames ).toBe( 40 )
	expect( settings.datasourceCheckSql ).toBe( "SELECT 1" )
	expect( settings.diskDegradedPct ).toBe( 10 )
	expect( settings.diskDownPct ).toBe( 3 )
} )
```

- [ ] **Step 4:** `box install`, `bash scripts/test.sh` → FAIL (module not found).
- [ ] **Step 5:** `ModuleConfig.bx` with `configure()` setting `settings` only, empty `onLoad()`/`onUnload()`.
- [ ] **Step 6:** `bash scripts/test.sh` → PASS in both homes.
- [ ] **Step 7:** Commit `Scaffold the bxMonitor module, test harness and protocol document`.

### Task 2: Redactor

**Files:** Create `models/Redactor.bx`. Test `tests/specs/RedactorSpec.bx`.

**Interfaces:**
- Produces:
  - `Redactor init( required struct settings )` (reads `errorDetail`, `redactKeys`, `redactPatterns`)
  - `string redactString( required string input )`: query-string values, `key=value` / `key: value` for each redact key, `Bearer`/`Basic` tokens, then `redactPatterns`; result cut at 8000 characters.
  - `any redactValue( required any value, numeric depth = 0 )`: structs by key (substring, case-insensitive → `"[redacted]"`), arrays element-wise, strings through `redactString`, other simple values unchanged; at depth 6 returns `"[truncated]"`.
  - `struct redactError( required struct err )`: input and output keys `message`, `detail`, `stackTrace`, `context`. `"redacted"`: strings through `redactString`, context through `redactValue`. `"full"`: unchanged. `"none"`: `message`, `detail`, `stackTrace` are `""` and `context` is `{}`.

- [ ] **Step 1: Failing spec.** `r = new bxModules.bxMonitor.models.Redactor( settings )` with the default keys unless stated:

```js
it( "redacts struct keys case-insensitively and by substring", () => {
	var out = r.redactValue( { Password: "a", dbPassword: "b", API_KEY: "c", name: "ok" } )
	expect( out.Password ).toBe( "[redacted]" ); expect( out.dbPassword ).toBe( "[redacted]" )
	expect( out.API_KEY ).toBe( "[redacted]" ); expect( out.name ).toBe( "ok" )
} )
it( "walks nested structs and arrays", () => {
	var out = r.redactValue( { user: { token: "t", roles: [ { secret: "s", id: 1 } ] } } )
	expect( out.user.token ).toBe( "[redacted]" ); expect( out.user.roles[ 1 ].secret ).toBe( "[redacted]" ); expect( out.user.roles[ 1 ].id ).toBe( 1 )
} )
it( "does not modify the value it was given", () => { var given = { password: "a" }; r.redactValue( given ); expect( given.password ).toBe( "a" ) } )
it( "strips query-string values", () => {
	expect( r.redactString( "GET https://x.test/a?id=42&q=hello failed" ) ).toBe( "GET https://x.test/a?id=[redacted]&q=[redacted] failed" )
} )
it( "redacts key=value and key: value in free text", () => {
	expect( r.redactString( "login failed password=hunter2 for bob" ) ).toBe( "login failed password=[redacted] for bob" )
	expect( r.redactString( "Authorization: Bearer abc.def-123" ) ).notToInclude( "abc.def-123" )
	expect( r.redactString( "sent Bearer abc.def-123 upstream" ) ).toBe( "sent Bearer [redacted] upstream" )
} )
it( "applies redactPatterns", () => {
	var custom = new bxModules.bxMonitor.models.Redactor( { errorDetail: "redacted", redactKeys: [], redactPatterns: [ "\d{3}-\d{2}-\d{4}" ] } )
	expect( custom.redactString( "ssn 123-45-6789 on file" ) ).toBe( "ssn [redacted] on file" )
} )
it( "skips an invalid redactPattern instead of throwing", () => { /* redactPatterns: [ "(" ] → redactString( "abc" ) is "abc" */ } )
it( "stops at depth 6 and survives a circular struct", () => { /* a.self = a → no error; nesting 10 deep → "[truncated]" appears */ } )
it( "cuts strings at 8000 characters", () => { expect( len( r.redactString( repeatString( "x", 9000 ) ) ) ).toBe( 8000 ) } )
it( "errorDetail redacted", () => { /* message "token=abc" → "token=[redacted]"; context.password → "[redacted]" */ } )
it( "errorDetail full leaves everything as given", () => {} )
it( "errorDetail none blanks message, detail, stackTrace and empties context", () => {} )
```

- [ ] **Step 2:** `bash scripts/test.sh` → FAIL (class not found).
- [ ] **Step 3:** Implement. Compile patterns once in `init` with `java.util.regex.Pattern`; a pattern that fails to compile is skipped. Query strings: `([?&][^=&\s##]+)=[^&\s##"']*` → `$1=[redacted]`. Key in text: `(?i)\b(<key>)\b(\s*[=:]\s*)(?:(Bearer|Basic)\s+)?[^\s&,;"']+` → `$1$2[redacted]`. Bare scheme: `(?i)\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+` → `$1 [redacted]`.
- [ ] **Step 4:** `bash scripts/test.sh` → PASS.
- [ ] **Step 5:** Commit `Add Redactor: keys, query strings, free-text secrets, patterns`.

### Task 3: ErrorBuffer

**Files:** Create `models/ErrorBuffer.bx`. Test `tests/specs/ErrorBufferSpec.bx`.

**Interfaces:**
- Consumes: `Redactor.redactError`, `Redactor.redactString`.
- Produces:
  - `ErrorBuffer init( required struct settings, required any redactor )` (reads `maxBufferedErrors`, `maxStackFrames`, `errorDetail`)
  - `void capture( any exception, struct context = {} )`: never throws.
  - `struct drain()` → `{ errors: [ { occurredAt, fingerprint, type, message, detail, stackTrace, context } ], dropped: numeric }`; empties the buffer and zeroes the drop count.
  - `void restore( required array errors, numeric dropped = 0 )`: puts drained errors back in front of newer ones, re-applies the bound (oldest dropped and counted), adds `dropped` back.
  - `string fingerprint( required string type, required string stackTrace )`: SHA-1 hex of `type` plus the first 5 stack lines after stripping `:<digits>` from internal frames (class prefix `ortus.boxlang.`, `java.`, `javax.`, `jdk.`, `sun.`, `com.sun.`).
  - `numeric size()`
- `occurredAt` is ISO-8601 UTC (`2026-12-03T20:00:30Z`). `type` comes from `exception.type`, else the Java class name, else `"unknown"`. `stackTrace` comes from `exception.stackTrace`, cut to `maxStackFrames` lines. The fingerprint is computed from the redacted stack before `errorDetail: "none"` blanks it.

- [ ] **Step 1: Failing spec:**

```js
it( "keeps at most maxBufferedErrors, dropping the oldest and counting them", () => {
	/* maxBufferedErrors: 3; capture messages "1".."5" → drain().errors messages are [ "3", "4", "5" ], dropped is 2 */
} )
it( "drain empties the buffer and resets the drop count", () => {} )
it( "restore puts errors back ahead of newer ones and re-applies the bound", () => {
	/* max 3: capture a,b → drain → capture c,d → restore( [a,b] ) → drain: messages [ "b","c","d" ], dropped 1 */
} )
it( "fingerprint ignores line numbers in internal frames", () => {
	var one = "at ortus.boxlang.runtime.X.call(X.java:10)#chr(10)#at app.models.Feed.load(Feed.bx:22)"
	var two = "at ortus.boxlang.runtime.X.call(X.java:99)#chr(10)#at app.models.Feed.load(Feed.bx:22)"
	expect( buffer.fingerprint( "database", one ) ).toBe( buffer.fingerprint( "database", two ) )
} )
it( "fingerprint changes when an app frame's line changes, or the type does", () => {} )
it( "fingerprint only looks at the first 5 frames", () => {} )
it( "fingerprint is 40 hex characters", () => {} )
it( "captures a real caught exception with type, message and a truncated stack", () => {
	/* maxStackFrames: 5; try { throw( type = "Custom.Thing", message = "boom", detail = "why" ) } catch ( any e ) { buffer.capture( e, { route: "GET /x" } ) }
	   → type "Custom.Thing", message "boom", detail "why", context.route "GET /x", listLen( stackTrace, chr(10) ) <= 5, occurredAt matches ^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$ */
} )
it( "redacts what it stores", () => { /* message "password=hunter2" → stored message has no "hunter2"; context.token → "[redacted]" */ } )
it( "errorDetail none keeps type, fingerprint and occurredAt only", () => {} )
it( "never throws: a string, null, a struct with no keys, a java.lang.RuntimeException", () => {
	/* each capture() call runs without error and adds one entry; the string's message is the string; the Java one's type is "java.lang.RuntimeException" */
} )
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement; storage is a `java.util.ArrayDeque` guarded by a named exclusive lock with a 1 s timeout (on timeout the error is counted as dropped). **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `Add ErrorBuffer: bounded queue, fingerprints, restore after a failed send`.

### Task 4: MetricsBuffer

**Files:** Create `models/MetricsBuffer.bx`. Test `tests/specs/MetricsBufferSpec.bx`.

**Interfaces:**
- Produces:
  - `MetricsBuffer init( required struct settings )` (reads `maxRoutesPerHeartbeat`; tracks at most ten times that many routes, the rest recorded as `<other>`)
  - `void record( required string route, required numeric durationMs, boolean isError = false )`: lock-free, never throws.
  - `any take()`: returns the raw state (opaque) and starts a fresh one. `null` when nothing was recorded.
  - `void merge( required any raw )`: adds a taken state back in.
  - `struct summarize( required any raw )` → `{ count, errorCount, p50Ms, p95Ms, byRoute: [ { route, count, errorCount, p95Ms } ] }`, `byRoute` sorted by count descending, top `maxRoutesPerHeartbeat`, the rest summed into one `<other>` entry placed last.
- Bucket upper bounds in ms: `1, 2, 3, 5, 8, 10, 15, 20, 30, 50, 75, 100, 150, 200, 300, 500, 750, 1000, 1500, 2000, 3000, 5000, 7500, 10000, 15000, 30000, 60000`, plus overflow reported as `60000`. A percentile is the upper bound of the bucket holding the value at rank `ceil( p * count )`.

- [ ] **Step 1: Failing spec:**

```js
it( "take returns null when nothing was recorded", () => {} )
it( "counts requests and errors", () => { /* 3 records, 1 error → count 3, errorCount 1 */ } )
it( "computes p50 and p95 on a known set", () => {
	/* 100 records on route "GET /a": 90 at 10 ms, 5 at 100 ms, 5 at 1000 ms → p50Ms 10, p95Ms 100 */
	/* 100 records: 94 at 10 ms, 6 at 1000 ms → p95Ms 1000 */
} )
it( "reports the bucket's upper bound", () => { /* one record of 12 ms → p50Ms 15 */ } )
it( "reports per-route counts and p95, busiest first", () => {} )
it( "folds routes beyond maxRoutesPerHeartbeat into <other>", () => {
	/* maxRoutesPerHeartbeat: 2; r1 x5, r2 x4, r3 x3 (1 error), r4 x2 → byRoute is [ r1, r2, { route: "<other>", count: 5, errorCount: 1 } ] */
} )
it( "caps tracked routes in memory", () => { /* maxRoutesPerHeartbeat: 2; record 100 distinct routes once → summarize count 100, arrayLen( byRoute ) is 3 */ } )
it( "resets after take", () => { /* record, take, take → second is null */ } )
it( "merge adds a taken state back", () => { /* record 2 → raw = take(); record 3; merge( raw ) → summarize( take() ).count is 5 */ } )
it( "survives 8 threads recording 1000 each", () => { /* total count 8000 */ } )
it( "never throws on a negative or non-numeric duration", () => {} )
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement with an `AtomicReference` holding a `ConcurrentHashMap<String, AtomicLongArray>` (buckets, then count, then errors); `take()` swaps the reference. **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `Add MetricsBuffer: per-interval histograms, route cap, merge`.

### Task 5: AgentIdentity

**Files:** Create `models/AgentIdentity.bx`. Test `tests/specs/AgentIdentitySpec.bx`.

**Interfaces:**
- Produces: `AgentIdentity init( required struct settings, any log )` (reads `agentIdFile`, `serverName`, `environment`); `string get()` (cached after the first call); `string source()` → `"file"` or `"derived"`.
- Default file: `<BoxLang home>/bx-monitor/agent-id` (home from `server.boxlang.runtimeHome` or the runtime's `getRuntimeHome()`; confirm which exists). Derived id: `java.util.UUID.nameUUIDFromBytes( "<serverName>|<environment>" )`, logged at WARN once. An empty `serverName` means the hostname (`java.net.InetAddress.getLocalHost().getHostName()`, falling back to `"unknown-host"`).

- [ ] **Step 1: Failing spec:**

```js
it( "generates a UUID and writes it to agentIdFile", () => { /* temp file path; get() matches a UUID regex; fileRead( path ) is the same value; source() is "file" */ } )
it( "reuses the id on the next start", () => { /* a second AgentIdentity on the same file returns the same id */ } )
it( "creates missing parent folders", () => {} )
it( "replaces a file whose content is not a UUID", () => {} )
it( "derives a stable id when the file cannot be written", () => {
	/* agentIdFile under a path whose parent is a regular file → source() "derived"; two instances with the same serverName + environment agree; a different environment differs */
} )
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `Add AgentIdentity: stable agent id, derived when the file can't be written`.

### Task 6: Checks

**Files:** Create `models/Checks.bx`. Test `tests/specs/ChecksSpec.bx`.

**Interfaces:**
- Produces:
  - `Checks init( required struct settings )` (reads `datasources`, `datasourceCheckSql`, `diskPaths`, `diskDegradedPct`, `diskDownPct`, `checkTimeoutMs`)
  - `void register( required string name, required function check )`: the closure returns `{ status, detail }`; a later registration with the same name replaces the earlier one.
  - `array run()` → `[ { name, status, latencyMs, detail } ]`: built-ins first (`datasource:<name>`, `disk:<path>`), then custom checks by name. Never throws.
  - `string worst( required array results )` → `"ok"`, `"degraded"` or `"down"`; `"ok"` for an empty array.
  - `void shutdown()`
- Each check runs on a cached thread pool with `Future.get( checkTimeoutMs )`. A timeout reports `down` with detail `timed out after <n> ms`. A check that throws reports `down` with the exception message. A custom check returning anything but a struct with a `status` of `ok`/`degraded`/`down` reports `down` with detail `check returned an invalid result`. Detail strings are cut at 500 characters.
- Datasource check: `queryExecute( datasourceCheckSql, [], { datasource: name } )`. Disk: `java.io.File( path ).getUsableSpace() / getTotalSpace()`; a path that doesn't exist is `down`; detail `<n>% free`.

- [ ] **Step 1: Failing spec:**

```js
it( "runs no checks by default and the worst status is ok", () => {} )
it( "reports a custom check's status, detail and latency", () => {} )
it( "a check that throws is down with the message", () => {} )
it( "a check that outlives checkTimeoutMs is down", () => { /* checkTimeoutMs: 100, check sleeps 2000 → status "down", detail includes "timed out", run() returns in under 1000 ms */ } )
it( "a check returning a string or a bad status is down", () => {} )
it( "registering the same name again replaces the check", () => {} )
it( "disk check is ok for the temp directory and down for a missing path", () => {} )
it( "disk thresholds", () => { /* diskDegradedPct: 100 → "degraded"; diskDownPct: 100 → "down" for the temp directory */ } )
it( "an unknown datasource is down, not an exception", () => {} )
it( "worst picks down over degraded over ok", () => {} )
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `Add Checks: datasource, disk and custom checks with per-check timeouts`.

### Task 7: Transport and StubCollector

**Files:** Create `models/Transport.bx`, `tests/helpers/StubCollector.bx`, `examples/stub-collector.bxs`. Test `tests/specs/TransportSpec.bx`.

**Interfaces:**
- Produces:
  - `Transport init( required struct settings )` (reads `collectorUrl`, `apiKey`, `timeoutMs`)
  - `struct post( required string path, required struct payload, numeric timeoutMs = settings.timeoutMs )` → `{ status: numeric, body: string, error: string }`; `status` is `0` on any network failure or timeout, with the reason in `error`. Never throws. Sends `Content-Type: application/json` and `Authorization: Bearer <apiKey>`; connect timeout and request timeout are both `timeoutMs`. The target is `collectorUrl` with trailing slashes removed, plus `path`.
  - `StubCollector init()` on `127.0.0.1` with a random port; `string baseUrl()`; `StubCollector respond( required string path, required any answer )` where `answer` is a struct `{ status, body = "", delayMs = 0 }` or an array of them consumed one per request (the last one repeats); `array received( string path = "" )` → `[ { path, headers, body (parsed struct) } ]`; `void stop()`. Defaults: `/api/v1/register` → `200 {"serverId":"stub","heartbeatIntervalSec":30}`, `/api/v1/heartbeat` → `204`, `/api/v1/deregister` → `204`.
  - `examples/stub-collector.bxs`: starts a `HttpServer` on port `8089` (first argument overrides), prints the method, path and pretty JSON body of each request, answers as the defaults above.

- [ ] **Step 1: Failing spec:**

```js
it( "posts JSON with the bearer key", () => { /* received()[ 1 ].headers.Authorization is "Bearer k"; Content-Type starts with "application/json"; body.a is 1 */ } )
it( "returns the status and body", () => {} )
it( "joins a collectorUrl with a trailing slash or a path prefix", () => { /* collectorUrl baseUrl() & "/monitor/" → request path "/monitor/api/v1/register" */ } )
it( "returns status 0 when nothing is listening", () => { /* http://127.0.0.1:1 */ } )
it( "returns status 0 within the timeout when the collector never answers", () => { /* delayMs 3000, timeoutMs 300 → status 0, elapsed under 1500 ms */ } )
it( "returns status 0 for a malformed collectorUrl", () => { /* "not a url" */ } )
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement with `java.net.http.HttpClient`. **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `Add Transport, the stub collector helper and the example collector`.

### Task 8: Reporter

**Files:** Create `models/Reporter.bx`. Test `tests/specs/ReporterSpec.bx`.

**Interfaces:**
- Consumes: `Transport.post`, `MetricsBuffer.take/merge/summarize`, `ErrorBuffer.drain/restore`, `Checks.run/worst`, `AgentIdentity.get`.
- Produces:
  - `Reporter init( required struct settings, required any identity, required any metrics, required any errors, required any checks, required any transport, any log, string agentVersion = "0.1.0" )`
  - `numeric cycle()`: one attempt (register if not registered, else heartbeat); returns the milliseconds to wait before the next. Never throws.
  - `void start()`: idempotent; submits the loop to `executorNew( "bx-monitor", "single" )`. `void stop()`: releases the latch and deletes the executor.
  - `void deregister()`: only when registered; `transport.post( "/api/v1/deregister", { protocolVersion: 1, agentId, reason: "shutdown" }, 2000 )`.
  - `struct buildRegister()`, `struct buildHeartbeat( any rawMetrics, required struct drained, required array checkResults )`: the protocol's shapes exactly. `requests` is present only when `rawMetrics` is not null.
  - `struct state()` → `{ registered, intervalSec, failures, running }`
- Rules for `cycle()`:
  - Register `200`: read `heartbeatIntervalSec` from the body if it is a number from 5 to 3600, else keep the current one; return `intervalSec * 1000`. A non-JSON body still counts as registered.
  - Heartbeat `204` (any `2xx`): failures reset; return `intervalSec * 1000`.
  - Status `0`, `5xx` or anything unlisted: `merge` the taken metrics back, `restore` the drained errors, failures + 1; return `min( 5000 * 2^(failures-1), 300000 )`.
  - `409`: mark unregistered, register, resend the same heartbeat once. If either fails, treat as the line above.
  - `401` or `426`: log at ERROR once per run of consecutive occurrences, restore buffers, return `300000`.
  - `413`: resend with each error reduced to `occurredAt`, `fingerprint`, `type` and blank `message`/`detail`/`stackTrace`, `context: {}`. A second `413`: resend with `errors: []` and `droppedErrors` increased by their count. A third: treat as a failure without restoring the errors.
- `runtime.runtimeType`: `lambda` when env `AWS_LAMBDA_FUNCTION_NAME` is set; `miniserver`, `servlet`, `commandbox` by what the runtime exposes (decide during Task 9's runtime checks); `cli` when none of those and no web context; else `unknown`. `modules` from `getModuleList()` and `getModuleInfo( name ).version`. `jvm` from `ManagementFactory`: `MemoryMXBean` heap and non-heap, `ThreadMXBean.getThreadCount()`, `com.sun.management.OperatingSystemMXBean.getProcessCpuLoad()` (omit `processCpuLoad` when unavailable or negative).

- [ ] **Step 1: Failing spec** (real models, a `StubCollector`, `cycle()` called directly; no sleeping):

```js
it( "registers first, then sends heartbeats", () => {
	/* cycle() → received( "/api/v1/register" ) has 1; body has protocolVersion 1, agentId, name, environment, tags, host, runtime.boxlangVersion, runtime.javaVersion, runtime.os, runtime.runtimeType, modules (array), startedAt, agentVersion "0.1.0"
	   cycle() → 1 heartbeat with protocolVersion 1, agentId, sentAt, uptimeSec, status "ok", jvm.heapUsedBytes > 0, jvm.threadCount > 0, checks [], errors [], droppedErrors 0 */
} )
it( "uses the interval the collector returns", () => { /* register answers heartbeatIntervalSec 7 → cycle() returns 7000 */ } )
it( "keeps its interval when the collector returns 0, -1, 999999, text, or a non-JSON body", () => {} )
it( "leaves requests out when no request was seen, includes it when one was", () => {} )
it( "sends drained errors and the drop count, once", () => {} )
it( "status is the worst check", () => { /* a custom check returning degraded → heartbeat status "degraded" */ } )
it( "409 re-registers and resends the same heartbeat", () => { /* heartbeat answers [ 409, 204 ] → 2 registers, 2 heartbeats, the same sentAt in both, state().failures 0 */ } )
it( "backs off 5 s, 10 s, 20 s ... capped at 5 min when the collector is down", () => {
	/* transport to http://127.0.0.1:1 → cycle() returns 5000, 10000, 20000, 40000, 80000, 160000, 300000, 300000; none throws */
} )
it( "keeps errors and merges metrics across failed heartbeats", () => {
	/* registered; heartbeat answers [ 500, 500, 204 ]; record 2 requests + 1 error, cycle; record 3 requests, cycle; cycle → the accepted heartbeat has requests.count 5 and 1 error */
} )
it( "resets the backoff after a success", () => {} )
it( "401 is logged once and waits 5 min", () => { /* a fake log object counting error() calls: 3 cycles → 1 call, each returns 300000 */ } )
it( "413 resends without error bodies", () => { /* [ 413, 204 ] → second heartbeat's errors[ 1 ] has fingerprint and type, message "" */ } )
it( "a second 413 drops the errors and counts them", () => { /* [ 413, 413, 204 ] → third has errors [] and droppedErrors 1 */ } )
it( "deregister posts the reason, and does nothing when never registered", () => {} )
it( "start() returns at once and the loop reaches the collector; stop() ends it", () => {
	/* start() returns in under 200 ms; within 3 s received( "/api/v1/register" ) has 1; after stop(), state().running is false and no request arrives during the next 500 ms */
} )
```

- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS.
- [ ] **Step 5:** Commit `Add Reporter: register, heartbeat, backoff, 409/401/413 handling, deregister`.

### Task 9: Agent, module wiring, interceptors, BIFs

**Files:** Create `models/Agent.bx`, `interceptors/RuntimeListener.bx`, `interceptors/ErrorListener.bx`, `interceptors/RequestListener.bx`, `bifs/MonitorCaptureException.bx`, `bifs/MonitorRegisterCheck.bx`. Modify `ModuleConfig.bx`. Test `tests/specs/AgentSpec.bx`, extend `tests/specs/ModuleSpec.bx`.

**Interfaces:**
- Produces:
  - `Agent init( required struct settings, any log, string agentVersion = "0.1.0" )`; active only when `settings.enabled` and `len( trim( settings.collectorUrl ) )`.
  - `boolean isActive()`, `void start()`, `void shutdown()` (stop, then deregister, then `checks.shutdown()`), `void captureError( any exception, struct context = {} )` (no-op when `captureErrors` is false), `void registerCheck( required string name, required function check )`, `void requestStarted()`, `void requestEnded( string route = "", boolean isError = false )`, `void markRequestError()`, `any reporter()`.
  - Every method is a no-op when inactive and never throws.
  - `monitorCaptureException( required any exception, struct context = {} )` and `monitorRegisterCheck( required string name, required function check )`; both return nothing and do nothing when no agent exists.
- `ModuleConfig.onLoad()`: build the Agent, store it in `server.bxMonitorAgent`; when inactive log exactly one INFO line (`bx-monitor is disabled: <reason>`) and nothing else. `onUnload()`: `shutdown()` inside try/catch, remove the server key. `configure()` declares the three interceptors.
- Request timing: `requestStarted()` stores `System.nanoTime()` and `requestEnded()` reads it; where it is stored (request scope key `bxMonitorStartedAt`, or a `ThreadLocal`) is decided by Step 1. Route: the Express route pattern when the event data has one, else `<method> <script path without query string>`.

- [ ] **Step 1: Runtime checks.** With the module linked into a scratch BoxLang home, a `boxlang.json` pointing `collectorUrl` at `examples/stub-collector.bxs`, and temporary logging in the interceptors, answer the five "To verify" items in the design doc on `boxlang-miniserver` (with and without an `Application.bx`) and on `boxlang some-script.bxs`. Record the answers in the README's "How it works" section in Task 11 and adapt: start from `onLoad` if `onRuntimeStart` doesn't reach the module; record the request in `onError` if `onRequestEnd` doesn't follow it; fall back from `server` scope if it isn't writable.
- [ ] **Step 2: Failing spec** `AgentSpec.bx`:

```js
it( "is inactive without a collectorUrl, and when enabled is false", () => {} )
it( "an inactive agent does nothing and never throws", () => { /* every public method called; reporter().state().running is false */ } )
it( "times a request between requestStarted and requestEnded", () => { /* active agent against a StubCollector; requestStarted(); sleep( 20 ); requestEnded( "GET /a" ); two cycles → requests.count 1, byRoute[ 1 ].route "GET /a", p95Ms >= 20 */ } )
it( "requestEnded without requestStarted records nothing", () => {} )
it( "markRequestError makes the request count as an error", () => {} )
it( "captureError respects captureErrors: false", () => {} )
it( "shutdown sends deregister", () => {} )
```

and in `ModuleSpec.bx`:

```js
it( "exposes the BIFs and they are safe when the module is inert", () => {
	monitorRegisterCheck( "noop", () => { return { status: "ok", detail: "" } } )
	try { throw( message = "x" ) } catch ( any e ) { monitorCaptureException( e, { a: 1 } ) }
	expect( server.keyExists( "bxMonitorAgent" ) ).toBeTrue()
	expect( server.bxMonitorAgent.isActive() ).toBeFalse()
} )
```

- [ ] **Step 3:** Run → FAIL. **Step 4:** Implement. **Step 5:** Run → PASS.
- [ ] **Step 6:** Commit `Wire the module: Agent, interceptors, BIFs, onLoad/onUnload`.

### Task 10: "Never hurt the host" and the end-to-end run

**Files:** Create `tests/specs/NeverHurtSpec.bx`, `tests/helpers/BlackHole.bx`, `scripts/e2e.sh`.

**Interfaces:**
- Produces: `BlackHole init()`: a `java.net.ServerSocket` on `127.0.0.1` that accepts connections and never answers; `string baseUrl()`; `void stop()`. `scripts/e2e.sh`: builds a scratch home in `.tmp/e2e`, starts `examples/stub-collector.bxs` and `boxlang-miniserver` with the module pointed at it, requests a page, prints the collector's log, stops both; exits non-zero unless a register and a heartbeat were logged.

- [ ] **Step 1: Failing spec:**

```js
it( "start() returns in under 200 ms with the collector a black hole", () => {} )
it( "10,000 requestStarted/requestEnded pairs take under 1 s with the collector a black hole", () => {
	/* also compare with an inactive agent and print both figures; the README quotes them */
} )
it( "captureError takes under 5 ms each over 1,000 calls with the collector a black hole", () => {} )
it( "nothing thrown reaches the caller while the reporter cycles against the black hole", () => { /* timeoutMs 300; three cycle() calls → each returns a backoff delay, none throws, each takes under 1500 ms */ } )
it( "shutdown returns within 3 s with the collector a black hole", () => {} )
```

- [ ] **Step 2:** Run → FAIL (helper missing). **Step 3:** Implement the helper; fix anything the spec exposes. **Step 4:** Run → PASS.
- [ ] **Step 5:** `bash scripts/e2e.sh` → the stub collector's log shows `POST /api/v1/register` and `POST /api/v1/heartbeat` (set `heartbeatIntervalSec` to 5 in the stub's register answer for this run). Then time MiniServer startup to first successful response three times each with the module pointed at a black hole and with the module disabled; note the figures for the README.
- [ ] **Step 6:** Commit `Add the never-hurt-the-host specs and the end-to-end script`.

### Task 11: README, changelog, final pass

**Files:** Create `README.md`, `CHANGELOG.md`. Modify `box.json` (description).

- [ ] **Step 1:** README sections, in order: one paragraph that states "outbound only: no listener, no route, no inbound connection" in its first paragraph; Install; Configuration (the full settings table with defaults, the `boxlang.json` override example with `${env.BX_MONITOR_KEY:}`); What is sent (the three payloads summarised, link to `docs/PROTOCOL.md`); Redaction (the three modes, key matching by substring, what is redacted in free text, how to add patterns, one before/after example); Custom checks and manual capture (the two BIFs); How it works (background thread, backoff, buffers, the Task 9 findings); Agent id (the file, the derived fallback, and that two servers with the same name and environment then collide); Limitations (approximate percentiles, what was not verified); Running the specs.
- [ ] **Step 2:** `CHANGELOG.md` with a `0.1.0` entry.
- [ ] **Step 3:** `bash scripts/test.sh` → PASS in both homes; `bash scripts/e2e.sh` → PASS.
- [ ] **Step 4:** Commit `Add the README and changelog`.
