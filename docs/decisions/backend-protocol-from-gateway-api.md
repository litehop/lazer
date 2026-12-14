---
as_of: 2026-12-14
kind: decision
status: proposed
---

# Backend protocol follows Gateway API signals, HTTP/1.1 by default

## Context

lazer terminates HTTP/3, h2 and HTTP/1.1 from clients, and must pick a
protocol for each backend. Detecting a backend's protocol by probing it is
unsafe. Gateway API already defines the signals.

## Decision

- **No signal:** HTTP/1.1.
- **`appProtocol: kubernetes.io/h2c`:** h2c with prior knowledge.
- **`GRPCRoute`:** h2c, or h2 over TLS.
- **`BackendTLSPolicy`:** TLS with ALPN, with post-quantum key exchange.
- **GatewayClass opt-in:** a class-wide setting in the GatewayClass parameters
  makes h2c the default for backends with no signal.
- **Never** HTTP/3 to backends.
- **TLS passthrough:** PROXY protocol v2 is opt-in per backend.

## Rationale

- Gateway API Core conformance requires HTTP/1.1 by default. Its backends
  with no `appProtocol` (for example `infra-backend-v1` port 8080) run
  `echo-basic` on a plain Go `http.ListenAndServe`, which serves HTTP/1.1
  only. Its WebSocket backend uses the HTTP/1.1 `Upgrade` mechanism.
- GEP-1911 lets lazer choose a protocol when `appProtocol` is absent, so the
  GatewayClass opt-in is spec-compliant. Conformance runs with the default,
  so the opt-in doesn't affect it.
- RFC 9113 removed the HTTP/1.1 `Upgrade: h2c` mechanism, so lazer can't
  negotiate h2c with a backend.
- QUIC's advantages (migration, loss recovery, independent streams) help on
  lossy last-mile links. Cluster networks are low-loss and stable.
- UDP costs more CPU per byte than offloaded TCP.

## Consequences

- lazer converts h2 and h3 requests to HTTP/1.1 under RFC 9113 §8.2–8.3 and
  RFC 9114 §4.2–4.3, which reject the malformed fields that enable request
  smuggling.
- gRPC over HTTP/1.1 is impossible by construction.
- Preserving the client IP on passthrough without backend support needs a
  later decision.
