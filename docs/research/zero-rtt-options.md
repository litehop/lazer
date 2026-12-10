---
as_of: 2026-12-07
kind: research
status: non-normative
---

# 0-RTT: threat model and options

This non-normative doc records the 0-RTT option space as input for lazer-mrc,
without choosing a design. 0-RTT is off in the MVP
([zero-rtt-not-in-mvp.md](../decisions/zero-rtt-not-in-mvp.md)).

## The threats

### Replay

- **Why replay is possible:** 0-RTT data is encrypted with a key derived from an
  earlier session's resumption PSK. The server decrypts it without adding fresh
  randomness.
- **Who can replay:** anyone who observes the client's first flight on a new
  connection can resend it. They don't need to know the PSK.
- **Specs:** TLS 1.3 (RFC 8446 §8) and QUIC (RFC 9001 §9.2) both state
  this. QUIC adds no replay protection of its own.
- **Off-path attackers** see the flight only after it has been delivered.
  Single-use state defeats them.
- **On-path attackers** (hostile Wi-Fi, a compromised router) can't make a
  second copy succeed against single-use state, but they can:
  1. **Delay** the flight. The request then runs at a time the client didn't
     choose. A ticket-age freshness check bounds this, typically to about
     10 s.
  2. **Cause a client retry.** They let the early data through, then drop the
     server's replies. The client gives up and may resend the request on a new
     connection, so it runs twice. This is the ordinary "response lost, client
     retried" ambiguity. 0-RTT makes it a little worse, because client stacks
     resend early data on their own, below the application.

### Unvalidated source address

- **The issue:** QUIC can process 0-RTT data before the client's address is
  validated.
- **Attack:** an attacker gets a ticket legitimately, then sends early
  data from a spoofed source address.
- **Precedent:** Traefik's CVE-2024-39321 was an `ipAllowList` bypass
  of exactly this kind.
- **Who is affected:** any per-request decision based on client IP (allow-lists,
  rate limits, geo rules).

## Option axes

### 1. Where resumption state lives

| Model | What's stored | Who can resume |
|---|---|---|
| Stateful | The server caches the PSK; the client stores a lookup key | Only the issuing instance |
| Stateless, per-instance ticket key | Nothing per session; the PSK is encrypted into the ticket under the instance's key | Only the issuing instance |
| Stateless, fleet-wide ticket key | Nothing per session; one key shared by all instances | Any instance |

### 2. How replays are detected

| Mechanism | Works with | Memory scales with |
|---|---|---|
| Single-use entries (delete on first use) | Stateful only | Outstanding tickets |
| ClientHello record within the freshness window | Stateless | 0-RTT handshake rate × window |
| Ticket-age freshness check | Any; it bounds the other two and limits delay | Nothing |
| None | Any | — |

RFC 8446 sets the bar at "each 0-RTT handshake is accepted at most once per
instance". With a fleet-wide key and only per-instance records, one flight is
accepted up to N times, once per instance. Getting N down to 1 needs a record
shared cluster-wide, which puts a lookup on the handshake path.

An attacker controls the source port, so they control beep's tuple hash. They
can spread one flight across every instance.

### 3. Which requests may carry early data

- **All requests.**
- **Safe methods only** (GET, HEAD, OPTIONS). Imperfect, because some GETs
  have side effects.
- **Opted-in routes**, via a policy CRD.
- **Marked requests:** forward with `Early-Data: 1` and rely on backends to
  answer `425 Too Early` (RFC 8470). lazer then retries after the handshake,
  which means buffering request bodies.

This axis is independent of the first two. It limits the damage of the
remaining risks.

### 4. Binding tickets or tokens to the client address

- **What it fixes:** spoofed-source early data. To get a ticket bound to
  address X, an attacker must complete a handshake from X, so they must
  receive packets at X.
- **Where the address goes:** QUIC already has this in NEW_TOKEN tokens
  (RFC 9000 §8.1), which are typically address-bound.
- **What it doesn't fix:** replay. A replay of a real client's flight carries
  the real source address.
- **Cost:** 0-RTT falls back to 1-RTT when the client's address changes
  (mobile handover, NAT rebinding, IPv6 privacy addresses, CGNAT, switching
  between v4 and v6). Migrating clients are often the same clients whose
  address changes.
- **Prefix binding:** bind to a /24 or /64 instead. The binding only needs to
  be as precise as the strictest IP-based policy.
- **Softer mismatch handling:** accept the 0-RTT on mismatch, but treat the
  early data as coming from an unvalidated address.

## Routing resumptions to the issuing instance

