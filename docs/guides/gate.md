# Gate: the build fails unless it is proved

## Build checks, tests walk: `swiftformal check --gate`

On build, Scan ("the logic") checks every `@Verify` promise you wrote. The tests (walks) check the rest. CI runs the
same two steps and gets the same result.

```swift
@Verify(over: .product(.int(0 ... 100), .int(0 ... 100)))
public func discounted(price: Int, percent: Int) -> Int {
    #requires(price >= 0 && price <= 1_000_000 && percent >= 0 && percent <= 100)
    #ensures { $0 >= 0 && $0 <= price }
    return price - price * percent / 100
}
```

Break it (`/ 99` instead of `/ 100`) and press ⌘B. The build fails, and the error sits on the function in the editor:

```
Shop.swift:4:13: error: [SwiftFormal] discounted(price:percent:) breaks its promise: ensures failed: { $0 >= 0 && $0 <= price } when price = 524288, percent = 100
swiftformal: gate: Shop: 2 of 4 promises proved by logic, 1 broken, 1 left to the tests (8 s)
```

### Xcode

1. Build the tool once, in a SwiftFormal checkout: `swift build -c release --product swiftformal`.
2. Add a Run Script phase to the app target, before "Compile Sources", with "Based on dependency analysis" off.
3. Set the build setting `ENABLE_USER_SCRIPT_SANDBOXING = NO`. The script runs `swift build`, which a sandboxed
   script cannot.

```sh
"<SwiftFormal checkout>/.build/release/swiftformal" check --gate --package "$SRCROOT/Packages"
```

- XcodeGen: the same script under `preBuildScripts` with `basedOnDependencyAnalysis: false`.
- Tuist: a `.pre(script:name:basedOnDependencyAnalysis: false)` target script.

Verified with an XcodeGen iOS app on Xcode 27: a broken promise fails the build at the right line.

**Tip:** on the command line, build an iOS app with `-destination 'generic/platform=iOS Simulator'`, not
`-sdk iphonesimulator`. With `-sdk`, Xcode 27 builds macro plugins (`@Verify` and others) for the simulator instead
of the Mac, and the compiler reports "malformed response" from the plugin.

### CI

Run the same command, then the walks:

```sh
swiftformal check --gate --package Packages
swiftformal check --scan Packages:MyTarget --tests Packages:MyTargetTests   # or: swift test
```

### An app target: `--build-log`

Code in the app target itself has no `Sources/<Target>/` for SwiftPM to build. Give the gate the log of a build that
already ran; it reads the target's compile command (with the macro plugin flags) and builds nothing:

```sh
xcodebuild -scheme App -destination 'generic/platform=iOS Simulator' build | tee build.log
swiftformal check --gate --build-log build.log --target App
```

- `--build-log` also takes the folder of Xcode's activity logs.
- It also takes Xcode's build plan: `<DerivedData>/Build/Intermediates.noindex/XCBuildData` (or one `.xcbuilddata`
  folder in it). Xcode writes the plan when a build starts, so a Run Script phase **after Compile Sources** can read
  the plan of the build it runs in (`$OBJROOT/XCBuildData`, with `--scratch-path "$OBJROOT/../.."`). A module that the
  plan holds with two different commands (two architectures) is not used. Turn User Script Sandboxing off for that
  phase.
- `--scratch-path` names that build's folder when it is not `<package>/.build` or the log's folder; `--cache-dir`
  where the command is saved for a later build that compiled nothing.
- Every run checks again: a log is not a build whose inputs a stamp can hash.
- A Run Script phase cannot read the activity log of the build it runs in (Xcode writes it when the build ends); it
  reads the build plan instead. `Scripts/check-examples.sh` runs the log flow on `Examples/GatedPackage`.

### What it checks

