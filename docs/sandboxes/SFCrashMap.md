# SFCrashMap: `swiftformal crashes`

**Job (Inspector view):** lists the lines of the user's code where the built program can stop. The compiler removed every check it could show never fails; this reads the checks left in the optimized arm64 code. It proves nothing and never says a line is safe.
**Raw input → typed → result:** an app, archive, framework or binary with its dSYM, or a Swift package it builds for release → `MachOImage` → `CodeScan` (traps, calls that never return, calls between functions) → `Symbolicator` (`atos`, `dwarfdump`) → `CrashReport`, compared with a `CrashBaseline`, printed by `CrashRendering`.
**Depends on:** nothing. **Must not depend on:** the engine modules; it reads machine code, not SIL.
**Fast loop:** `Scripts/sandbox.py SFCrashMap` (instruction decoding, a hand-built Mach-O image, symbol output parsing, where a check is listed, baseline, rendering). **Connected loop:** `Scripts/sandbox.py SFCrashMap --connect`
**Real consumers:** `swift build --product swiftformal`; `CrashMapEndToEndSlowTests` (slow lane) compiles a program and reads it.
**Run it:** `swift run swiftformal crashes --help`; the guide is [../guides/crashes.md](../guides/crashes.md).
**Platforms (verified):** macOS only (it uses `atos`, `dsymutil` and `Process`). It reads arm64 code for macOS and iOS.
**Known gaps:** nothing inside Apple's frameworks, no memory faults, no x86_64; a check whose line the optimizer dropped is listed at its function, or only counted; what counts as the standard library's own bookkeeping is a hand-written list.
