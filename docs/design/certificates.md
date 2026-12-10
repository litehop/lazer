---
as_of: 2026-12-10
kind: design-draft
status: draft
---

# Certificates

This doc covers how lazer gets and serves TLS certificates. lazer reads
standard Gateway API Secrets, which is all cert-manager needs.

## Standard Gateway API Secrets

lazer reads `kubernetes.io/tls` Secrets that Gateway listeners name in
`tls.certificateRefs`.

- **cert-manager's gateway-shim** watches Gateways annotated with
  `cert-manager.io/issuer` or `cert-manager.io/cluster-issuer`. It creates a
  Certificate for each listener's Secret.
- **Cross-namespace references** need a ReferenceGrant.
- **Hot reload:** lazer swaps certificates without dropping connections when a
  Secret renews. It looks certificates up by SNI and swaps its certificate
  table atomically.
- **HTTP-01 challenges:**
  - cert-manager's Gateway API solver creates a temporary HTTPRoute attached
    to the Gateway.
  - lazer needs a plain-HTTP listener on port 80 and correct exact-path
    matching.
  - Every lazer instance must serve the route, because the challenge request
    can be routed to any node. They already do if all instances watch the same
    HTTPRoutes.
- **DNS-01** doesn't involve lazer.

## Key type and post-quantum

- **Key type:** have operators issue ECDSA P-256 certificates, through the
  Certificate's `privateKey.algorithm`. Smaller chains help with the QUIC
  amplification limit under ML-KEM.
- **ML-DSA certificates** aren't a concern yet. Public ACME CAs don't issue
  them, and lazer's post-quantum protection comes from the key exchange in its
  own TLS stack.