- **Which functions:** functions and computed properties marked `@Verify` (also `mutating` methods, and a `get`
  marked `@Verify`). In every target of the package (`Sources/<Target>/`), or only the `--target` ones. Functions
  without a promise are not reported, unless you add [`--no-new-traps`](#no-new-traps---no-new-traps).
- **Not read:** a hand-written `f_requires` / `f_ensures` and a `// sf:verify` comment. Each is an **error** that says
  to write the promise in place with `@Verify`, `#requires` and `#ensures` (`@Verify` alone asks for a proof that
  the function cannot trap).
- **Error:** a broken promise or a trap, for a concrete input.
- **Warning:** a `@Verify` function or promise that logic cannot read yet (a class, a closure it cannot see into,
  undecided within the budget). Only a test can check it. For a `@Verify` function the warning names its walk
  (`#expect(verify_boxed().isProved)`). A computed property, a `mutating` method or a function with nothing to walk
  has no walk: the test must call it. The build cannot see whether such a test exists. `--strict` makes every warning
  an error.
- **`--tests <dir>` (repeatable):** the folders with your walks. The gate reads their `Prove(...)` subjects as text
  and links them to the functions by the rule `swiftformal check` uses: the subject must name the function
  (`"Shop.boxed"`, `"Shop.=="`, `$0.boxed`). A subject that names only the type (`"Shop"`) covers no member, because
  it does not show that the walk calls it. An unproved function with a linked walk becomes a **note** ("left to the
  walk at File.swift:12"); one without a walk is an **error**, as is a promise that no compiled function has. With
  `--strict --tests`, every promise is then proved by logic or covered by a walk. The gate links walks; it does not
  run them (`swift test` does), and it cannot tell that a walk checks the promise itself.
- **Compiler:** only a [pinned compiler](compilers.md) passes. With any other one the gate is an error, before it
  builds anything or reads a stamp. There is no override.
- **Assumptions:** a proof that trusts calls with no body (a binary framework, a module that was not scanned) lists
  them in a note, and the summary counts such proofs: `3 of 4 promises proved by logic (1 assuming calls with no
  body), …` ([types from binary frameworks](scan.md#types-from-binary-frameworks)). `--no-opaque-calls` refuses such
  calls instead: the function is unsupported, and the gate fails.
- **Exit codes:** 0 no error; 1 an error, a target that could not be built, or a trap baseline that cannot be read
  or written; 2 a usage error. A `check` option that does not apply to the gate (`--scan`, `--at`, `--json`, …) is a
  usage error, not ignored. [`--workspace`](#several-packages---workspace) has its own codes.

### No new traps: `--no-new-traps`

An app has functions that may trap today. This option lets you keep them, and fails the gate on a new one. It checks
every function without a promise, in every target with code, and compares with a baseline file that you commit:

```sh
swiftformal check --gate --no-new-traps --update-trap-baseline   # writes <package>/swiftformal-traps.json
swiftformal check --gate --no-new-traps                          # in CI and on build
```

```
Shop.swift:12:46: error: [SwiftFormal] Shop.subscript.getter may trap, and the trap baseline does not list it: traps: Index out of range when i = 0, self = Shop(items: [0 elements of Int])
swiftformal: gate: Shop: 9 functions without a promise may trap, 1 new, 0 fixed, 0 not checked
```

- The baseline lists each module, each function that may trap, and each place: why it traps, and the text of its
  line. It has no line numbers, so moving code changes nothing. Functions with the same name (two private helpers) are
  listed together.
- **New:** a place that is not listed is an error at its `file:line:col`. Editing or renaming something on a
  trapping line makes it a new place: run `--update-trap-baseline` again.
- **Fixed:** a listed place that is not found any more is a note. Run `--update-trap-baseline` again and commit the
  file.
- **`--update-trap-baseline`** records what may trap now; new traps are then notes, not errors. Promises are still
  checked. It writes nothing when a target could not be checked.
- **`--trap-baseline <file>`** names another file. It is read from the current folder. Without a file, every trap is
  new. A file that cannot be read is an error.
- **A list, not a proof:** a function that logic cannot read (`unsupported`, `undecided`) is counted as "not
  checked": a new trap in it is not seen, and its entry is kept. For a function that logic could not search for every
  place it may trap (loops, results that logic does not model), only the number of places is compared, and the gate
  says so. Closures and local functions count for the function that calls them or under their own name.
- A function with a promise is not in the baseline: the gate checks it itself.
- `deinit` bodies are not checked. The initial value of a global, `static` or stored property, and a default argument,
  are checked where code of the module uses them; a trap in one that only another module uses is not seen.
- Changing the baseline file checks the target again, even when nothing else changed.
- It reads and searches every function, so it takes longer than the plain gate. The first run takes longest.

### Several packages: `--workspace`

A repository with more than one package needs one command, not one per package:

```sh
swiftformal check --gate --workspace .
```

```
swiftformal: gate: --workspace: App: no errors
swiftformal: gate: --workspace: Tools: could not be built or read
swiftformal: gate: --workspace: 2 packages: 1 with no errors, 0 failed, 1 not checked, 0 with nothing to check
```

- Every folder with a `Package.swift` under `<dir>` is checked, `<dir>` too. `.build`, `checkouts` and hidden folders
  are not searched. Symlinks are followed; a package also reached through a link is checked once. It is not an Xcode
  workspace (`.xcworkspace`).
- Each package is checked like `--package <dir>`, with its own `.build`, proof cache and
  [trap baseline](#no-new-traps---no-new-traps). Targets are read from its `Package.swift`, so a target with a custom
  `path:` is checked too.
- The other gate options apply to every package. `--package`, `--target`, `--build-log` and `--trap-baseline` do not.
- With `--tests`, a walk counts only for the package whose folder it is in.
- **Exit codes:** 0 no error; 1 an error in some package; 3 no error, but a package could not be built or read; 2 a
  usage error, also when there is no `Package.swift` under `<dir>`. A package with nothing to check is listed as such,
  not as passed.

### Speed: the same `.build`, a stamp and the proof cache

- Targets are built with SwiftPM in the package's own `.build` (the one `swift build` and `swift test` use): no
  second build.
- Xcode's iOS build settings (`SDKROOT`, `ARCHS`, …) are dropped, so Xcode, a terminal and CI run the same check.
- Every target is built (a null build when nothing changed). A target that passed and whose stamp still matches is
  not checked again; its diagnostics are printed again.
- The stamp covers what can break a promise without its own file changing: the local modules it links, every module,
  header and macro its arguments name, every file the compiler read (also a C header included as `"../limits.h"`),
  the manifests, the compiler, SDK, tool and flags. An edit saved during the check is never stamped
  ([what a stamp covers](scan.md#the-proof-cache)).
- A checked target reuses answers for the same code, promises, callees, compiler and flags from the proof cache in
  `<package>/.build/swiftformal/proofs`.
- `--force` checks every target. `--no-proof-cache` also proves everything again.

### Setup problems: `swiftformal doctor`

`swiftformal doctor` (with `--package <dir>`, or in the package folder) checks the setup the gate needs and says how to
fix each problem. It exits 1 when a check needs attention. About the package, it also names:

- **swift-syntax.** A `Package.resolved` that pins a version outside the range SwiftFormal accepts (600 up to 700).
  A branch, revision or prerelease pin is a warning.
- **Dependencies.** A target whose sources `import SwiftFormal` while its `dependencies` do not list the product. It
  builds only while another dependency brings SwiftFormal in. If `Package.swift` cannot be read, this is reported as
  not checked.

## Limits

- A call into another module has no body to read. If that module is a local target the build compiled, it is
  linked. Otherwise the call is an assumption (listed in the note), or, with `--no-opaque-calls`, unsupported.
- **Wide multiplication and division are hard for the SAT prover.** With default settings: an 8-bit index kernel is
  decided in 0.02 s; a 16-bit one with two multiplications was still undecided after 100 000 conflicts (5.1 s); the
  32-bit version was still undecided after 300 000 conflicts (27 s, release build). Narrow the types or move the
  check into a test.
- **Fail closed:** a gated function that may trap, breaks its promise, is undecided, is outside the supported subset,
  was not found, or sits in a file that does not compile is never a silent pass. Remove `@Verify` if the function is
  out of scope.

There is no build plugin: a build-tool plugin cannot load a macro built by the package (`@Verify` itself), so on a
target that uses `@Verify` it could only fail. If a target still applies the pre-0.1.0 gate plugin,
`swiftformal doctor` names it and says to run `swiftformal check --gate` instead.
