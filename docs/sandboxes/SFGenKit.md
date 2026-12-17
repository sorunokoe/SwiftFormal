# SFGenKit: `sfgen`'s engine

**Job (Inspector view):** the form-filler. It reads a binary framework's symbol graph and writes walk domains (`Domain`s) for its types.
**Raw input → typed → result:** a compiler symbol graph → `BinaryModule`, `BinaryDomainBuilder` → `BinaryDomainWriter` → generated Swift source text, or a reason why a type could not be turned into a domain.
**Depends on:** nothing (Foundation only). **Must not depend on:** any engine module.
**Fast loop:** `Scripts/sandbox.py SFGenKit` (about 15 s). **Connected loop:** `Scripts/sandbox.py SFGenKit --connect`
**Real consumers:** the `sfgen` command.
**Platforms (verified):** macOS only (a build-time tool).
**Known gaps:** the connected loop only builds `sfgen` (`swift build --product sfgen`). `sfgen` has no zero-exit smoke command (`swift run sfgen --help` exits 2, and running it with no arguments also exits 2), and a real `sfgen domains` run needs a framework's symbol graph, so there is no cheap end-to-end check yet. It was run once on a real Kotlin Multiplatform framework (see the [Generate guide](../guides/generate.md)); that is a manual check.
