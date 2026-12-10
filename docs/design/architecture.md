---
as_of: 2026-12-10
kind: design-draft
status: draft
---

# lazer architecture overview

lazer is a planned Kubernetes-native L7 load balancer. Its requirements:

- minimal memory and CPU use, sized for small nodes such as u7s's
  (`litehop/u7s`) 1 vCPU / 1 GiB nodes;
- post-quantum key exchange on every TLS and QUIC connection it terminates;
- QUIC client migration that keeps working when a client changes address;
- QUIC-LB ([draft-ietf-quic-load-balancers](https://datatracker.ietf.org/doc/draft-ietf-quic-load-balancers/))
  connection IDs, so a stateless L4 tier can route migrated clients.

lazer integrates with one sibling project, which is optional: beep
(`litehop/beep`), the eBPF tc ServiceLB. beep forwards client traffic across
nodes over Geneve and preserves the client IP end to end.

Without beep, lazer runs behind any L4 load balancer. QUIC migration then works
across nodes only if that load balancer routes by QUIC-LB connection ID.
Otherwise it works within a node only.

## Tiers

```text
client ──UDP/TCP 443──► L4 load balancer (beep, or any QUIC-LB-aware LB)
                         │  QUIC: decode server_id from the DCID → owning lazer instance
                         │  TCP / undecodable: 4-tuple routing
                         ▼
                       lazer (one per node): QUIC/TLS 1.3 termination, HTTP/3, /2, /1.1,
                         │  Gateway API routing
                         ▼
                       backends (EndpointSlices)
```

- **The L4 load balancer** stays stateless and never terminates connections.
  Its only QUIC-specific job is routing by `server_id`. See
  [quic-lb-and-migration.md](quic-lb-and-migration.md).
- **lazer** terminates TLS and QUIC, issues QUIC-LB CIDs, owns `server_id`
  assignment and address validation, and routes HTTP per Gateway API.

## lazer dataplane

### Workers

If lazer's workers use separate UDP sockets, packets must be steered to a
worker by CID. Otherwise the kernel can deliver a migrated connection's
packets to a worker that doesn't know the connection. Steering must add no
kernel requirement (charter promise 7).

### Listeners

- Every HTTPS listener serves HTTP/1.1 and h2 over TCP, and HTTP/3 over UDP on
  the same port.
- lazer advertises h3 with `Alt-Svc`. A class-wide setting in the GatewayClass
  parameters turns the advertisement off, for networks where UDP doesn't reach
  lazer.
- Clients discover HTTP/3 only through `Alt-Svc` or an HTTPS DNS record.

### Backends

See [backend-protocols.md](backend-protocols.md).

## Post-quantum crypto

- **Key exchange:** hybrid X25519MLKEM768, preferred first.
- **Signatures:** browsers don't accept ML-DSA certificates yet. Use ECDSA
  P-256 certificates for public traffic, and keep the certificate algorithm
  swappable.
- **QUIC amplification limit:**
  - The ML-KEM key share makes the ClientHello span two Initial packets, and
    grows the server's first flight by about 1.1 KB.
  - Under the 3x anti-amplification limit, this can add a round trip.
  - Use short certificate chains and ECDSA instead of RSA, and turn on
    certificate compression (RFC 8879).
- **0-RTT:** off in the MVP. See
  [zero-rtt-not-in-mvp.md](../decisions/zero-rtt-not-in-mvp.md).

Certificates: see [certificates.md](certificates.md).

## Kubernetes integration

- **Gateway API:** HTTPRoute with BackendTLSPolicy first, then TLSRoute, then
  Ingress translation, then GRPCRoute. CI runs the official conformance suite
  from the first release.
- **Gateway addresses:** lazer exposes each Gateway through a LoadBalancer
  Service and reports that Service's `status.loadBalancer.ingress` addresses in
  the Gateway's status. Whatever load balancer serves the Service, beep
  included, fills them in.
- **Single process:** the controller and dataplane run in one process, to save
  memory. Leader election applies to status writes only.
- **Watch footprint:** narrow watches with selectors, keep only the fields
  lazer uses, and filter which Secrets it holds.
- **Route table:** lazer compiles the routes into an immutable table and swaps
  it in atomically. A request sees either the old routes or the new ones,
  never a mix.

## Footprint

- **Goals:** CPU and memory goals belong in a separate performance-goals
  document, which changes as measurements arrive (charter promise 6).
- **Per-connection memory** is set mostly by QUIC flow-control windows. Make
  them small and configurable.
