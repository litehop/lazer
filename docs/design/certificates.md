---
as_of: 2026-12-07
kind: design-draft
status: draft
---

# Certificates

This doc covers how lazer gets and serves TLS certificates.

Status: draft. Neither u7s nor beep mentions cert-manager today. Test it on
u7s before relying on it.

## Baseline: standard Gateway API Secrets

lazer reads `kubernetes.io/tls` Secrets that Gateway listeners name in
`tls.certificateRefs`. That is all cert-manager needs.

- **cert-manager's gateway-shim** watches Gateways annotated with
  `cert-manager.io/issuer` or `cert-manager.io/cluster-issuer`. It creates a
  Certificate for each listener's Secret.
- **Cross-namespace references** need a ReferenceGrant.
- **Hot reload:**
  - lazer swaps certificates without dropping connections when a Secret
    renews.
  - Use a rustls `ResolvesServerCert` that looks up certificates by SNI.
  - Swap its table atomically.
- **HTTP-01 challenges:**
  - cert-manager's Gateway API solver creates a temporary HTTPRoute attached
    to the Gateway.
  - lazer needs a plain-HTTP listener on port 80 and correct exact-path
    matching.
  - Every lazer instance must serve the route, because the challenge request can
    be routed to any node. They already do if all instances watch the same
    HTTPRoutes.
- **DNS-01** doesn't involve lazer.

## Key type and post-quantum

- **Key type:** have operators issue ECDSA P-256 certificates, through the
  Certificate's `privateKey.algorithm`. Smaller chains help with the QUIC
  amplification limit under ML-KEM.
- **Unverified:** whether gateway-shim accepts a private-key-algorithm
  annotation, as ingress-shim does.
- **ML-DSA certificates** aren't a concern yet. Public ACME CAs don't issue
  them, and lazer's post-quantum protection comes from the key exchange in its
  own TLS stack.

## Footprint concern

cert-manager runs three deployments: controller, webhook, and cainjector. On a
1 GiB u7s node they likely use more memory than lazer itself. This is
unmeasured.

## Alternative: built-in ACME

Traefik and Caddy both issue certificates themselves.

- **Crates:** `instant-acme` and `rustls-acme`.
- **TLS-ALPN-01:** possible, because lazer terminates TLS. cert-manager
  doesn't support this challenge type.
- **Costs:**
  - storage for the ACME account key and certificates, probably in Secrets;
  - electing one instance to issue;
  - sharing HTTP-01 challenge tokens across instances;
  - handling renewals, rate limits, and failure reporting.
- **Risk:** the dataplane process becomes responsible for issuance.

## Proposed direction

1. Implement standard Secret consumption with hot reload. This makes
   cert-manager work unchanged.
2. Measure cert-manager on u7s: memory, and compatibility with webhooks, CRDs,
   and Gateway API.
3. Decide on built-in ACME as a separate, optional feature for small clusters,
   based on step 2.
