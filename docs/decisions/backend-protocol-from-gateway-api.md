# Backend protocol follows Gateway API signals, HTTP/1.1 by default

**Status:** Proposed
**Date:** 2026-12-07

## Context

lazer terminates HTTP/3, h2 and HTTP/1.1 from clients, and must pick a
protocol for each backend. Detecting a backend's protocol by probing it is
unsafe. Gateway API already defines the signals.

## Decision

- **No signal:** HTTP/1.1.
- **`appProtocol: kubernetes.io/h2c`:** h2c with prior knowledge.
- **`GRPCRoute`:** h2c, or h2 over TLS.
- **`appProtocol: kubernetes.io/ws` / `kubernetes.io/wss`:** HTTP/1.1 Upgrade.
- **`BackendTLSPolicy`:** TLS with ALPN, with post-quantum key exchange.
- **Never** HTTP/3 to backends.
- **TLS passthrough:** PROXY protocol v2 is opt-in per backend.

## Rationale

The decision follows the spec, which lets conformance define the behavior.

- HTTP/1.1 is the only protocol every backend accepts.
- QUIC's advantages (migration, loss recovery, independent streams) help on
  lossy last-mile links. Cluster networks are low-loss and stable.
- UDP costs more CPU per byte than offloaded TCP.

The memory trade-off between HTTP/1.1 and h2c pooling is not yet measured.

## Consequences

- lazer must strictly validate requests converted from h2 or h3 to HTTP/1.1,
  to prevent request smuggling.
- gRPC over HTTP/1.1 is impossible by construction.
- Preserving the client IP on passthrough without backend support needs a
  later decision: beep's reserved TPROXY hook is the candidate.
