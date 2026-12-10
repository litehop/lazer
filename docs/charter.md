---
as_of: 2026-12-10
kind: charter
status: accepted
---

# lazer charter

lazer is a Kubernetes Gateway API implementation for north-south traffic. It
terminates TLS and QUIC with post-quantum key exchange by default, keeps QUIC
connections alive when clients change address, and uses as little CPU and
memory as it can.

The charter lists what lazer promises, and anything it doesn't promise is
undefined. The promises hold from v1.0 at the latest. Trade-offs follow the
[stance](stance.md).

## Promises

1. **Routing.** lazer supports HTTPRoute with BackendTLSPolicy, TLSRoute, and
   GRPCRoute, in that priority order. It also offers a best-effort migration
   path from Ingress, which compiles into the same routing model.
2. **Conformance.** For each resource it supports, lazer passes the Gateway API
   Core conformance tests, plus an explicitly listed set of Extended features.
   CI verifies this.
3. **Client protocols.** lazer serves HTTP/1.1 and HTTP/2. It also serves
   HTTP/3 on every HTTPS listener, unless you turn it off.
4. **Post-quantum.** lazer uses post-quantum key exchange by default on every
   TLS and QUIC connection it terminates. You can make it stricter or looser
   through resource configuration.
5. **Migration.** QUIC connection migration works within a node. It also works
   across nodes behind any QUIC-LB-aware L4 load balancer that reads lazer's
   published QUIC-LB config, with beep as the reference implementation.
6. **Footprint.** CPU and memory are lazer's first performance priority. lazer
   gives up throughput or latency when that buys large CPU or memory
   savings. CPU and memory are measured from the first release. Their goals
   live in a separate document that changes as the project matures.
7. **Portability.** lazer runs wherever Kubernetes runs, on the Kubernetes
   minor releases that upstream currently supports. It has no kernel
   requirements of its own, and uses optional kernel fast paths when they are
   present. beep and u7s are optional. amd64 images are guaranteed. Other
   architectures are provided on demand.
8. **API surface.** You configure lazer through Kubernetes and Gateway API
   resources. lazer adds its own CRD only when no standard mechanism can do the
   job. It doesn't support other projects' CRDs, and it has no plugin or
   scripting runtime.

## License

Apache-2.0.
