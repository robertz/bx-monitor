# Changelog

## 0.1.0 - unreleased

First version.

- Registers with a collector on runtime start, sends a heartbeat every interval and deregisters on shutdown, over wire protocol v1 (`docs/PROTOCOL.md`).
- Heartbeats carry JVM metrics, datasource / disk / custom health checks, per-route request counts and percentiles, and redacted errors.
- `monitorCaptureException()` and `monitorRegisterCheck()`.
- Redaction by key, query string, `key=value` in text, Bearer tokens and custom patterns; `errorDetail` of `full`, `redacted` or `none`.
- Exponential backoff when the collector is unreachable; handling for `409`, `401`, `426` and `413`.
- BoxExpress (boxlang-express 0.2.31+): requests are recorded from `onExpressRequestEnd` under their route pattern with BoxExpress's own duration, and errors captured from `onExpressError`.
- A JVM shutdown hook sends the goodbye when a process is stopped without unloading its modules.
- Inert when disabled, or when `collectorUrl` is empty, unresolved or not an http(s) URL.
