# Generate: walk domains for a binary framework

**Maintainer-only.** `sfgen` is an internal tool, not a product: `swiftformal` has no command for it. It is built
from a checkout with `swift build --product sfgen`. It is a build-time tool for macOS with two commands: `symbols`
asks the compiler for a framework's symbol graph, and `domains` turns that graph into walk domains. It never runs
your code; the walks you write over its domains do ([Walk guide](walk.md)).

Pre-release builds also had `sfgen generate` and `sfgen prune`, which wrote a walk for every `Rule` of one app.
0.2 removed them; write `Prove(it:over:)` walks over the generated domains instead.

## Domains for a binary framework

`sfgen domains` writes [walk domains](walk.md#types-from-binary-frameworks) for the types of a framework you only
have as a binary, so `Prove(it: f, over: .reward)` needs no hand-listed values:

```
sfgen symbols --module <Module> --framework-dir <dir> --access-level internal --out <dir>/sg
sfgen domains --symbols <dir>/sg --import <Module> --out Tests/AppTests/GeneratedDomains.swift \
  [--manifest domains.tsv] [--exclude exclude.tsv]
```

- **Source of truth: the symbol graph.** `swift symbolgraph-extract` reads the binary `.swiftmodule` and the
  Objective-C headers and API notes through the clang importer, so it sees Objective-C classes, their initializers
  and the Swift names, with no knowledge of Kotlin. SKIE's sealed enums (`__Sealed`) are internal, hence
  `--access-level internal`; the generator uses only public declarations. The same works for any closed-source
  framework.
- **What it writes**, one `extension Domain where Value == T { static var t: Self }` per type, sorted by name:
  - a `CaseIterable` enum (SKIE's Kotlin enums are): its `allCases`, complete only if, when the walk runs, it
    lists as many distinct values as the graph declares cases, and a `switch` over the cases that stops compiling
    when one is added or removed. A hand-written `allCases` that leaves a case out gives a sample; an enum with a
    case that carries values or is unavailable, or one imported from C, is bounded;
  - a sealed hierarchy (an `onEnum(of:)` switch over a class): the union of one domain per subclass, plus a
    `switch` over the sealed enum that stops compiling when a case is added or removed;
  - a Kotlin `object`: its `shared` singleton;
  - a class with a public initializer: the initializer over the product of its fields' domains. Finite fields
    (`Bool`, enums, other generated types) are complete; `Int`, `Double`, `String` and arrays use boundary
    samples, and the domain is then `bounded`. So is a class whose state can change after it is built: a
    settable property or a method, its own or one it inherits from any superclass (the sealed base included), or
    a superclass the graph does not describe.
- **Honest verdicts.** A sampled field makes the domain incomplete, so a walk over it says `bounded`. Each domain's
  doc comment says `exhaustive` or `bounded (why)`, and the manifest lists every type with its status and, for a
  skipped one, the reason (no public initializer, generic, open class, recursive, a protocol without `onEnum`).
  [Known issue 18](../KNOWN-ISSUES.md#18-generated-domains-for-binary-frameworks-by-design) lists what an
  exhaustive domain assumes.
- Output is deterministic and type-checks. On a real Kotlin Multiplatform framework it covered 1,242 of 2,116
  candidate types in 0.6 s (487 exhaustive, 755 bounded) and skipped 874, each with a reason; the file type-checks
  with no diagnostic, and walks over it run on the iOS simulator.

## Limits

- `bounded` is not a proof. Most types of a large framework have fields too big to enumerate.
- Types that need a hand-built value (generics, closures, tuples, dictionaries, private types) are skipped with a
  reason, not guessed.
- **A Kotlin exception ends the process.** `LocalDate(year:month:day:)` throws on `month = -1`, and Kotlin/Native
  turns that into an abort, not a Swift error. Any Kotlin type with a validating initializer needs values it accepts.
