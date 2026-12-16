# robbie-ios

Robbie for iOS. Part of [Robbie](https://github.com/The-Positronic-Brain/robbie), an open, self-hostable second brain.

The native iOS app (Swift, SwiftUI), the RobbieKit client library and, later, the Apple Watch targets.

- **Stack:** Swift, Xcode.
- **Contract with the core:** Talks to the Brain Server over HTTP only. Its source of truth is `openapi.json`, published with each release of [robbie](https://github.com/The-Positronic-Brain/robbie).
- **Core, architecture and decisions:** [https://github.com/The-Positronic-Brain/robbie](https://github.com/The-Positronic-Brain/robbie) (ADRs, threat model, API docs).

Status: scaffold. The code moves here from `apps/` in the core repository; until then the core
repository is authoritative.

## Security

Report vulnerabilities as described in the core repository's
[SECURITY.md](https://github.com/The-Positronic-Brain/robbie/blob/main/SECURITY.md). Never commit secrets, signing keys or `.env` files.

## Licence

AGPL-3.0, as the core repository. See `LICENSE`.
