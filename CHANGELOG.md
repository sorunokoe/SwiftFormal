# Changelog

All notable changes, in the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format. The project follows [Semantic Versioning](https://semver.org/) (see [Versioning](#versioning)).

## [Unreleased]

### Added

- `swiftformal crashes` (macOS), the crash map: lists the lines of your code that can stop the app, read from the built
  program (an app, archive, framework or binary with its dSYM, or `--package`). It lists the index, overflow, force
  unwrap, cast, precondition and other checks the optimizer could not remove. `--baseline` fails CI on a new one;
  `--format xcode` and `--format github` put them in the editor or the pull request. A binary it cannot read is named,
  never dropped. It proves nothing ([crash map guide](docs/guides/crashes.md)).
- `swiftformal doctor` names a Package.resolved that pins a swift-syntax version SwiftFormal cannot build with, and
  targets that `import SwiftFormal` but get it only through another dependency.
- `swiftformal check --gate --workspace <dir>` gates every SwiftPM package under a folder and sums up. Exit code 3
  means no error, but a package could not be built or read ([gate](docs/guides/gate.md#several-packages---workspace)).
- `swiftformal check --gate --no-new-traps` checks every function without a promise, too, and fails on a new trap:
  the committed baseline lists each trap by its reason and its line of code. `--update-trap-baseline` writes the
  baseline, `--trap-baseline <file>` names it ([gate](docs/guides/gate.md#no-new-traps---no-new-traps)).
- Apple Swift 6.4.4 (Xcode 27.3) is a pinned compiler ([compilers](docs/guides/compilers.md)).
- Law walks in `SwiftFormalTesting`: `Prove(laws: .hashable, .comparable, .codable, over: domain)` checks that a type
  keeps the laws of `Equatable` (`.equatable`, and `.equatable(notEqual: !=)` for a type's own `!=`), `Hashable`,
  `Comparable` and `Codable` (`.codable`, or `.codable(encoder:decoder:)`). A broken law names itself and the values
  that break it. Pairs and triples too many for the budget are sampled, so the law is `bounded`, never `proved`
  ([Walk guide](docs/guides/walk.md#the-laws-of-your-types-provelaws)).
- The property `Idempotent()` (`Property.idempotent()`): `f(f(x)) == f(x)`.
- Scan reads `Int128` and `UInt128`, exact: arithmetic, comparisons, division, shifts, conversions from and to the other
  integers. Counterexamples show them as decimal numbers. Code with them was `unsupported` before.
- Scan reads `Unicode.Scalar`: an input is always a scalar value, and `.value`, `==`, `<`, `isASCII` and the integer
  initializers are exact. Code with it was `unsupported` before.
- Scan reads `CGPoint`, `CGSize`, `CGRect` and `CGVector`: their stored fields and memberwise initializers, with the
  fields `CGFloat` or `Double` as your imports make them. Code with them was `unsupported` before.
- Scan reads the C math functions (`sqrt`, `squareRoot()`, `pow`, `sin`, `exp`, `log`, ...): they never trap. `floor`,
  `ceil`, `trunc`, `round`, `rint` and `fabs` are exact; other values are unknown, so code that depends on one is
  `undecided`. Code with them was `unsupported` before.
- Scan reads `signum()`, `isMultiple(of:)`, `init(clamping:)` and `==`, `!=`, `<`, `<=`, `>`, `>=` on tuples of two to
  six integers, exactly. Code with them was `unsupported` before.
- Scan reads `#available` and `#unavailable`. The answer depends on the machine, so both branches are checked. Code with
  them was `unsupported` before.
- Scan reads `reduce`, `reduce(into:)` and `forEach` on arrays with a closure literal, by the rules of `map` and
  `filter` ([issue 20](docs/KNOWN-ISSUES.md#20-closures-over-arrays-unrolled-up-to-a-bound-by-design-for-now)). Their
  closures, and the closures of the other array calls, may capture and change a local `var`.
- Scan reads `try!`: it traps exactly when the callee throws.
- Scan reads `random(in:)` on integers and floating point, and `Bool.random()`: any value of the range, a trap
  exactly when the range is empty or (floating point) too wide. `random(in:using:)` is not read.
- Scan reads `min()`, `max()` and `sorted()` on arrays and sets of standard types: nil exactly when empty, the count
  kept, a value only for an integer array literal.
- Scan reads `reversed()` of an array (also in `for-in`) and `Array(…)` of an array, a set or a reversed array: exact
  counts, unknown elements.
- Scan reads `dropFirst`, `dropLast`, `prefix` and `suffix` of arrays and slices, and `ArraySlice`'s `count`,
  `startIndex`, `endIndex`, subscript and `for-in`: exact counts and indices (a slice keeps the base's indices),
  unknown elements.
- Scan reads `for-in` over a `Set`, a `Dictionary`, and `zip` of two arrays or slices: exact counts, unknown
  elements. Such loops were `unsupported` before.
- Scan proves simple loops inside their bounds, such as `for i in 0..<10`, `for i in a.indices { a[i] = 0 }`, nested
  range loops, and a counter that moves with `for x in a`. A loop proof may use what each loop keeps from its entry
  (range bounds, an array's count, a counter's steps), checked on entry and on every pass like any invariant. They were
  `undecided` before ([loops](docs/guides/scan.md#loops)).

### Fixed

- **False proof:** Apple APIs that raise or trap were assumed to return, so Scan said "cannot trap" (and the gate
  counted it) for `s.substring(from: 100)` on an `NSString`, `removeObject(at:)` on an `NSMutableArray`,
  `NSDecimalNumber` divided by zero, `components.port = -1` or `Decimal(Double.infinity)`. Known raising calls are now
  `unsupported` (`Apple calls that may trap`; [list](docs/guides/scan.md#objective-c-and-kotlin-objects)). Cached proofs
  are not reused.
- **False proof:** a `@Verify` contract could be borrowed by another function of the same name (an overload by argument
  label or return type, or a `private` function of another file). `ratio(raw:)` read "contract holds" under
  `ratio(safe:)`'s `#requires`, though `ratio(raw: 0)` traps. A contract now attaches only to the declaration `@Verify`
  is on. Peers written by an older `@Verify` pair only when one function has that name. Cached proofs are not reused.
- **False proof:** "safe in debug and release" checked the release build with the debug build's `-D` flags, so a trap in
  an `#if DEBUG … #else` branch read "cannot trap" and the release binary trapped. The release build now compiles without
  `DEBUG` and with the manifest's release defines, and functions only it has are checked. Where the release flags are not
  known (a custom `#if` condition in an Xcode project, for example), the function is `unsupported`
  (`build configurations`), not proved ([Scan guide](docs/guides/scan.md#debug-and-release-builds)). Cached proofs are
  not reused.
- A failure in a function that takes no inputs no longer ends in a bare `when` (`traps: arithmetic overflow when `).
  This covers `check`, `--gate`, the editor, reports and `playback` tests.
- Scan: a trap in a loop that did not depend on unknown values, such as `for i in 0...a.count { _ = a[i] }`, was
  `undecided` because the array's elements are unknown. It is now `may trap`, with the input, when those inputs trap
  whatever the unknown values are.
- `check`, the gate's `--no-new-traps` and the editor skipped, without a word, handwritten `init()`s of structs and enums,
  and functions whose names begin like compiler-written ones (`mainWidth`, `thunkSize`, `mergedCount`, `outlinedTotal`,
  `specializedSum`), since 0.1.0. A trap in one was never reported. They are checked now, so new traps may appear: fix
  them, or record them with `--update-trap-baseline`.
- A hidden file such as `.DS_Store` could make the gate, `--workspace`, `swiftformal doctor` and `strings` skip the rest
  of its folder, and symlinked files and folders were not read. Every source folder is now read the same way: links are
  followed, hidden files and folders are not read. The editor could keep showing ✓ after a symlinked file changed.
  With `--tests`, the gate could repeat an old pass after a symlinked test file changed.
- A target's `sources` and `exclude` paths are read however they are written (`.`, `./Models/`). With `sources: ["."]`,
  `--workspace` and `--no-new-traps` saw no files in the target.
- `swiftformal check --gate` did not refuse an unpinned compiler, though [TRUST](docs/TRUST.md) said it fails closed:
  it proved, stamped and replayed with any compiler. It now exits 1 with an error, before it builds or reads a stamp.
  There is no override. It also reads the code with the compiler SwiftPM built it with.
- With both Xcode and the Command Line Tools installed, and `SDKROOT` unset, `xcrun` can answer with the Command Line
  Tools' SDK while SwiftPM builds with Xcode's. The gate then never wrote a stamp, so every unchanged target was checked
  again (over 20 s for a two-function package in a debug build). The SDK is now asked the way SwiftPM asks
  (`xcrun --sdk macosx`) unless `SDKROOT` names one.
- `Date`'s `<=` and `>=` are read as the IEEE comparisons `Date` declares (SDK 27.3 back-deploys them). Through
  `T: Comparable`, a NaN date may now answer either way: the OS's own conformance says `true` before macOS 27.2.
- A file or package that does not compile shows its errors. Many warnings could push the error past the part of the
  compiler's output that was shown, and `--package` showed the end of the build log instead of the errors.
- Debug builds (`swift run`, `swift test`) solve and check proofs faster: about 20% less time on hard multiplication
  claims. Proofs are the same.
- Scan: a `static let` of a literal value read twice in one function (`x > Limits.maxValue ? Limits.maxValue : x`) is
  read; it was `unsupported` (`address_to_pointer`).
- Scan: a generic type written with sugar in a declaration (`var list: Box<[Int]>`, `Box<Int?>`) is the same type as
  `Box<Array<Int>>` in the code. Its initializer and setters were `unsupported` ("INVALID SIL: store type mismatch").
- The internal SAT solver refuses a literal that names no variable with a clear message instead of an overflow or
  "Index out of range" trap (KNOWN-ISSUES 1). No package path produced one.
- A throwing or `rethrows` call Scan does not read is named in the `unsupported` reason, not reported as "unreachable
  without a known failure call".
- A `Span` (or another type with a lifetime attribute) was reported as a closure, with advice about closures. It is
  now named by its type.
- In a function with many blocks, a closure call's error path could be refused because another block's name starts with
  its name (`bb2`, `bb20`).
- Scan: an unproved loop could say "no input traps within 8 iterations" when the search for a failing input had not
  answered (it needed array elements logic does not know, or the solver gave up). It now says the search gave no answer.
- Scan: a counterexample for a tuple parameter read `x = -128, arg1 = -128`, with later names shifted, and its replay
  did not compile. It now reads `x = (-128, -128)` and the replay compiles. In a `-O` check, a function could also
  show the parameter names of a function inlined into it.
- Scan: a function with a loop that also used something Scan does not read was reported as `verify with
  SILVerifier.proveLoopFunction and loop invariants`, an internal name. It now names what Scan could not read, with its
  line.

## [0.2.0] - 2026-12-17

### Removed

- Internal walk helpers that only this repository's tests called: the behaviour lock (`__SFLocks__` files),
  the partition walk and parallel walks. None was public since 0.1.0.
- Symbolic proofs: `ProofFormat` and the `proofFormat:` parameter of `prove`. `prove` always checks an LRAT proof;
  drop the argument. The `prove` overload without `strategy:` goes too; calls that left `strategy:` out still compile.
- The unavailable declarations for the names from before 0.1.0 (`expectProved`, `prove(…)`, `expectNoTrap`,
  `walkInExitTest`, `verify(…)`, `verifyContracts`, `partition`, `lockBehavior`, `expectLocked`, `describeOutput`,
  `Table`, `Image(equals:)`, `Image(within:)`). Code that still uses one now fails with "cannot find"; the
  [migrating table](docs/guides/walk.md#migrating-from-the-pre-release-names) says what to write instead
  ([ADR 0010](docs/decisions/0010-api-breaks-in-0-2.md)).
- `archive/` (the research, prototypes and experiments before 0.1, 140 files) left the repository. It stays at the
  [0.1.1 tag](https://github.com/sorunokoe/SwiftFormal/tree/0.1.1/archive), and the docs link there.
- `sfgen generate` and `sfgen prune` (the maintainers' tool that wrote a walk for every `Rule` of one app) and the
  `Generator` package trait that built them. `sfgen symbols` and `sfgen domains` stay
  ([Generate guide](docs/guides/generate.md)); write `Prove(it:over:)` walks over the generated domains instead.

### Changed

- The `swiftformal` binary no longer contains the LLVM IR reader. Only the maintainers' `sfverify --cross-check` used it,
  and it still does.
- `swiftformal check --gate --tests`: a walk whose subject names only the type (`Prove("Shop", …)`) no longer
  covers the type's members. `swiftformal check` never took a proof from such a walk, but the gate counted it, so a
  promise no walk checked passed `--strict`. Name the member in the subject (`"Shop.boxed"`, `$0.boxed`). A gate that
  relied on a type-only walk now reports "no walk is linked to it".

### Fixed

- `swiftformal check --gate` passes or fails by each diagnostic's severity, not by searching its text for
  `": error: "`. Before, a note that quoted a compiler error (a replay, an assumption) failed the build, and a
  reworded error could have passed it.
- Symbolic proofs: `==`, `<`, `<=` (and so `!=`, `>`, `>=`) and `then(_:else:)` on two `SymbolicInt`s of different
  widths stop with "operands must have the same width", as arithmetic already did. Before, they compared only the
  low bits, so `proveSigned` could prove a false claim such as `Int8(0) == Int16(256)`.
- `@Finite` no longer calls a struct's domain complete when it leaves out a `var` with a default value. Before, such
  a field was always left out, so a walk said `proved` without ever trying another value for it. Now a defaulted
  `var` with `@Values(...)` is walked like any other field; without `@Values` the domain is a sample (walks over it
  say `bounded`) and the macro warns. A `let` with a value is still left out.

## [0.1.1] - 2026-11-12

### Added

- `swiftformal check --gate --tests <dir>`: the gate links walks to the functions logic cannot prove. With
  `--strict`, a promise that is neither proved nor linked to a walk is an error.
- `swiftformal check --gate --build-log` takes Xcode's build plan (`Build/Intermediates.noindex/XCBuildData`), which
  a Run Script phase after Compile Sources can read for its own build: an app target can be gated from the build.

### Changed

- Docs use one set of words everywhere ([glossary](docs/GLOSSARY.md)): Scan ("the logic") first, then Walk. The
  `SFProve` engine is now called **symbolic proofs**, so `Prove` means only the test API.
- `swiftformal check --help`: `--mutate` no longer points to an internal tool.

### Fixed

- A CoreGraphics PDF warning printed into the compile command no longer ends up in the saved command (the gate
  failed with "could not build … COMPILER FAILED" until `.build/swiftformal/args` was deleted).
- `Scripts/check-api.sh` works against the `0.1.0` tag. It compares `SwiftFormal` and `SwiftFormalTesting` only;
  `SFProve` (a preview) is not compared.

## [0.1.0] - 2026-11-10

The first public release. License: [Apache-2.0](LICENSE). Three products: `SwiftFormal` (app code), `SwiftFormalTesting`
(tests) and the `swiftformal` command.

### Added

- **Walk** (`SwiftFormalTesting`): `Prove(it: f, over: domain) { … }` runs your real function on every input of a
  domain and checks the properties you list (`Matches`, `Satisfies`, `Injective`, `RoundTrip`, `Agrees(with:)`,
  `NeverOutputs`, …). Also sessions of actions and `Prove(neverTraps:)`. Answers: `proved`, `bounded`,
  `counterexample` ([Walk guide](docs/guides/walk.md)).
- **Contracts** (`SwiftFormal`): `@Verify` with `#requires` and `#ensures` in the body. Scan proves them for every
  input, and `@Verify` also writes a `verify_<name>()` walk. It is the only contract Scan reads.
- **`swiftformal check`**: one answer per function. `--scan` proves every target with Scan (the compiler's SIL), then
  runs only the walks that cover what Scan did not prove. `--build-log` reads an Xcode or Tuist app target from a
  build log. `--at <file>:<line>` checks one function. Relational claims of a walk (`Injective`, `RoundTrip`,
  `Agrees`, `Matches`) are proved for every input by logic where it can read them. Output: text, `--json`
  (`schemaVersion` 1), `--xcode`, `--format sarif|github`; `--emit-tests` writes a test per counterexample
  ([Scan guide](docs/guides/scan.md)).
- **`swiftformal check --gate`**: the build-time check of every `@Verify` promise. A broken one is a `file:line:col`
  error with the input. Run it from Xcode (Run Script phase) and in CI ([Gate guide](docs/guides/gate.md)).
- **What Scan reads**: integers, `Double`, `Bool`, enums, structs, optionals; closures, `map`/`filter` and other array
  functions (arrays up to 8 elements); text (literals, interpolation, `String(format:)`, localized keys as an unknown
  function); `Date` and other Foundation values; classes with a `deinit`. Calls into binary frameworks (Kotlin through
  SKIE, Objective-C) are listed assumptions; `--no-opaque-calls` refuses them.
- **`swiftformal strings`**: checks localization catalogues (missing texts, format arguments, unknown keys) without a
  build.
- **`swiftformal doctor`** for setup problems, and an agent skill in [`skills/swiftformal`](skills/swiftformal/SKILL.md).
- **Prove** (preview, re-exported by `SwiftFormalTesting`): proves a claim for all values of 8 to 64-bit integers with
  a SAT solver, checked by an independent proof checker ([Prove guide](docs/guides/prove.md)).
- **Generators** (`sfgen`, built from a checkout): a Walk check for every `Rule` of an app, and `sfgen domains` for
  the types of a binary framework ([Generate guide](docs/guides/generate.md)).
- **Editor support**: `swiftformal lsp` shows each answer as a code lens on save. VS Code extension in
  `Editors/vscode` ([Editor guide](docs/guides/editor.md)).
- **Speed**: a proof cache in `<package>/.build/swiftformal/proofs` (`--no-proof-cache` turns it off), and
  `swiftformal check --jobs <n>` to scan several packages at the same time. Entries from pre-release builds are not
  reused (cache semantics 37, claim 6).
- **Platforms**: needs Swift 6.1 or newer. The package declares macOS 13 and iOS 16. Walk and Prove build for iOS
  (tests not run on a simulator). Scan, the gate and `sfgen` run on a Mac ([platforms](docs/guides/platforms.md)).
- **Pinned compiler for Scan**: `Apple Swift version 6.4 (swiftlang-6.4.0.34.1 clang-2100.3.34.1)`. On any other
  compiler, answers are not covered by [TRUST](docs/TRUST.md) (`pinned: false`) ([compilers](docs/guides/compilers.md)).

### Known limits

- `bounded`, `unchecked`, `undecided`, `unsupported` and `unknown` never mean proved.
- Scan does not read most classes or generic code, and knows a localized text only by its key. There a walk must
  cover the function ([Scan guide](docs/guides/scan.md)).
- Scan reads other modules only from your own package and local path dependencies. SDK modules and remote packages
  stay `unsupported`.
- Names from before 0.1.0 (`expectProved`, `verify`, `partition`, …) do not compile; the error says what to write
  ([Walk guide](docs/guides/walk.md#migrating-from-the-pre-release-names)).
- Scan's model of Swift is tested against real runs, not proved correct. Open issues:
  [docs/KNOWN-ISSUES.md](docs/KNOWN-ISSUES.md).

Development history before this release: [archive/CHANGELOG-pre-0.1.md](https://github.com/sorunokoe/SwiftFormal/blob/0.1.1/archive/CHANGELOG-pre-0.1.md).

## Versioning

SemVer. The public API is the products `SwiftFormal` and `SwiftFormalTesting`, plus the `swiftformal` command-line flags and its `--json` output (its `schemaVersion`). Engine modules (`package` access) and the maintainers' tools `sfverify` and `sfgen` are not covered.

Before 1.0, a minor version (0.1 to 0.2) may break the API. Every break is listed here under **Changed** or **Removed**, with the old name and the new one. A patch version (0.1.0 to 0.1.1) does not break. A fix that makes a tool say less (more `unsupported`) to remove a wrong verdict is a fix, not a break ([ADR 0006](docs/decisions/0006-soundness-policy.md)). Deprecated names stay for one minor version.

[Unreleased]: https://github.com/sorunokoe/SwiftFormal/compare/0.2.0...HEAD
[0.2.0]: https://github.com/sorunokoe/SwiftFormal/compare/0.1.1...0.2.0
[0.1.1]: https://github.com/sorunokoe/SwiftFormal/compare/0.1.0...0.1.1
[0.1.0]: https://github.com/sorunokoe/SwiftFormal/releases/tag/0.1.0
