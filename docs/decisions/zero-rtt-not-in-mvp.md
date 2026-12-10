---
as_of: 2026-12-07
kind: decision
status: accepted
---

# 0-RTT is off in the MVP

## Context

QUIC and TLS 1.3 0-RTT saves one round trip on resumed connections. Early data
is replayable, and QUIC can process it before the client's address is
validated. Supporting it safely spans the ticket model, anti-replay state,
request policy, and per-request address-validation state from the QUIC stack.
Options: [zero-rtt-options.md](../research/zero-rtt-options.md).

## Decision

- lazer rejects 0-RTT early data and issues no 0-RTT-capable tickets in the
  MVP.
- 1-RTT session resumption stays enabled.
- The option analysis stays as a draft for a later decision.

## Rationale

The decision defers work that only saves latency until the
footprint and core routing are proven.

- The gain is one RTT, only on resumed connections, and only for requests
  that are safe to run twice.
- Industry prior art (Envoy, nginx, Cloudflare) has no fleet-wide anti-replay
  at the proxy. It relies on narrow request scopes and backend cooperation.
- Traefik CVE-2024-39321 shows that address-dependent policy breaks under
  early data unless the stack passes validation state through to the policy.
- It is unverified whether quinn and `h3` expose per-stream 0-RTT and
  path-validation state.

## Consequences

- Resumed connections cost one extra RTT, compared with servers that accept
  early data.
- lazer's IP-based policy needs no early-data handling in the MVP.
  Address-validation state still matters for migration
  (`docs/design/quic-lb-and-migration.md`).
- Adding 0-RTT later requires a new ADR choosing a ticket model, an
  anti-replay mechanism, and a request scope.
