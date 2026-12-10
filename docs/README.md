# lazer docs

These are the docs for lazer, a planned Kubernetes Gateway API implementation.
beep and u7s are optional integrations. lazer is pre-alpha, and these docs
describe planned behaviour.

## Foundations

- [charter.md](charter.md): what lazer promises. Accepted.
- [stance.md](stance.md): the project stance and trade-off order. Accepted.
- [style-guide.md](style-guide.md): house rules for writing docs.
- [glossary.md](glossary.md): one term per concept.

## Design drafts

- [architecture.md](design/architecture.md): tiers, listeners, post-quantum
  crypto, Kubernetes integration, and footprint.
- [quic-lb-and-migration.md](design/quic-lb-and-migration.md): QUIC-LB
  connection IDs, `server_id` assignment, config rotation, and address
  validation.
- [backend-protocols.md](design/backend-protocols.md): protocol selection,
  protocol translation, and TLS passthrough.
- [certificates.md](design/certificates.md): certificates from standard
  Gateway API Secrets.

## Decisions

- [zero-rtt-not-in-mvp.md](decisions/zero-rtt-not-in-mvp.md): Accepted.
- [address-validation-in-lazer.md](decisions/address-validation-in-lazer.md):
  Proposed.
- [backend-protocol-from-gateway-api.md](decisions/backend-protocol-from-gateway-api.md):
  Proposed.

## Research

Non-normative input for open decisions.

- [zero-rtt-options.md](research/zero-rtt-options.md): the 0-RTT threat model,
  option axes, and prior art.
