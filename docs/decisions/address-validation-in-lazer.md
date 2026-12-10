# lazer owns QUIC address validation and exposes it to L7 policy

**Status:** Proposed
**Date:** 2026-12-07

## Context

IP-based policy (allow-lists, rate limits) and the forwarded client address
are only trustworthy for addresses QUIC has validated. Addresses are
unvalidated before handshake completion, for 0-RTT, and on a migrated path
until PATH_RESPONSE.

## Decision

- lazer performs all QUIC address validation: Retry or NEW_TOKEN tokens,
  handshake completion, and path validation.
- beep performs none: its L4 source-range check denies early on raw source
  addresses, and admission by beep does not imply a proven address.
- Each request carries its client address and its validation state.
- IP-based allow decisions require a validated address. Deny decisions may use
  an unvalidated one.
- For requests from an unvalidated address, the forwarded client address is
  held back, marked, or omitted, chosen per route.

## Rationale

Protocol layering decided this. Address validation is a
QUIC endpoint function (RFC 9000 §8). beep lacks 1-RTT keys and can't send
PATH_CHALLENGE. Backends never see QUIC paths. Traefik CVE-2024-39321 shows
what goes wrong when policy ignores validation state.

## Consequences

- lazer needs per-stream validation state from quinn and `h3`. It is unverified
  whether they expose it. A prototype must settle this. Upstream patches or a
  fork may be needed.
- lazer needs a rule for IP-based policy on migrated paths. Candidates are in
  `docs/design/quic-lb-and-migration.md`.
- Retry token keys must be shared across lazer instances, or tokens must be
  routable back to their issuer.