The per-instance models give 0-RTT only when a returning client's connection is
routed to the instance that issued its ticket. Otherwise the server declines
0-RTT and does a normal 1-RTT handshake. Ways to get that affinity:

- **Node affinity.** One lazer per node with `externalTrafficPolicy: Local`.
  It depends on how clients pick a node.
- **Routing on the NEW_TOKEN token:**
  - The token is sent in the clear in the Initial header's Token field, so
    beep could read it.
  - If it encodes a `server_id`, beep could route resumptions to the issuing
    instance from any node.
  - Clients aren't required to send tokens, and RFC 9000 advises against
    reusing them across networks.
  - The token's main purpose is address validation, so this gives it a second
    one. It needs more analysis.
- **Routing on the PSK identity in the ClientHello.** Probably not viable. It
  needs AES-GCM plus TLS parsing in eBPF. With ML-KEM the ClientHello usually
  spans two Initials, and the `pre_shared_key` extension comes last.
- **Forwarding between lazer instances.** Possible, at the cost of an extra
  hop and new machinery.

## Viability summary

- **Clearly viable:** no 0-RTT. Resumption still works, at 1 RTT.
- **Viable, depending on affinity:** stateful or per-instance stateless
  resumption, with local anti-replay and a freshness check. Which is lighter
  depends on the ratio of outstanding tickets to resumption rate.
- **Viable only with weaker guarantees:** a fleet-wide key with per-instance
  records, where one flight can be accepted up to N times. This is the industry
  norm, together with a narrow axis 3.
- **Probably not viable here:**
  - a fleet-wide key with a cluster-wide record, which puts a shared store on
    the handshake path;
  - PSK-identity routing in eBPF.

Whatever option is chosen, L7 policy must know whether early data's address is
validated. A new connection has no earlier validated address to fall back on,
unlike a migrated path
([quic-lb-and-migration.md](../design/quic-lb-and-migration.md#client-address-on-a-migrated-path)).

## Prior art

- **Envoy:** QUIC downstream `enable_early_data` defaults to true. There is a
  route-level early-data policy extension. Unverified: whether it applies to
  downstream HTTP/3 requests or only to upstream early data. No documented
  anti-replay.
- **Traefik:** CVE-2024-39321, IP allow-list bypass via HTTP/3 early data.
  Fixed in 2.11.6, 3.0.4 and 3.1.0-rc3. The advisory recommends 425 or
  deferring until the address is validated, plus `Early-Data` per RFC 8470.
  Traefik is built on quic-go.
- **nginx:** `ssl_early_data`. Replay protection is left to the application,
  via `$ssl_early_data`, which is typically forwarded as `Early-Data`.
  OpenSSL's built-in anti-replay is disabled by default and can be re-enabled
  with `ssl_conf_command Options AntiReplay`.
- **Cloudflare** (2017–2019 sources):
  - 0-RTT is limited to GET without query parameters.
  - It sends a `CF-0RTT-Unique` header, derived from the PSK binder, so
    origins can detect replays.

Each of these keeps replay state per instance at most, never fleet-wide at the
proxy.

## Data that would narrow the choice

- **Resumption:** how often clients resume, and how soon after the previous
  connection.
- **Affinity:** how often a returning client reaches the same node.
- **Tokens:** whether target clients (Chrome, Safari, curl, mobile stacks)
  send NEW_TOKEN tokens on resumption.
- **Stack support:** whether quinn and `h3` expose per-stream 0-RTT and
  path-validation state.
- **rustls:** whether its server early-data support still requires stateful,
  single-use resumption.

## Sources

- [RFC 8446 §8, 0-RTT and anti-replay](https://www.rfc-editor.org/rfc/rfc8446#section-8)
- [RFC 8470, Using Early Data in HTTP](https://www.rfc-editor.org/rfc/rfc8470)
- [RFC 9000 §8, Address Validation](https://www.rfc-editor.org/rfc/rfc9000#section-8)
- [Envoy QUIC transport proto](https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/transport_sockets/quic/v3/quic_transport.proto)
- [Envoy default early data policy proto](https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/early_data/v3/default_early_data_policy.proto)
- [Traefik GHSA-gxrv-wf35-62w9 / CVE-2024-39321](https://github.com/traefik/traefik/security/advisories/GHSA-gxrv-wf35-62w9)
- [quic-go HTTP/3 client docs](https://quic-go.net/docs/http3/client/)
- [nginx `ngx_http_ssl_module`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html)
- [Cloudflare: Introducing 0-RTT](https://blog.cloudflare.com/introducing-0-rtt/)
- [Trail of Bits: TLS early data for application developers](https://blog.trailofbits.com/2019/03/25/what-application-developers-need-to-know-about-tls-early-data-0rtt/)
