# bx-monitor

A BoxLang module that reports a server's health to a collector **you** host. It is **outbound only**: it opens no listener, adds no route and accepts no inbound connection. It makes POSTs to the one URL you configure (use `https://`), and that is all the network it uses. Everything it sends is documented in [docs/PROTOCOL.md](docs/PROTOCOL.md), and you can print it yourself with the [stub collector](#see-exactly-what-is-sent) before pointing it at anything real.

It works in any BoxLang runtime (MiniServer, CommandBox, CLI, servlet, Lambda) because it pushes: only the collector has to be reachable, so servers behind NAT or a tunnel need nothing opened.

What it reports:

- **Registration** on startup: server name, environment, tags, host name, BoxLang / Java / OS versions, installed modules.
- **A heartbeat** every 30 seconds (the collector can change the pace): JVM memory, thread count and CPU, the result of each health check, request counts and timings per route, and errors since the last heartbeat, redacted.
- **A goodbye** on graceful shutdown, so a dashboard can tell "stopped" from "lost".

The collector is a separate project (`bx-monitor-collector`). Anything that speaks the protocol will do.

## Requirements

BoxLang 1.19.0 or later. No other dependencies.

## Install

The module is installed from [GitHub](https://github.com/robertz/bx-monitor). It goes in a folder named `bx-monitor` inside the `modules` folder of your BoxLang home: `~/.boxlang/modules` unless you have set another, and under CommandBox the server's own home. The [releases](https://github.com/robertz/bx-monitor/releases) list the versions; each is a tag (`v0.6.0`).

With git:

```bash
git clone --depth 1 --branch v0.6.0 https://github.com/robertz/bx-monitor.git ~/.boxlang/modules/bx-monitor
```

Without git, from the release's source archive:

```bash
mkdir -p ~/.boxlang/modules/bx-monitor
```

```bash
curl -sL https://github.com/robertz/bx-monitor/archive/refs/tags/v0.6.0.tar.gz | tar -xz --strip-components 1 -C ~/.boxlang/modules/bx-monitor
```

Restart BoxLang afterwards; a module is loaded when the runtime starts. To move a git install to another version:

```bash
git -C ~/.boxlang/modules/bx-monitor fetch --depth 1 origin tag v0.6.0
```

```bash
git -C ~/.boxlang/modules/bx-monitor checkout v0.6.0
```

The checkout also holds the specs, scripts and docs. BoxLang loads only `ModuleConfig.bx` and what it names, so they do no harm; delete `tests` and `scripts` if you want them gone.

`box install robertz/bx-monitor#v0.6.0` is not recommended: CommandBox installs it into whichever BoxLang home it finds, under a folder named after the package rather than `bx-monitor`.

Installed but not configured, the module logs one line (`bx-monitor is disabled: no collectorUrl is set`) and does nothing else.

## Configuration

Settings go in `boxlang.json` under `modules.bxMonitor.settings`:

```json
{
    "modules": {
        "bxMonitor": {
            "settings": {
                "collectorUrl": "${env.BX_MONITOR_URL}",
                "apiKey": "${env.BX_MONITOR_KEY}",
                "serverName": "feedhouse-prod",
                "environment": "production",
                "tags": [ "boxexpress", "docker" ],
                "datasources": [ "main" ],
                "diskPaths": [ "/" ]
            }
        }
    }
}
```

Use `${env.NAME}` or `${env.NAME:default}` with a non-empty default. BoxLang 1.19 leaves `${env.NAME:}` (an empty default) and an unset `${env.NAME}` in place as literal text. bx-monitor treats a `collectorUrl` that still contains `${` as not configured and says so in the log, so a missing variable disables reporting rather than breaking anything.

| Setting | Default | What it does |
|---|---|---|
| `enabled` | `true` | `false` makes the module inert. |
| `collectorUrl` | `""` | Base URL of your collector, for example `https://monitor.example.com`. A path prefix is kept. Empty, unresolved or not `http(s)` means inert. Plain `http://` to anything but this machine logs a warning at load: the key and the data would cross the network unencrypted. |
| `apiKey` | `""` | Sent as `Authorization: Bearer <apiKey>`. |
| `serverName` | `""` | Name shown by the collector. Empty means the host name. |
| `environment` | `"production"` | Free text. |
| `tags` | `[]` | Free text labels. |
| `appVersion` | `""` | The version of your app, however you name it (a release, a git sha; `${env.GIT_SHA}` works). Sent with registration so the collector can mark where a new version started. |
| `heartbeatIntervalSec` | `30` | Used until the collector's register response sets its own. 5 to 3600 seconds from either; anything else means 30. |
| `timeoutMs` | `5000` | Connect and read timeout for a call to the collector; a call is abandoned outright after twice this. 250 to 120000; anything unusable means 5000. |
| `datasources` | `[]` | Names of datasources defined in `boxlang.json` to ping before each heartbeat. |
| `datasourceCheckSql` | `"SELECT 1"` | The ping. |
| `diskPaths` | `[]` | Paths whose free space is checked. |
| `diskDegradedPct` | `10` | Below this percentage free the check is `degraded`. |
| `diskDownPct` | `3` | Below this percentage free the check is `down`. |
| `checkTimeoutMs` | `5000` | Each check's own time limit. |
| `captureErrors` | `true` | `false` reports no errors at all. |
| `errorDetail` | `"redacted"` | `"full"`, `"redacted"` or `"none"`. See [Redaction](#redaction). |
| `redactKeys` | `password`, `passwd`, `secret`, `token`, `apikey`, `api_key`, `authorization`, `cookie`, `session`, `ssn` | Names whose values are never sent. |
| `redactPatterns` | `[]` | Extra regular expressions (Java syntax); every match becomes `[redacted]`. |
| `maxStackFrames` | `40` | Stack traces are cut to this many lines. |
| `maxBufferedErrors` | `500` | Errors held between heartbeats. When full, the oldest is dropped and counted. |
| `maxRoutesPerHeartbeat` | `50` | The busiest routes are listed; the rest are summed as `<other>`. |
| `ignoreRoutes` | `[]` | Routes whose requests are not counted or timed, by the name the dashboard shows (`"GET /events"`; letter case is ignored). For a response that stays open, such as a server-sent event stream: its minutes-long duration would otherwise become the server's p95. Errors on these routes are still reported. |
| `slowRequestMs` | `1000` | A request slower than this is listed by itself (route, duration, status, database time), up to five per heartbeat. `0` lists none. |
| `longRequestMs` | `30000` | A request still running after this long is reported once, as an error of type `bx-monitor.LongRequest` whose stack trace is where the request is. `0` never reports one. |
| `captureQueries` | `true` | `false`: queries are not counted or timed. |
| `slowQueryMs` | `500` | A query slower than this is listed by itself with its SQL, literals removed, up to five per heartbeat. `0` lists none. |
| `captureHttp` | `true` | `false`: the HTTP calls the app makes are not counted or timed. |
| `slowHttpMs` | `1000` | An outbound HTTP call slower than this is listed by itself (host, method, path, status), up to five per heartbeat. `0` lists none. |
| `captureTasks` | `true` | `false`: scheduled task runs are not counted or timed, and a task that throws is not reported. |
| `captureLogs` | `true` | `false`: the warnings and errors the app logs are not counted. |
| `configFingerprint` | `true` | `false`: no hashes of the configuration go with registration. |
| `allowThreadDump` | `true` | `false`: the collector cannot ask for a thread dump. With `errorDetail: "none"` it cannot either. |
| `agentIdFile` | `""` | Where the agent id is kept. Empty means `<BoxLang home>/bx-monitor/agent-id`, or under CommandBox the server's folder (see [Agent id](#agent-id)). |

## See exactly what is sent

`examples/stub-collector.bxs` is a stand-in collector that prints every request it receives:

```bash
boxlang examples/stub-collector.bxs 8089 5
```

Set `collectorUrl` to `http://127.0.0.1:8089`, start your server, and read the output. The second argument is the heartbeat interval the stub asks for, in seconds.

The three payloads, in full, are in [docs/PROTOCOL.md](docs/PROTOCOL.md). In short:

| Call | When | Contains |
|---|---|---|
| `POST /api/v1/register` | Startup, and when the collector no longer knows this server | agent id, name, environment, tags, host name, BoxLang / Java / OS versions, runtime type, module names and versions, start time, and `appVersion` when set |
| `POST /api/v1/heartbeat` | Every interval | uptime, JVM heap / non-heap / threads / CPU, check results, request counts and percentiles per route (only when requests were seen), errors, count of dropped errors; garbage collections and heap pools; requests in flight; the slowest requests; query counts and time per datasource and per route, and the slowest queries |
| `POST /api/v1/deregister` | Graceful shutdown | agent id and `"reason": "shutdown"` |

What is never sent: request or response bodies, headers, cookies, form fields, query strings, session or application data, environment variables, source code. A query's parameter values are never read. The SQL of a slow query is sent as it was written, with every single-quoted string and number replaced by `?` (see [Slow requests, stuck requests and database time](#slow-requests-stuck-requests-and-database-time)). An error's context holds the route and HTTP method and nothing else, unless you add to it yourself with `monitorCaptureException()`.

Two things are sent as they are, in every mode: **route names** (the HTTP method and script path, or BoxExpress's route pattern) and an error's **type**. If your URLs carry a secret in the path itself, it will appear in the route.

## Redaction

Errors and failing health checks are where application data could leak, so their text is redacted before it leaves. `errorDetail` chooses how much is sent:

| `errorDetail` | Sent for each error |
|---|---|
| `"redacted"` (default) | type, fingerprint, time, and the message, detail, stack trace and context after redaction |
| `"none"` | type, fingerprint and time only. Message, detail and stack trace are empty, context is `{}` |
| `"full"` | everything as it was thrown, **unredacted**. Stack traces are still cut to `maxStackFrames` |

In `"redacted"` mode:

- **Struct keys.** In the error's context, any key that contains a `redactKeys` entry has its value replaced with `[redacted]`, at any depth. Letter case, hyphens and underscores are ignored and matching is by substring, so `dbPassword`, `X-Api-Key` and `api_key` are all caught. So is `sessionCount`: over-redacting is the intended failure mode.
- **Credentials in URLs.** `jdbc:mysql://admin:hunter2@db/app` becomes `jdbc:mysql://[redacted]@db/app`.
- **Query strings.** Every value after `?` or `&` is replaced: `/a?id=42&q=x` becomes `/a?id=[redacted]&q=[redacted]`.
- **`key=value` and `key: value` in text**, for every `redactKeys` entry in any of those spellings, including JSON (escaped or not) and `Authorization` headers with their scheme. A `Cookie` header is removed to the end of its line.
- **Bearer tokens** anywhere in text.
- **Your own patterns.** Each `redactPatterns` entry is applied to the message, detail, stack trace and every string in the context. A pattern that doesn't compile is skipped.

For example, this error

```text
message: login failed password=hunter2 for bob
detail:  GET /login?email=bob@example.com&next=/home
context: { route: "POST /login", apiToken: "abc123" }
```

is sent as

```text
message: login failed password=[redacted] for bob
detail:  GET /login?email=[redacted]&next=[redacted]
context: { route: "POST /login", apiToken: "[redacted]" }
```

A health check's `detail` gets the same treatment: the message of a check that throws (a JDBC driver's, say) is redacted, and with `errorDetail: "none"` it is replaced by `check failed`.

Limits worth knowing: redaction is pattern matching. A secret in free text with no recognisable key next to it (`the code is 8841`), or next to a key but without `=` or `:` (`with password 'hunter2'`, `<password>hunter2</password>`), is not caught unless a `redactPatterns` entry matches it. If that worries you, use `errorDetail: "none"`. A context is copied six levels deep and 500 values in all; the rest is replaced with `[truncated]`. Message, detail and stack trace are each cut at 8000 characters, in every mode.

The **fingerprint** groups repeats of the same error: a SHA-1 of the exception type and the first five application frames of its stack. Runtime, JDK and web-server frames are skipped (every `throw` shares them); when a stack has no application frames, they are used without line numbers.

## Health checks

Built in: one check per `datasources` entry (`datasource:<name>`) and per `diskPaths` entry (`disk:<path>`). Add your own from anywhere in your app:

```js
monitorRegisterCheck( "queue", () => {
	var waiting = queueDepth()
	return { status: waiting < 100 ? "ok" : "degraded", detail: "#waiting# waiting" }
} )
```

The function returns `{ status: "ok" | "degraded" | "down", detail: "" }`. A check that throws, returns anything else, or runs past `checkTimeoutMs` is reported `down`. A check that is still running from the previous heartbeat is not started again. The heartbeat's overall `status` is the worst check; with no checks it is `ok`.

Checks run on a background thread, outside your application, so a datasource that only your `Application.bx` defines can't be found there by name, neither by `datasources` nor by a check of your own. Hand the check the definition instead:

```js
var definition = getApplicationMetadata().datasources.main
monitorRegisterCheck( "datasource:main", () => {
	queryExecute( "SELECT 1", [], { datasource: definition } )
	return { status: "ok", detail: "" }
} )
```

## Reporting an error you caught

Unhandled request errors are captured automatically. For one you handled yourself:

```js
try {
	syncFeeds()
} catch ( any e ) {
	monitorCaptureException( e, { job: "syncFeeds" } )
}
```

Both functions do nothing when the module is disabled and never throw, whatever they are given (a context that isn't a struct is sent as `{ value: ... }`), so you can leave the calls in place everywhere, including inside `catch` blocks.

## Slow requests, stuck requests and database time

Percentiles say that something was slow. These say what.

- **Slowest requests.** A request slower than `slowRequestMs` is listed in the next heartbeat with its route, duration, status and the time it spent in queries. At most five per heartbeat, the slowest ones.
- **Requests in flight.** Each heartbeat says how many requests have started and not ended, and the route and age of the oldest. A server that has hung shows it here, before any request ends.
- **A stuck request.** A request still running after `longRequestMs` is reported once, as an error of type `bx-monitor.LongRequest`. Its stack trace is where the request's thread was when the heartbeat was built, so the collector groups requests stuck in the same place. The stack is read from the reporting thread; the request is not interrupted or slowed. Put a route that is meant to stay open (a server-sent event stream) in `ignoreRoutes`.
- **Database time.** Every query the runtime runs is counted and timed, by datasource. A query run during a request adds to that request's route, so the dashboard can say how much of a route's time is the database. A datasource defined in the call rather than by name is `<inline>`. A query of queries is not counted.
- **Slowest queries.** A query slower than `slowQueryMs` is listed with its datasource, duration, the route that ran it, and its SQL.
- **Garbage collection.** Each heartbeat carries the number of collections and the time they took since the last one, and how full each heap pool is.
- **App version.** Set `appVersion` and the collector can show where on a chart a new version started.

What is sent of a query: the SQL **as your code wrote it**, never with parameter values (`:id` and `?` stay as they are), and with every single-quoted string and every number replaced by `?`, cut to 500 characters. `WHERE email = 'bob@example.com' AND id = 42` leaves as `WHERE email = ? AND id = ?`. Table and column names are sent. With `errorDetail: "none"` no SQL is sent at all, only the datasource and the time. One thing is not caught: MySQL accepts a string in double quotes (`WHERE email = "bob@example.com"`), and a double-quoted value is left alone because everywhere else it is a column name. If your SQL has those, use `slowQueryMs: 0` or `errorDetail: "none"`.

## Outbound HTTP calls and scheduled tasks

What a server does besides answering its own requests.

- **Outbound HTTP calls.** Every call made with BoxLang's HTTP client (`bx:http`, `http()`) is counted and timed by the host it went to, with the port when the URL names one. A `5xx` answer, a refused connection and a timeout count as errors; a `4xx` does not. A call slower than `slowHttpMs` is listed with its host, method, path, status, duration and the route that made it. Calls made with a Java client directly are not seen.
- **Scheduled tasks.** Each run of a task in a BoxLang scheduler is counted and timed, by scheduler and task name: runs, failed runs, total and longest time, and when it last ran. A run that throws is also reported as an error, with the task's own exception and `{ scheduler, task }` as its context, so a task that fails on every run reports an error on every run. The collector can tell a task that has stopped running from one that last ran on another server. BoxExpress `app.schedule()` jobs are counted the same way under the scheduler name `BoxExpress`, by job name (its `name` option, so name your jobs); this needs boxlang-express 0.2.33 or later, whose job events are the only way to see them.

What is sent of a call: the host, the method, the status, the time, and the path. Never the query string, a header, a body, or a user name and password written into the URL. The path is sent as it was called, so an id in it (`/v1/users/7`) is sent; it is cut to 200 characters and left out entirely with `errorDetail: "none"`.

## Diagnosing a server

What tells you why a server is slow or not answering.

- **Threads.** Each heartbeat counts the JVM's threads by state: runnable, blocked, waiting, timed waiting, with the peak and the daemon count. Many blocked threads is a lock everyone is queuing for.
- **Deadlocks.** Threads that wait on each other for ever are reported once, as an error of type `bx-monitor.Deadlock` that names them and shows where each is. BoxLang's own `lock` is seen, not only Java locks. The count stays in every heartbeat for as long as the deadlock lasts.
- **The machine.** Load average, processors, total and free memory, open files against their limit, and system CPU. In a container, its memory limit and use (cgroup v1 and v2), which the heap figures do not show. Each is left out where the platform does not give it.
- **Connection pools.** For every datasource that has run a query: connections in use, idle, the pool's maximum, and how many threads are waiting for one. Threads waiting with the pool at its maximum is a server that hangs with an idle CPU.
- **Failed queries.** A query the database refused is counted per datasource and listed with its SQL and what the database said, whether or not the app caught the exception. Transactions rolled back are counted.
- **How requests were answered.** `4xx` and `5xx` answers are counted, in all and per route, so a scanner or a broken client can be told from a failing server.
- **Log volume.** Warnings and errors written with `writeLog()` or `bx:log` are counted per log name. A line a logger writes directly (the runtime's own logging) is not announced by BoxLang and is not counted.
- **Configuration fingerprint.** Registration carries a hash of the runtime configuration, one per section of it (`datasources`, `caches`, `modules`, …), one of the JVM arguments, and the timezone. Two servers that should be the same and are not differ in a hash, and the section says where.
- **A thread dump when the collector asks.** A collector can answer a heartbeat by asking for one; it goes out with the next heartbeat, once. The module still opens no listener: the request rides on the answer to a request the module made.

What is sent, and what is not:

- A failed query's SQL is treated like a slow query's. The database's message has every quoted string and number replaced by `?` (`Duplicate entry 'bob@example.com'` leaves as `Duplicate entry ?`), then goes through the redaction settings. With `errorDetail: "none"` neither is sent.
- Of a log line only its level and log name are read. The text is never sent.
- The fingerprint is hashes only (16 hexadecimal characters of a SHA-256). No setting's value leaves the server, but someone who can guess a whole section's content can confirm the guess, so set `configFingerprint: false` if that matters to you. A section that holds a path or a port differs between servers that are otherwise the same.
- A thread dump is thread names, states, lock names and stack frames: no variable's value. It is at most 300 threads and about 250,000 characters, each stack cut to `maxStackFrames`.

## How it works

- **One background thread** runs the reporting loop, and no request thread ever touches the network. `onRuntimeStart` starts the loop. The module's `onUnload`, or a JVM shutdown hook when the process is stopped by a signal without unloading its modules (a BoxExpress app), stops it, waits up to a second for a cycle that is under way, and sends the goodbye with a 2 second limit; nothing is sent after the goodbye.
- **Your request threads only write to memory.** The runtime's `onRequestStart` / `onRequestEnd` / `onError` events (reading ColdBox's request context when there is one), or BoxExpress's `onExpressRequestEnd` / `onExpressError` in a BoxExpress app, add to a per-route histogram and a bounded error queue. Every one of those calls is wrapped so nothing it does can throw into your app. Redacting and fingerprinting an error happens later, on the background thread.
- **Bounded memory.** Request timings are a fixed-size histogram per route, never a list of requests. At most ten times `maxRoutesPerHeartbeat` routes are tracked; more are counted as `<other>`. At most `maxBufferedErrors` errors are held.
- **Collector down?** The wait between attempts doubles from 5 seconds to a 5 minute cap. Request stats for the missed intervals are merged into the next heartbeat that gets through; errors wait in their queue. Your app is not told and does not notice.
- **Collector answers** `409` (it no longer knows this server): register again, resend. `401` or `426`: logged once at ERROR, then retried every 5 minutes. `413`: resent without error bodies, then without errors.

### What it costs

Measured on BoxLang 1.19.0 MiniServer on an Apple-silicon Mac with `scripts/measure-overhead.sh` (three runs each after a warm-up; 300 requests per run) and `tests/specs/NeverHurtSpec.bx`. The "black hole" is a collector that accepts the connection and never answers, the worst case.

| | Not installed | Installed, disabled | Reporting to a black hole |
|---|---|---|---|
| Launch to first answered request | 682–742 ms | 744–772 ms | 812–843 ms |
| Mean request time (trivial page, over loopback) | 1.03–1.17 ms | 1.08–1.14 ms | 1.40–1.52 ms |

So installing the module adds roughly 50 ms to startup when it is disabled and 100 to 130 ms when it reports (BoxLang loading the module and its classes), and a dead collector adds nothing a request waits on. In-process, timing a request takes about 45 microseconds and capturing an error about 0.4 ms (the redaction itself happens later, on the background thread). The request means above differ by less than the run-to-run noise of the measurement, so read them as "a fraction of a millisecond at most", not as exact figures. The first start after installing or upgrading is slower by a few hundred milliseconds while BoxLang compiles the module.

### Verified on a real runtime

On BoxLang 1.19.0 (`scripts/e2e.sh` runs this against MiniServer):

- `onRuntimeStart` reaches the module, and the request and error events fire on MiniServer with and without an `Application.bx`.
- `onError` is not followed by `onRequestEnd`, so a failed request is recorded from `onError`.
- CLI scripts also announce request events; they are not counted as requests.
- Listening for BoxExpress's events when BoxExpress isn't installed is harmless.
- Outbound calls and scheduled tasks arrive from MiniServer: a `bx:http` call that was answered and one that was refused, and a scheduler's tasks with the exception of the one that throws. A refused call fires `onHTTPError` and not `onHTTPResponse`. Not yet run under CommandBox.
- Thread states, the machine's figures, the fingerprint, log counts, `4xx` counts and a thread dump the stub collector asked for arrive from MiniServer. A deadlock between two BoxLang `lock`s is found by the JVM's own detection.
- On boxlang-express 0.2.33 (`scripts/e2e-boxexpress.sh`): requests arrive under their route pattern, concurrent ones are all counted, thrown errors arrive redacted, and `SIGTERM` sends the goodbye. Outbound calls, a scheduler's task runs and `app.schedule()` job runs (a failing job's exception redacted) arrive too, a slow call under the route pattern of the request that made it. With bx-derby installed: the connection pool of an inline datasource, a failed query with its literals removed, and a rolled-back transaction.
- On CommandBox 6.3.5 with BoxLang 1.20.0 and a ColdBox 8.2 app: `runtimeType` is `commandbox`, registration, heartbeats and checks arrive, requests arrive under their ColdBox route pattern, errors ColdBox's handler caught arrive redacted, and `box server stop` sends the goodbye.

## BoxExpress

A [BoxExpress](https://github.com/robertz/boxlang-express) request never fires the runtime's request events, so the module listens to the lifecycle events BoxExpress announces from 0.2.31 on. Nothing needs configuring: install both modules and set `collectorUrl`. On an older BoxExpress the server still registers and sends heartbeats, without request stats or automatic error capture.

- A request is named by its route pattern (`GET /feeds/:id`), never its path, so ids don't multiply routes. One that matched no route (a `404`, a static file, a rate-limit `429`) is `GET <unmatched>`.
- The duration is the one BoxExpress measured, the same figure as its access log.
- A request counts as an error when the status sent is 500 or above.
- An error is reported unless the request it belongs to was answered with a `4xx`. A handler that throws a "not found" or a validation error for your error handler to turn into a `404` or a `400` is the app saying no, not the app failing, so nothing is sent for it; the request is still counted, by its status. To report one of those anyway, call `monitorCaptureException()` in the error handler. An error whose request never ends (one thrown in a WebSocket route's `use` middleware) is reported about ten seconds later. An error raised after the response went out (a client that hung up mid-download arrives this way) has `responseSent: true` in its context.
- WebSocket upgrades and messages announce no request events, so they are not counted.

## ColdBox

ColdBox sends every request through one template and answers exceptions with its own handler, so the runtime's `onError` never sees them. When ColdBox has handled a request, the module reads what it leaves in the request scope at `onRequestEnd` instead. Nothing needs configuring.

- A request is named by the route pattern that matched (`GET /users/:id`), not its path. A route from a module carries the module's name: `GET /api/:id [cbapi]`. A request no route pattern matched (the default event at `/`, or `index.bxm?event=...`) keeps the script path, `GET /index.bxm`.
- An exception ColdBox's handler caught (`prc.exception`) is reported, redacted, with the route and method as its context, and the request counts as an error.
- A request answered with a status of 500 or above also counts as an error, with or without an exception.
- An error your exception handler itself throws reaches the runtime's `onError` as before, under the script path.

## Agent id

The collector knows a server by an agent id, a UUID generated on first start and kept in `agentIdFile` so it survives restarts. Deleting the file makes the server look new.

Under CommandBox the BoxLang home sits in a folder named after the BoxLang version (`~/.CommandBox/server/<id>-<name>/boxlang-1.20.0.64/WEB-INF/boxlang`), which a BoxLang upgrade replaces. So there the default file is one level above it, in the server's own folder: `~/.CommandBox/server/<id>-<name>/bx-monitor/agent-id`. An upgrade keeps the id; `box server forget` deletes it. An id that 0.2.0 or earlier kept in a version's folder is carried over on first start.

Where the file can't be written (Lambda, a read-only filesystem), the id is derived from `serverName` and `environment` instead, and the module logs that it did so. That id is stable but not unique: **two servers with the same name and environment will share it** and appear as one. Give them different names, or point `agentIdFile` at somewhere writable.

On an ephemeral filesystem that is writable (most containers), the file is written but gone with the container, so every new container registers as a new server and the old one shows as lost. Mount `agentIdFile` on a volume to keep one identity.

## Limitations

- p50 and p95 are the upper bound of a histogram bucket (a 12 ms request reports as 15 ms), not exact values.
- A stuck request is noticed when a heartbeat is built, so one that passes `longRequestMs` is reported up to one interval later. Outside BoxExpress, a request in flight is named by its method and script (`GET /index.bxm`), since its route is only known when it ends.
- A query is added to a request only when it runs on the request's own thread; one run in a `thread` block or with `runAsync` is counted for the server and not for the route. A query that throws is not counted.
- Requests in flight and stuck requests need the request's start to be announced: the runtime's `onRequestStart`, or BoxExpress 0.2.31+.
- Outside BoxExpress and ColdBox, a route is the HTTP method and script path (`GET /index.bxm`), so an app that puts ids in the path produces many routes; the route cap keeps that bounded.
- A request for a missing template raises `onError` in BoxLang, so it is counted and reported as an error.
- Datasource checks run on a background thread, outside any application, so only datasources defined in `boxlang.json` can be checked. One defined only in an `Application.bx` reports `down` with a detail saying so (checked on MiniServer). See [Checks](#checks) for how to check one of those.
- A `4xx` the protocol doesn't name (a `400`, say) means the collector will never take that heartbeat, so its errors and request stats are discarded, the errors are counted in the next `droppedErrors`, and a WARN line carries the collector's answer. `408`, `429` and `5xx` are retried with the data kept.
- If building a heartbeat fails, what was taken from the buffers is put back; after three failures in a row it is discarded instead, in case that data is the cause.
- A short CLI script registers on every run. Set `enabled` to `false` for CLI use if that is noise.
- `runtimeType` is `miniserver`, `commandbox`, `cli`, `servlet`, `lambda` or `unknown`. Only `miniserver`, `commandbox` and `cli` have been checked on a real runtime.
- Other servlet containers and Lambda have not been tested.

## Development

```bash
box install
bash scripts/test.sh
bash scripts/e2e.sh
```

`box install` fetches what the specs need (TestBox and `bx-compat-cfml`) with [CommandBox](https://commandbox.ortusbooks.com/). Every pull request and every push to `main` runs the specs and `scripts/e2e.sh` on GitHub Actions (`.github/workflows/ci.yml`), on Linux with BoxLang 1.19.0. The specs that time the module give themselves more room there (`BX_MONITOR_SPEC_SLOWDOWN`).

`scripts/test.sh` runs the TestBox specs twice, in a plain BoxLang home and in one with `bx-compat-cfml`. `scripts/e2e.sh` installs this checkout into a scratch home, runs MiniServer against the stub collector, and fails unless a register, a heartbeat and a deregister arrived and no secret from a deliberately failing request did. `scripts/e2e-boxexpress.sh` does the same with a BoxExpress app, from a boxlang-express checkout beside this one (or `BOXEXPRESS_DIR`).

## License

MIT
