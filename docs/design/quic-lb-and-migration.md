---
as_of: 2026-12-07
kind: design-draft
status: draft
---

# QUIC-LB, migration, and address validation

This doc covers how lazer and beep cooperate so a QUIC client keeps its
connection across an address change, including when its packets are routed to a
different node.

Prior analysis: `beep/docs/design/quic-cid-keying.md` and
`beep/docs/decisions/quic-cid-keying.md`. Those docs keep 4-tuple keying for
now. They name `server_id`-in-CID routing as the future path if migration must
survive.

Status: draft.

## QUIC-LB connection IDs

lazer's `ConnectionIdGenerator` encodes a `server_id` into every CID it issues.

- **Layout:**
  - The first byte holds 3 config-rotation bits. The all-ones value means
    unroutable.
  - A `server_id` follows, then a nonce.
- **Single-pass mode:** make `server_id` + nonce exactly 16 bytes, for example a
  2-byte `server_id` and a 14-byte nonce. That selects single-pass AES-128-ECB
  encryption: decoding costs one block decrypt instead of the four-pass scheme
  used for shorter lengths.
- **Draft revisions:** encryption modes have changed across revisions, and
  Retry offload moved into its own draft.
- **Plaintext first:**
  - Plaintext mode needs no shared secret and no in-kernel AES.
  - In exchange, observers can read the `server_id` and link a client's CIDs,
    which undercuts the privacy migration is supposed to give.
  - Treat plaintext as a stepping stone to encrypted mode.

## `server_id` assignment

The draft leaves distribution out of scope, so lazer owns it.

- **Who assigns:** a lazer controller allocates `server_ids` to lazer instances,
  for example through a Lease or a small CRD.
- **Lifetime:** an ID is unchanged for the instance's lifetime. It is not
  reused until drain time plus CID lifetime has passed.
- **Stable identity:** `server_ids` are independent of beep's endpoint slot
  index. beep's doc requires this, because slots get renumbered.

## Config and key rotation

- **Storage:** configs live in a Secret. During rotation, the old and new
  configs are both active, told apart by the config-rotation bits.
- **Rotation order:**
  1. beep loads the new config.
  2. lazer starts issuing CIDs with the new config.
  3. The old config is retired.

## Changes to beep

- **New map:** `SERVER_IDS` maps a `server_id` to a backend.
- **New flag:** a QUIC-LB flag in `FrontMeta.flags`, so non-QUIC fronts pay
  one flag test.
- **DCID parse in `uplink_ingress`:**
  - Short headers: the DCID is at a fixed offset with a configured length.
  - Long headers: read the length byte.
  - Bounded and loop-free, but it adds verifier pressure to a program that
    already duplicates its v4 and v6 paths.
- **Selection order:**
  1. A decodable `server_id` that identifies a live instance.
  2. Otherwise, the existing pin.
  3. Otherwise, the hash.

  An unknown or stale `server_id` falls back to the hash and is never dropped.
  Initial packets carry a client-chosen DCID, so they always take the
  fallback path.
- **Encrypted decode:**
  - The BPF crypto kfuncs (`bpf_crypto_ctx_create` / `bpf_crypto_decrypt`)
    arrived in kernel 6.10 (unverified). beep's floor is 6.6.
  - Options: raise the floor, make encrypted mode depend on the kernel, or
    write AES in BPF by hand.
  - Unverified: whether the kfuncs are usable from tc programs on the target
    kernels.
- **Return path:** beep's symmetric return already handles a migrated tuple.
  It is a new flow on the new ingress node, with a new reverse row on the
  backend node.
- **Source ranges:** a migrated tuple is a new flow, so
  `loadBalancerSourceRanges` is checked again before steering.

## MTU

This is a risk, not yet verified against beep.

- **Cause:** beep forwards client UDP unchanged over Geneve, which adds
  74 B on IPv4 and 94 B on IPv6. TCP has MSS clamping; UDP has nothing
  equivalent.
- **Mitigation:** lazer advertises a `max_udp_payload_size` transport
  parameter that leaves room for the encapsulation.
- **Initial packets** (about 1200–1250 B) fit under a 1500 B underlay.

## Address validation in lazer

Address validation is a QUIC endpoint function (RFC 9000 §8). Only the
endpoint that terminates QUIC can perform it:

- **beep** never has 1-RTT keys, can't send PATH_CHALLENGE, and sees only
  unvalidated source addresses.
- **Backends** see HTTP from lazer, never QUIC paths.

Stateless Retry (draft-ietf-quic-retry-offload) is a partial exception: it
could run in beep as flood protection. It is not planned, because it needs
AES-GCM-tagged packet generation in tc-bpf and covers only the start of the
handshake.

### Validation points

| How | When it happens |
|---|---|
| Retry token | Before the handshake, at the cost of 1 RTT |
| NEW_TOKEN token from an earlier connection, bound to the address | Before the handshake, no extra RTT |
| Receipt of the client's Handshake packet (RFC 9000 §8.1) | During the handshake |
| PATH_RESPONSE | After a migration |

Until an address is validated, the 3x anti-amplification limit applies. lazer
chooses a Retry policy (always, never, or under load) and manages token keys
across instances.

### Validation state for L7 policy

Each request carries the client address plus whether it is validated, and
preferably how.

- **Allow decisions** (IP allow-lists) require a validated address.
- **Deny decisions** may use an unvalidated one. Spoofing a denied address
  only gets the attacker's own packets dropped.

This splits the work with beep: beep denies early, with cheap L4 filtering on
raw sources, and lazer grants late, on validated addresses. beep admitting a
flow does not mean its source is proven.

### Migration and IP-based policy

- **Why it matters:** after a migration, packets arrive from an address that
  isn't validated yet, and lazer may process them before PATH_CHALLENGE
  completes.
- **What is and isn't proven:** the content is authentic, since only the client
  holds the 1-RTT keys. The source address is not proven, because an on-path
  attacker can rewrite it (RFC 9000 §9.3.3).
- **Candidate rules for IP-based policy:**
  - Evaluate against the address validated during the handshake, for the
    whole connection.
  - Evaluate against the most recently validated path. A request on a new
    path waits for validation or is checked against the previous address.
  - Evaluate against the current source with no validation. This reopens the
    spoofing problem and is not acceptable.
- **0-RTT:** use the same rule for 0-RTT early data when 0-RTT is added.

### Forwarding the address to backends

`Forwarded` and `X-Forwarded-For` carry the client IP to backends. Backends
can't judge whether it was validated. For requests whose address isn't
validated yet, choose per route:

- hold the request until validation completes;
- forward it with a marker (`Early-Data: 1`, or a header of lazer's own);
- leave the address out until it is proven.

### Unverified: quinn and h3 support

Validation state for L7 policy needs, per request stream:

- whether its data arrived in 0-RTT packets;
- whether its path was validated when the data arrived.

quinn reports whether 0-RTT was accepted for a connection. It is unclear
whether it reports path-validation state, or 0-RTT status per stream. `h3`
would also have to pass the information through to each request.

