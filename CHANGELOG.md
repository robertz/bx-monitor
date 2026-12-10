# Changelog

**Unreleased**

- BoxExpress `app.schedule()` jobs are counted and timed like scheduled tasks, under the scheduler name `BoxExpress`, and a job that throws is reported as an error with `{ scheduler, task }` as its context. They fire none of BoxLang's scheduler events, so until now they weren't seen at all. Needs boxlang-express 0.2.33 or later; on an older one nothing changes.
- No protocol change: the runs arrive in the existing `tasks` field.

**0.5.0**

- Threads: each heartbeat counts the JVM's threads by state, and a deadlock is reported once as an error of type `bx-monitor.Deadlock` naming the threads in it. BoxLang's own `lock` is seen.
- The machine: load average, processors, memory, open files against their limit, and a container's memory limit and use.
- Connection pools: active, idle, waiting and maximum connections of every datasource that has run a query.
- Failed queries: counted per datasource and listed with their SQL and the database's message, literals removed. Transactions rolled back are counted.
- Requests answered with `4xx` and `5xx` are counted, in all and per route.
- Log volume: warnings and errors written with `writeLog()` or `bx:log` are counted per log (`captureLogs`); no line is sent.
- Configuration fingerprint: hashes of the runtime configuration, each of its sections and the JVM arguments, and the timezone, go with registration (`configFingerprint`), so a collector can show which server is configured differently.
- Thread dump on request: a collector can answer a heartbeat with `{ "requests": [ "threadDump" ] }` and gets every thread's stack with the next one (`allowThreadDump`). The module still only makes outbound requests.
- Fixed: a scheduled task's exception that the runtime hands over wrapped in "Error invoking Callable" is reported as the task's own.
- Every new protocol field is optional and `protocolVersion` stays 1.

**0.4.0**

- Outbound HTTP calls: every call the app makes with BoxLang's HTTP client is counted and timed per host (`captureHttp`), a `5xx` or a call that got no answer counting as an error. A call slower than `slowHttpMs` (1000) is listed with its host, method, path and status; the query string and headers are never sent.
- Scheduled tasks: each task's runs are counted and timed per scheduler and task (`captureTasks`), and a run that throws is reported as an error with the scheduler and task as its context.
- The protocol's new `http` and `tasks` fields are optional and `protocolVersion` stays 1.
- The package is now private on ForgeBox as `bx-monitor@robertz`; the public `bx-monitor` stays at 0.3.0.

**0.3.0**

- Slowest requests: a request slower than `slowRequestMs` (1000) is listed by itself, with its status and database time.
- Requests in flight: each heartbeat says how many requests are running and the route and age of the oldest.
- Stuck requests: a request still running after `longRequestMs` (30000) is reported once as an error of type `bx-monitor.LongRequest`, with the stack of its thread.
- Database time: queries are counted and timed per datasource and per route (`captureQueries`), and a query slower than `slowQueryMs` (500) is listed with its SQL, literals removed.
- Garbage collection count and time since the last heartbeat, and heap pool usage.
- `appVersion`: sent with registration, so a collector can mark where a new version started.
- BoxExpress: `onExpressRequestStart` is now listened to, to know which requests are running.
- Fixed: a BoxExpress error whose request never ended was held for ever instead of being reported after ten seconds.
- The protocol's new fields are all optional and `protocolVersion` stays 1; a collector that predates them ignores them.

**0.2.2**

- `ignoreRoutes`: routes whose requests are left out of the request counts and percentiles. A response that stays open (a server-sent event stream) was timed like any other request, so one open stream could set the whole server's p95 to 60 seconds.

**0.2.1**

- CommandBox: the agent id is kept in the server's folder (`~/.CommandBox/server/<id>-<name>/bx-monitor/agent-id`) instead of the BoxLang version's folder inside it, so upgrading BoxLang no longer makes the server look new to the collector. An id kept in a version's folder is carried over.

**0.2.0**

- ColdBox: a request is named by the route pattern that matched (`GET /users/:id`), and an exception ColdBox's own handler caught is reported and counts the request as an error. A ColdBox request answered with `5xx` counts as an error. Verified on CommandBox 6.3.5 with BoxLang 1.20.0.

**0.1.1**

- BoxExpress: an error whose request was answered with a `4xx` is no longer reported. The error waits for its request's end event; one whose request never ends is reported after ten seconds.

**0.1.0**

First version.

- Registers with a collector on runtime start, sends a heartbeat every interval and deregisters on shutdown, over wire protocol v1 (`docs/PROTOCOL.md`).
- Heartbeats carry JVM metrics, datasource / disk / custom health checks, per-route request counts and percentiles, and redacted errors.
- `monitorCaptureException()` and `monitorRegisterCheck()`.
- Redaction by key, query string, `key=value` in text, Bearer tokens and custom patterns; `errorDetail` of `full`, `redacted` or `none`.
- Exponential backoff when the collector is unreachable; handling for `409`, `401`, `426` and `413`.
- BoxExpress (boxlang-express 0.2.31+): requests are recorded from `onExpressRequestEnd` under their route pattern with BoxExpress's own duration, and errors captured from `onExpressError`.
- A JVM shutdown hook sends the goodbye when a process is stopped without unloading its modules.
- A `4xx` the protocol doesn't name discards that heartbeat's errors and request stats; they are no longer resent forever.
- What a heartbeat took from the buffers is put back when building it fails.
- The collector is logged without credentials or a query string, and plain `http://` to another machine logs a warning.
- `modules[].name` in register is the name a module is installed under (`bx-mysql`), not its mapping.
- The wait between heartbeats allows for the time the last one took.
- A datasource the checks cannot see says so in its detail.
- Inert when disabled, or when `collectorUrl` is empty, unresolved or not an http(s) URL.
