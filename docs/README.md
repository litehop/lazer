# lazer docs

These are the docs for lazer, a planned Kubernetes Gateway API implementation.
beep and u7s are optional integrations. lazer is pre-alpha, and these docs
describe planned behaviour.

## Foundations

- [charter.md](charter.md): what lazer promises. Accepted.
- [stance.md](stance.md): the project stance and trade-off order. Accepted.
- [style-guide.md](style-guide.md): house rules for writing docs.

## Design drafts

- [architecture.md](design/architecture.md): tiers, stack choice,
  post-quantum crypto, Kubernetes integration, footprint, and phases.
- [quic-lb-and-migration.md](design/quic-lb-and-migration.md): QUIC-LB
  connection IDs, `server_id` assignment, beep changes, MTU, and address
  validation.
- [zero-rtt-options.md](design/zero-rtt-options.md): the 0-RTT threat model,
  option axes, and prior art.
- [backend-protocols.md](design/backend-protocols.md): protocol selection,
  protocol translation, and TLS passthrough.
- [certificates.md](design/certificates.md): cert-manager via Secrets versus
  built-in ACME.

## Decisions

- [zero-rtt-not-in-mvp.md](decisions/zero-rtt-not-in-mvp.md): Accepted.
- [address-validation-in-lazer.md](decisions/address-validation-in-lazer.md):
  Proposed.
- [backend-protocol-from-gateway-api.md](decisions/backend-protocol-from-gateway-api.md):
  Proposed.
