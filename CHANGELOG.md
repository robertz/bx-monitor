# Changelog

## 0.1.0 - unreleased

First version.

- Registers with a collector on runtime start, sends a heartbeat every interval and deregisters on shutdown, over wire protocol v1 (`docs/PROTOCOL.md`).
- Heartbeats carry JVM metrics, datasource / disk / custom health checks, per-route request counts and percentiles, and redacted errors.
- `monitorCaptureException()` and `monitorRegisterCheck()`.
- Redaction by key, query string, `key=value` in text, Bearer tokens and custom patterns; `errorDetail` of `full`, `redacted` or `none`.
- Exponential backoff when the collector is unreachable; handling for `409`, `401`, `426` and `413`.
- Inert when disabled, or when `collectorUrl` is empty, unresolved or not an http(s) URL.
