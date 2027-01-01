# Crash map: `swiftformal crashes`

Which lines of your app can crash it? The compiler puts a check before every operation that can fail, and removes the
checks it can show never fail. The crash map reads your **built** program and lists the checks that are left, at your
lines. You write nothing, and nothing runs.

It is not a proof. A listed line stops the app only for some inputs, and it may be that no such input can happen.
A line that is not listed can still crash ([limits](#what-it-does-not-see)). To prove something, use
[`swiftformal check`](scan.md).

## Use it

Build the tool once, in a SwiftFormal checkout: `swift build -c release --product swiftformal`.

```sh
swiftformal crashes build/App.xcarchive     # an archive: every program in the app
swiftformal crashes path/to/App.app         # a built app; its dSYM is next to it
swiftformal crashes --package .             # a Swift package: builds it for release (for macOS), then reads it
```

A package that builds only for iOS cannot use `--package`: build the app that uses it and read the app.

In an app or archive, every program file is read, wherever it is: frameworks, extensions, watch apps, services and
helpers. A program that cannot be read (no dSYM with its UUID, or no arm64 code) is named in a `Not read:` line, and
as a warning with `--format xcode` and `--format github`. Its crash checks are not listed.

Run it in the folder of your sources, or name that folder with `--source-root`. Only lines of files under it are
listed; `.build`, `SourcePackages`, `checkouts`, `Pods` and `DerivedData` are skipped, and `--exclude <text>` skips more.

```
main.swift
  1  Index out of range — element(_:_:)
  2  Division by zero; Division results in an overflow — ratio(_:_:)

3 crash checks on 2 lines of your code.
Read app, 3 functions of yours.
A listed line stops the app only for some inputs, which the crash map does not look for. A line that is not listed can still crash: inside Apple's frameworks, out of memory or stack, a deadlock or a data race.
```

Each row is a line, why it can stop, and the function. `(in dropFirst(_:))` means the check is inside that standard
library function, called on your line.

**Build for release.** A Release build of an app has a dSYM by default. In a Debug build the compiler removes almost no
checks, so the list is long and says little. The tool reads arm64 code (macOS and iOS); for a binary elsewhere, pass
its dSYM with `--dsym`.

## In CI: fail on a new crash check

Record what you have today, commit the file, and fail the build when a change adds a spot:

```sh
swiftformal crashes --package . --baseline crashes.json --update-baseline   # once
swiftformal crashes --package . --baseline crashes.json                     # in CI: exit 1 on a new spot
```

The baseline holds each spot by file, function and reason, not by line number, so editing other lines changes nothing.
A second check of the same kind in the same function is new. A new compiler can keep or remove different checks: record
the baseline again when you change Xcode.

The baseline also holds the names of the programs that could not be read. A later run stops with an error if another
one cannot be read, or if one it read before is missing, so checks never disappear unseen.

`--format github` writes GitHub Actions annotations, `--format xcode` writes `file:line: warning:` lines, and `--json`
writes the whole report.

Exit codes: `0` listed, or nothing new; `1` a spot the baseline does not have; `2` a usage, build or read error.

## What it does not see

- Crashes inside Apple's frameworks and Objective-C code: force-unwraps and exceptions there are not in your program.
- Memory faults (unsafe pointers), running out of memory or stack, deadlocks, data races.
- `assert` and `assertionFailure`: release builds remove them.
- Code built with `-Ounchecked`: it removes the checks, not the bugs.
- Code the build left out: an unused function the linker stripped, or a file not in the targets you built.
- Some library checks of the standard library's own work, hidden because your code rarely causes them (for example a
  sort whose comparison is not consistent). `--include-library-checks` lists them.

When the optimizer drops the line of a check, the spot is listed at the function's first line. Checks it cannot place
at all are counted in the summary, never silently dropped.
