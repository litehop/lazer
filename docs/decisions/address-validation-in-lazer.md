---
as_of: 2026-12-10
kind: decision
status: proposed
---

# lazer owns QUIC address validation

## Context

The forwarded client address, and any IP-based policy, are only trustworthy
for addresses QUIC has validated. A migrated path is unvalidated until
PATH_RESPONSE arrives.

## Decision

- lazer performs all QUIC address validation: Retry or NEW_TOKEN tokens,
  handshake completion, and path validation.
- The L4 load balancer performs no address validation; a flow it admits has
  no proven address.
- On a migrated path, lazer uses the last validated client address for IP-based
  decisions and for `Forwarded` / `X-Forwarded-For` until path validation
  completes.

## Rationale

Protocol layering decided this. Address validation is a QUIC endpoint function
(RFC 9000 §8). The L4 load balancer lacks 1-RTT keys and can't send
PATH_CHALLENGE. Backends never see QUIC paths. Falling back to the last
validated address mirrors RFC 9000 §9.3.2. Traefik CVE-2024-39321 shows what
goes wrong when policy ignores validation state.

## Consequences

- lazer needs per-connection path-validation state from its QUIC stack. A
  prototype must confirm the stack exposes it. Upstream patches or a fork may be
  needed.
- Retry token keys must be shared across lazer instances, or tokens must be
  routable back to their issuer.
