# SFCrossCheck: the LLVM IR reader as Scan's second encoder

**Job (Inspector view):** the second opinion. For each function Scan proved, it asks `SFLLVM` whether the LLVM IR of the same compilation means the same thing, and answers `agrees`, `disagrees`, `unread` or `undecided`.
**Raw input → typed → result:** a `CompiledModule` and its `CompileOptions` → `ModuleCompiler.emitIR` → `LLVMModule` → `LLVMVerifier.proveEquivalentToSIL` → a `CrossCheckVerdict` per proved function.
**Depends on:** SFProve, SFSIL, SFLLVM, SFVerifyKit. **Must not depend on:** anything `swiftformal` links: only `sfverify` imports it, so the shipped command carries no second encoder ([ADR 0008](../decisions/0008-sfllvm-status.md)).
**Fast loop:** `Scripts/sandbox.py SFCrossCheck` (runs `SFVerifyKitTests`, whose `CrossCheckTests` use it). **Connected loop:** `Scripts/sandbox.py SFCrossCheck --connect`
**Real consumers:** `sfverify --cross-check llvm|llvm-strict`.
**Platforms (verified):** macOS only (it starts `swiftc`).
**Known gaps:** the IR reader reads a smaller part of Swift than the SIL reader, so many proofs come back `unread`; see the [SFLLVM card](SFLLVM.md).
