---
as_of: 2026-12-10
kind: stance
status: accepted
---

# Project stance

Paste this block word for word into every worker brief. Never paraphrase or
summarize it.

> lazer is pre-alpha and greenfield, so it has no compatibility obligations
> yet. It runs at the network edge, so every byte from clients, routes and
> Secrets is hostile until validated. Specs (RFCs, Gateway API) define correct
> behaviour: correct means never violating a spec, and choosing the most
> secure behaviour among those a spec allows. When goals conflict, correctness
> beats security, and security beats performance. Within performance, CPU and
> memory beat throughput and latency.
