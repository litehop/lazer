---
as_of: 2026-12-14
kind: design-draft
status: draft
---

# Backend protocols

This doc covers how lazer talks to backends. lazer chooses the protocol per
backend from Gateway API signals. HTTP/1.1 is the default, because Gateway API
Core conformance requires it. See
[backend-protocol-from-gateway-api.md](../decisions/backend-protocol-from-gateway-api.md).

## Protocol selection

| Signal | Protocol to the backend |
|---|---|
| Default | HTTP/1.1. Core conformance backends with no `appProtocol` speak HTTP/1.1 only |
| GatewayClass parameters set the h2c default | h2c with prior knowledge, for backends with no other signal |
| Service port `appProtocol: kubernetes.io/h2c` | h2c with prior knowledge |
| `GRPCRoute` | h2c, or h2 over TLS. gRPC requires HTTP/2 |
| `BackendTLSPolicy` attached | TLS, with ALPN choosing h2 or http/1.1, and post-quantum key exchange |

Gateway API v1.7 defines backend h2c and WebSocket support as the Extended
features `HTTPRouteBackendProtocolH2C` and
`HTTPRouteBackendProtocolWebSocket`.

### No HTTP/3 to backends

QUIC's advantages don't apply inside a cluster:

- there's no migration;
- there's no lossy last mile;
- there's little head-of-line blocking on a LAN.

UDP also costs more CPU per byte than TCP with kernel offloads. HTTP/3 stays a
client-side protocol only.

## Translating between client and backend protocols

Clients arrive over h3, h2 or HTTP/1.1. lazer converts their requests to the
backend's protocol. Gateway API doesn't define the conversion; RFC 9110 (HTTP
semantics), RFC 9113 §8.2–8.3 (h2) and RFC 9114 §4.2–4.3 (h3) do.

- **Downgrading to HTTP/1.1 is a security boundary.**
  - h2 and h3 can carry field bytes that have no valid HTTP/1.1 form: CR,
    LF or NUL in values, or a `content-length` that conflicts with the body.
  - Converting these carelessly causes request smuggling (desync) toward the
    backend.
  - RFC 9113 and RFC 9114 make such requests malformed. lazer rejects them
    and never forwards them.
- **Trailers:** gRPC depends on them, so gRPC needs h2 to the backend.
  HTTP/1.1 chunked trailers exist, but backends rarely support them.
- **Hop-by-hop headers** (`Connection`, `Keep-Alive`, `TE`, `Upgrade`): lazer
  drops or converts them, and never passes them through.
- **Added headers:** apart from headers a route configures, lazer adds only
  headers defined by an RFC, never `X-Forwarded-*` or other de facto headers.
- **Client address:** lazer-9co decides whether backends get the client IP
  in `Forwarded` (RFC 7239) or as the source address of their connection.

## TLS passthrough (TLSRoute)

With passthrough, the backend sees lazer's address, because the lazer→backend
leg is a new TCP connection that lazer opens. PROXY protocol v2 can carry the
client IP. Envoy and Traefik make it opt-in per backend, and lazer does the
same.
