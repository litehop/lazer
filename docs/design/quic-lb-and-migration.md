---
as_of: 2026-12-14
kind: design-draft
status: draft
---

# QUIC-LB, migration, and address validation

This doc covers how lazer and an L4 load balancer cooperate so a QUIC client
keeps its connection across an address change, including when its packets are
routed to a different node.

Prior analysis: `litehop/beep` `docs/design/quic-cid-keying.md` and
`docs/decisions/quic-cid-keying.md`. Those docs keep 4-tuple keying for now.
They name `server_id`-in-CID routing as the future path if migration must
survive.

## QUIC-LB connection IDs

lazer's connection ID generator encodes a `server_id` into every CID it issues.

- **Layout:**
  - The first byte holds 3 config-rotation bits. The all-ones value means
    unroutable.
  - A `server_id` follows, then a nonce.
- **Encrypted only:** lazer has no plaintext mode. The draft's §8 says
  plaintext CIDs are linkable, and that servers using them shouldn't send them
  in NEW_CONNECTION_ID frames, which migration needs. lazer issues QUIC-LB CIDs
  and supports migration together, or neither.
- **Single-pass mode:** make `server_id` + nonce exactly 16 bytes, for example a
  2-byte `server_id` and a 14-byte nonce. That selects single-pass AES-128-ECB:
  decoding costs one block decrypt instead of the four-pass scheme used for
  shorter lengths.

## `server_id` assignment

The draft leaves distribution out of scope, so lazer owns it.

- **Who assigns:** each lazer instance claims a free `server_id` by creating a
  Lease named after it. Optimistic concurrency resolves races without a
  leader.
- **Lifetime:** an ID is unchanged for the instance's lifetime. An instance
  that can't renew its Lease stops issuing new CIDs.
- **Reuse:** an ID is not reused until drain time plus CID lifetime has passed,
  enforced through the Lease's expiry.
- **Stable identity:** `server_ids` are independent of any load balancer's
  endpoint numbering, which can change.

## Config and key rotation

- **Publishing:** lazer generates the QUIC-LB config (key, `server_id`
  length, nonce length, config-rotation bits) and publishes it in a Secret.
  The Secret's format is documented, and it is lazer's integration interface
  for any QUIC-LB-aware load balancer.
- **Rotation:** during rotation, the old and new configs are both active, told
  apart by the config-rotation bits. The order:
  1. The load balancer loads the new config.
  2. lazer starts issuing CIDs with the new config.
  3. The old config is retired.

## What lazer requires of the L4 load balancer

- Route a packet whose DCID decodes to the `server_id` of a live instance to
  that instance.
- Otherwise, route by 4-tuple. An unknown or stale `server_id` falls back and
  is never dropped. Initial packets carry a client-chosen DCID, so they always
  take the fallback.

## MTU

An encapsulating load balancer adds bytes to client UDP: Geneve adds 74 B on
IPv4 and 94 B on IPv6. TCP has MSS clamping; UDP has nothing equivalent. lazer
advertises a `max_udp_payload_size` transport parameter that leaves room for
the encapsulation.

## Address validation

Address validation is a QUIC endpoint function (RFC 9000 §8), so lazer
performs all of it. The L4 load balancer has no 1-RTT keys and can't send
PATH_CHALLENGE, and backends see HTTP from lazer rather than QUIC paths.
Stateless Retry offload to the load balancer is not planned.

### Client address on a migrated path

After a migration, lazer uses the last validated client address for IP-based
decisions and for the client address it sends to backends. It switches to the
new address once path validation completes.
This mirrors RFC 9000 §9.3.2, under which an endpoint reverts to the last
validated peer address when validation fails.
