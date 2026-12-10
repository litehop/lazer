---
as_of: 2026-12-10
kind: design-draft
status: draft
---

# Backend protocols

This doc covers how lazer talks to backends. lazer chooses the protocol per
backend from Gateway API signals. HTTP/1.1 is the default.

## Protocol selection

| Signal | Protocol to the backend |
|---|---|
| Default | HTTP/1.1, the only safe choice, because a backend that doesn't speak h2 fails an h2c attempt |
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
backend's protocol.

- **Downgrading to HTTP/1.1 is a security boundary.**
  - h2 and h3 allow header bytes and pseudo-header combinations that have no
    valid HTTP/1.1 form: CR or LF in values, or a `content-length` that
    conflicts with the body.
  - Converting these carelessly causes request smuggling (desync) toward the
    backend.
  - lazer validates strictly before sending to an HTTP/1.1 backend.
- **Trailers:** gRPC depends on them, so gRPC needs h2 to the backend.
  HTTP/1.1 chunked trailers exist, but backends rarely support them.
- **Hop-by-hop headers** (`Connection`, `Keep-Alive`, `TE`, `Upgrade`): lazer
  drops or converts them, and never passes them through.
- **Client address:** `Forwarded` and `X-Forwarded-For` follow the rule in
  [quic-lb-and-migration.md](quic-lb-and-migration.md#client-address-on-a-migrated-path).

## TLS passthrough (TLSRoute)

With passthrough, the backend sees lazer's address, because the lazer→backend
leg is a new TCP connection that lazer opens. Without an HTTP layer, lazer
cannot add a header with the client IP. PROXY protocol v2 carries it instead.
Envoy and Traefik make it opt-in per backend, and lazer does the same.
