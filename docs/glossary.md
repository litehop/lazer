---
as_of: 2026-12-10
kind: glossary
status: draft
---

# Glossary

Each concept has one term, used in every lazer doc (style guide rule 5).

- **backend:** a Service, or one of its endpoints, that lazer proxies requests
  to. A lazer instance is never called a backend, even when an L4 load
  balancer treats it as one.
- **instance:** one lazer process. lazer runs one instance per node.
- **worker:** a runtime thread inside an instance.
