---
as_of: 2026-12-07
kind: design-draft
status: draft
---

# lazer architecture overview

lazer is a planned Kubernetes-native L7 load balancer. Its requirements:

- minimal memory and CPU use, sized for u7s's 1 vCPU / 1 GiB nodes;
- post-quantum key exchange on every TLS and QUIC connection it terminates;
- QUIC client migration that keeps working when a client changes address;
- QUIC-LB ([draft-ietf-quic-load-balancers](https://datatracker.ietf.org/doc/draft-ietf-quic-load-balancers/))
  connection IDs, so a stateless L4 tier can route migrated clients.

lazer integrates with two sibling projects. Both are optional:

- **beep** (`../beep`): the eBPF tc ServiceLB. It forwards client traffic
  across nodes over Geneve and preserves the client IP end to end.
- **u7s** (`../u7s`): the Rust Kubernetes control plane. lazer reuses its
  rustls post-quantum setup (`u7s/crates/apiserver/src/tls.rs`,
  `pq_provider()` / `ensure_pq_first()`).

Without beep, lazer runs behind any L4 load balancer. QUIC migration then works
across nodes only if that load balancer routes by QUIC-LB connection ID.
Otherwise it works within a node only.

Status: draft. Nothing here is built.

## Tiers

```text
client ──UDP/TCP 443──► beep (eBPF, every node)
                         │  QUIC: decode server_id from the DCID → owning lazer instance
                         │  TCP / undecodable: existing pin, else hash
                         ▼  Geneve, or local delivery
                       lazer (one per node): QUIC/TLS 1.3 termination, HTTP/3, /2, /1.1,
                         │  Gateway API routing
                         ▼
                       backends (EndpointSlices)
```

- **beep** stays stateless at L4 and never terminates connections. Its
  only new job is routing QUIC by `server_id`. That is "Option B" in
  `beep/docs/design/quic-cid-keying.md`. beep deferred it because no backend
  issued QUIC-LB CIDs and nobody owned `server_id` assignment. lazer removes
  both reasons. See [quic-lb-and-migration.md](quic-lb-and-migration.md).
- **lazer** terminates TLS and QUIC, issues QUIC-LB CIDs, owns `server_id`
  assignment and address validation, and routes HTTP per Gateway API.

## lazer dataplane

### QUIC and HTTP/3 stack

Candidate: `quinn` / `quinn-proto` with `h3` + `h3-quinn`.

- Pure Rust on rustls, so it shares u7s's post-quantum provider.
- `quinn-proto` exposes a pluggable `ConnectionIdGenerator`, where QUIC-LB
  encoding goes.
- `quinn-udp` supports GSO/GRO, the main lever on CPU cost.
- `h3` is the least mature piece. Budget time for interop testing.

Alternatives: s2n-quic, which brings a second crypto and runtime stack;
quiche, which needs BoringSSL.

### Concurrency

- One `current_thread` runtime per core, with `SO_REUSEPORT`.
- An `SK_REUSEPORT` BPF program picks the socket from CID bits. Without it, a
  migrated connection can be routed to the wrong worker inside one process.
- On a 1 vCPU node, run a single worker and skip the reuseport program.

### TCP listener

lazer serves HTTP/1.1 and h2 over TCP on the same port, and advertises h3 with
`Alt-Svc`. Add an HTTPS DNS record where you control DNS. Clients discover
HTTP/3 only this way.

### Backends

See [backend-protocols.md](backend-protocols.md).

## Post-quantum crypto

- **Key exchange:** hybrid X25519MLKEM768, preferred first, as in u7s.
- **Signatures:** browsers don't accept ML-DSA certificates yet. Use ECDSA
  P-256 certificates for public traffic, and keep the certificate algorithm
  swappable.
- **QUIC-specific cost:**
  - The ML-KEM key share makes the ClientHello span two Initial packets.
  - The server's first flight grows by about 1.1 KB.
  - Together with the 3x anti-amplification limit, this can add a round trip.
  - To stay under the limit, use short certificate chains and ECDSA instead of
    RSA. Turn on certificate compression (RFC 8879), which rustls supports.
- **0-RTT:** off in the MVP. See [zero-rtt-options.md](zero-rtt-options.md)
  and `../decisions/zero-rtt-not-in-mvp.md`.

Certificates: see [certificates.md](certificates.md).

## Kubernetes integration

- **Gateway API:** start with GatewayClass, Gateway, HTTPRoute and GRPCRoute,
  then add TLSRoute and BackendTLSPolicy. Run the official conformance suite.
- **u7s compatibility:** Gateway API CRDs rely on CEL validation. Verify early
  that u7s serves them correctly.
- **Gateway addresses:** beep's front addresses, which are node IPs.
- **Single process:** the controller and dataplane run in one process, to save
  memory. Leader election applies to status writes only.
- **Watch footprint:** kube-rs reflectors are memory-hungry. Narrow watches
  with selectors, keep only the fields lazer uses, and filter which Secrets it
  holds.
- **Route table:** compile the routes into an immutable table and swap it in
  atomically (for example with `ArcSwap`). This follows the generation swap of
  beep's `FRONT_META`.

## Footprint discipline

- **Goals:** CPU and memory goals belong in a separate performance-goals
  document, which changes as measurements arrive (charter promise 6). It is
  not written yet.
- **Reference point:** `beep/docs/design/cni-svclb-landscape.md` records
  Traefik at about 45 MiB in production.
- **Per-connection memory** is set mostly by QUIC flow-control windows. Make
  them small and configurable.
- **Allocations:** use pooled buffers, and avoid allocating per request.
- **CPU** goes mostly to crypto and syscalls. GSO/GRO, batched receives, and
  aws-lc-rs's assembly AES-GCM address most of it.

## Phases

1. **TCP only.** lazer serves HTTP/1.1 and h2 with post-quantum TLS and an
   HTTPRoute subset, behind beep as an ordinary LoadBalancer Service. This
   validates the footprint early.
2. **HTTP/3.** quinn with a plaintext QUIC-LB CID generator and reuseport
   steering. Migration works when the client stays on the same node.
3. **beep `SERVER_IDS` and DCID decode.** Migration works across nodes.
4. **Encrypted CIDs.** Single-pass AES via kfuncs, plus key rotation.
5. **Hardening.** quic-interop-runner, Gateway API conformance, migration and
   NAT-rebinding tests on the Lima rigs, and memory gates.

Phase 1 alone is a usable MVP.
