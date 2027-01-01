#!/usr/bin/env python3
"""Verdict fuzzer: try to break Scan's answers by running the code.

    swift build --product sfverify
    python3 Scripts/fuzz-verdicts.py --seed 1 --rounds 5 --functions 60
    python3 Scripts/fuzz-verdicts.py --seed 1 --optimize        # -O SIL against an -O binary

Each round writes random Swift functions, asks `sfverify --json` for verdicts, then compiles the same file with a
driver and runs it:
- a `safe` function is called with boundary and random inputs. A trap is a false `safe`: a soundness bug (P0).
- every counterexample of a `mayTrap` function is run. An input that does not trap is a false alarm.
- every function must be in the report.
Exit 1 on any of these; the failing round stays in --out. Needs the pinned compiler.
"""
import argparse
import itertools
import json
import pathlib
import random
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
WIDTHS = {"Int": 64, "Int8": 8, "UInt8": 8, "Int16": 16, "UInt16": 16, "Int32": 32, "UInt32": 32, "UInt": 64}
SMALL = ["Int8", "UInt8", "Int16", "Int32", "Int"]


def signed(kind):
    return not kind.startswith("U")


def boundaries(kind):
    width = WIDTHS[kind]
    low, high = (-(1 << (width - 1)), (1 << (width - 1)) - 1) if signed(kind) else (0, (1 << width) - 1)
    return sorted({value for value in (low, low + 1, -2, -1, 0, 1, 2, 3, 7, high - 1, high) if low <= value <= high})


def random_value(rng, kind):
    width = WIDTHS[kind]
    low, high = (-(1 << (width - 1)), (1 << (width - 1)) - 1) if signed(kind) else (0, (1 << width) - 1)
    return rng.choice(boundaries(kind)) if rng.random() < 0.5 else rng.randint(low, high)


class Function:
    """One random function: straight-line `let`s over typed variables, so type checking stays fast."""

    def __init__(self, rng, index, earlier):
        self.rng, self.name, self.earlier = rng, f"f{index}", earlier
        self.variables = []  # (name, type)
        self.params = []
        for position in range(rng.randint(1, 3)):
            kind = rng.choice(SMALL + ["Bool", "Int8?", "Int?"])
            self.params.append((f"p{position}", kind))
        self.variables += self.params
        self.lines = []
        self.counter = 0
        for _ in range(rng.randint(2, 9)):
            self.statement()
        self.lines.append(f"return {self.result()}")

    def of(self, kind):
        return [name for name, found in self.variables if found == kind]

    def new(self):
        self.counter += 1
        return f"v{self.counter}"

    def let(self, kind, expression):
        name = self.new()
        self.lines.append(f"let {name}: {kind} = {expression}")
        self.variables.append((name, kind))

    def integer(self, kind):
        """A variable of `kind`, made by a conversion when there is none."""
        found = self.of(kind)
        if found:
            return self.rng.choice(found)
        sources = [name for name, other in self.variables if other in WIDTHS]
        if sources:
            self.let(kind, f"{kind}(truncatingIfNeeded: {self.rng.choice(sources)})")
        else:
            self.let(kind, str(self.rng.choice([v for v in boundaries(kind) if v != 0])))
        return self.variables[-1][0]

    def operand(self, kind, nonzero=False):
        if self.rng.random() < 0.3:
            value = self.rng.choice([v for v in boundaries(kind) if not (nonzero and v == 0)])
            return f"({value})" if value < 0 else str(value)  # `..<-1` does not parse
        return self.integer(kind)

    def condition(self):
        rng = self.rng
        kind = rng.choice(SMALL)
        a = self.integer(kind)
        compare = f"{a} {rng.choice(['<', '<=', '==', '!=', '>', '>='])} {self.operand(kind)}"
        choices = [compare] * 4 + [
            f"{a}.isMultiple(of: {self.operand(kind)})",
            f"{a}.signum() == {rng.choice([-1, 0, 1]) if signed(kind) else rng.choice([0, 1])}",
            f"{a}.addingReportingOverflow({self.operand(kind)}).overflow",
            f"(0..<{self.operand(kind)}).contains({a})" if signed(kind) else f"{a} > {self.operand(kind)}",
        ]
        bools = self.of("Bool")
        if bools:
            choices += [f"!{rng.choice(bools)}", f"{rng.choice(bools)} && {compare}"]
        optionals = self.of("Int8?") + self.of("Int?")
        if optionals:
            choices.append(f"{rng.choice(optionals)} == nil")
        return rng.choice(choices)

    def statement(self):
        rng = self.rng
        # Loops are rare: without `#invariant` Scan says unsupported, which tests nothing.
        shape = rng.choice(["binary"] * 12 + ["unary", "convert", "pick", "index", "optional", "switch",
                                              "guard", "precondition", "struct", "enum"] * 2
                           + ["bool", "call", "loop"])
        kind = rng.choice(SMALL)
        if shape == "binary":
            a = self.integer(kind)
            op = rng.choice(["+", "-", "*", "/", "%", "&+", "&-", "&*", "&", "|", "^", "<<", ">>", "&<<", "&>>"])
            self.let(kind, f"{a} {op} {self.operand(kind, nonzero=op in '/%')}")
        elif shape == "unary":
            a = self.integer(kind)
            forms = [f"min({a}, {self.operand(kind)})", f"max({a}, {self.operand(kind)})", f"~{a}",
                     f"{a}.multipliedReportingOverflow(by: {self.operand(kind)}).partialValue",
                     f"{kind}({a}.nonzeroBitCount)", f"{kind}(truncatingIfNeeded: {a}.magnitude)"]
            if signed(kind):
                forms += [f"-{a}", f"abs({a})"]
            self.let(kind, rng.choice(forms))
        elif shape == "convert":
            source = rng.choice(list(WIDTHS))
            a = self.integer(source)
            form = rng.choice([f"{kind}({a})", f"{kind}(truncatingIfNeeded: {a})", f"{kind}(clamping: {a})",
                               f"{kind}(exactly: {a}) ?? {self.operand(kind)}"])
            self.let(kind, form)
        elif shape == "bool":
            self.let("Bool", self.condition())
        elif shape == "pick":
            condition = self.condition()
            self.let(kind, f"{condition} ? {self.integer(kind)} : {self.operand(kind)}")
        elif shape == "index":
            elements = ", ".join(self.operand(kind) for _ in range(3))
            index = self.integer(rng.choice(["Int8", "UInt8", "Int"]))
            position = rng.choice([f"Int({index})", f"Int({index} % 4)", f"Int(truncatingIfNeeded: {index}) & 3"])
            self.let(kind, f"[{elements}][{position}]")
        elif shape == "optional":
            optional = rng.choice(["Int8?", "Int?"])
            base = optional[:-1]
            existing = self.of(optional)
            if existing and rng.random() < 0.7:
                source = rng.choice(existing)
                self.let(base, rng.choice([f"{source} ?? {self.operand(base)}", f"{source}!",
                                           f"{source}.map {{ $0 &+ 1 }} ?? {self.operand(base)}"]))
            else:
                self.let(optional, f"{self.condition()} ? {self.integer(base)} : nil")
        elif shape == "loop":
            total, count = self.new(), self.integer("Int8")
            self.lines.append(f"var {total}: {kind} = {self.operand(kind)}")
            step = rng.choice(["+=", "&+=", "-=", "*="])
            self.lines.append(f"for i in 0..<Int(max(0, min({count}, {rng.randint(1, 4)}))) "
                              f"{{ {total} {step} {kind}(i) }}")
            self.variables.append((total, kind))
        elif shape == "switch":
            a = self.integer(kind)
            low, high = sorted(rng.sample(range(1, 40), 2))
            name = self.new()
            self.lines.append(f"let {name}: {kind} = switch {a} {{ case ..<{low}: {self.operand(kind)}\n"
                              f"    case {low}...{high}: {self.operand(kind)}\n    default: {self.integer(kind)} }}")
            self.variables.append((name, kind))
        elif shape == "guard":
            self.lines.append(f"guard {self.condition()} else {{ return 0 }}")
        elif shape == "precondition":
            self.lines.append(f"precondition({self.condition()} || {self.condition()})")
        elif shape == "call" and self.earlier:
            callee = rng.choice(self.earlier)
            arguments = []
            for label, param in callee.params:
                if param in WIDTHS:
                    arguments.append(self.operand(param))
                elif param == "Bool":
                    arguments.append(self.condition())
                else:
                    arguments.append(self.rng.choice(self.of(param) + ["nil"]))
            self.let("Int", f"{callee.name}({', '.join(arguments)})")
        elif shape == "struct":
            name = self.new()
            self.lines.append(f"var {name} = Pair(a: {self.integer('Int8')}, b: {self.condition()})")
            self.lines.append(f"if {self.condition()} {{ {name}.a {rng.choice(['+=', '&-=', '*='])} "
                              f"{self.operand('Int8')} }}")
            self.let("Int8", f"{name}.b ? {name}.a : {self.operand('Int8')}")
        elif shape == "enum":
            a = self.integer("Int8")
            name = self.new()
            self.lines.append(f"let {name}: Shape = {self.condition()} ? .one({a}) : "
                              f"({self.condition()} ? .two({a}, {self.integer('Int8')}) : .none)")
            out = self.new()
            self.lines.append(f"let {out}: Int8 = switch {name} {{ case .none: {self.operand('Int8')}\n"
                              f"    case .one(let x): x {rng.choice(['+', '&*'])} {self.operand('Int8')}\n"
                              f"    case let .two(x, y): x {rng.choice(['-', '/', '%'])} y }}")
            self.variables.append((out, "Int8"))

    def result(self):
        integers = [(name, kind) for name, kind in self.variables if kind in WIDTHS]
        if not integers:
            return "0"
        name, kind = integers[-1]
        return name if kind == "Int" else f"Int(truncatingIfNeeded: {name})"

    def source(self):
        params = ", ".join(f"_ {name}: {kind}" for name, kind in self.params)
        body = "\n".join("    " + line for line in self.lines)
        return f"func {self.name}({params}) -> Int {{\n{body}\n}}\n"


HEADER = """struct Pair { var a: Int8; var b: Bool }
enum Shape { case none, one(Int8), two(Int8, Int8) }

"""


def literal(value):
    if value is None:
        return "nil"
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


def inputs_for(rng, function, limit):
    pools = []
    for _, kind in function.params:
        if kind == "Bool":
            pools.append([True, False])
        elif kind.endswith("?"):
            pools.append([None] + boundaries(kind[:-1]))
        else:
            pools.append(boundaries(kind))
    combos = list(itertools.product(*pools))
    if len(combos) > limit:
        combos = rng.sample(combos, limit // 2)
    randoms = []
    for _ in range(limit // 4):
        randoms.append(tuple(
            rng.choice([True, False]) if kind == "Bool"
            else (None if rng.random() < 0.1 else random_value(rng, kind[:-1])) if kind.endswith("?")
            else random_value(rng, kind)
            for _, kind in function.params))
    return combos + randoms


def driver(functions, cases, counterexamples):
    """main.swift: `run N` calls the cases of function N and later; `ce K` runs counterexample K."""
    out = ["#if canImport(Darwin)\nimport Darwin\n#else\nimport Glibc\n#endif",
           "@inline(never) func sink(_ value: Int) { if value == Int.min &+ 12345 { print(value) } }",
           "func note(_ text: String) { fputs(text + \"\\n\", stderr) }",
           "let mode = CommandLine.arguments[1], start = Int(CommandLine.arguments[2])!"]
    for index, function in enumerate(functions):
        if index not in cases:
            continue
        kinds = [kind for _, kind in function.params]
        element = f"({', '.join(kinds)})" if len(kinds) > 1 else kinds[0]
        rows = ", ".join(
            "(" + ", ".join(map(literal, case)) + ")" if len(kinds) > 1 else literal(case[0])
            for case in cases[index])
        arguments = ", ".join(f"x.{i}" for i in range(len(kinds))) if len(kinds) > 1 else "x"
        out.append(f"let c{index}: [{element}] = [{rows}]")
        out.append(f"if mode == \"run\" && start <= {index} {{ for (n, x) in c{index}.enumerated() "
                   f"{{ note(\"{index} \\(n)\"); sink({function.name}({arguments})) }} }}")
    out.append("if mode == \"ce\" {\n    switch start {")
    for index, (function, values) in enumerate(counterexamples):
        out.append(f"    case {index}: sink({functions[function].name}({', '.join(values)}))")
    out.append("    default: break\n    }\n}\nexit(0)")
    return "\n".join(out) + "\n"


def run(command, **options):
    return subprocess.run(command, capture_output=True, text=True, **options)


def compile_driver(directory, optimize):
    flags = ["-O"] if optimize else ["-Onone"]
    return run(["xcrun", "swiftc", *flags, "-module-name", "Sample", "Fuzz.swift", "main.swift", "-o", "driver"],
               cwd=directory)


def rejected(functions, errors):
    """The functions the compiler rejected (a template mistake), and their callers."""
    lines, start, bad = [int(n) for n in re.findall(r"Fuzz\.swift:(\d+):\d+: error", errors)], HEADER.count("\n") + 1, []
    for function in functions:
        end = start + function.source().count("\n")
        if any(start <= line < end for line in lines):
            bad.append(function)
        start = end + 1
    for function in functions:
        if any(callee in bad and f"{callee.name}(" in function.source() for callee in function.earlier):
            bad.append(function)
    return bad


def round_of(seed, options, sfverify):
    rng = random.Random(seed)
    functions = []
    for index in range(options.functions):
        functions.append(Function(rng, index, functions[-8:] if rng.random() < 0.3 else []))
    directory = pathlib.Path(options.out) / f"seed-{seed}{'-O' if options.optimize else ''}"
    directory.mkdir(parents=True, exist_ok=True)
    command = [str(sfverify), "Fuzz.swift", "--json"] + (["-O"] if options.optimize else [])
    while True:
        (directory / "Fuzz.swift").write_text(HEADER + "\n".join(function.source() for function in functions))
        scan = run(command, cwd=directory, timeout=options.timeout)
        try:
            report = json.loads(scan.stdout)
            break
        except json.JSONDecodeError:
            bad = rejected(functions, scan.stderr)
            if not bad:
                print(f"seed {seed}: sfverify gave no report (exit {scan.returncode}): "
                      f"{scan.stderr[-800:]}{scan.stdout[-800:]}")
                return 1, {}
            print(f"seed {seed}: dropped {len(bad)} function(s) that do not compile")
            functions = [function for function in functions if function not in bad]
    (directory / "report.json").write_text(scan.stdout)

    by_name = {f["name"].split("(")[0]: f for f in report["functions"]}
    counts, cases, counterexamples, described = {}, {}, [], []
    failures = 0
    for index, function in enumerate(functions):
        found = by_name.get(function.name)
        if not found:
            print(f"seed {seed}: NOT CHECKED: {function.name} is missing from the report")
            failures += 1
            continue
        status = found["status"]
        counts[status] = counts.get(status, 0) + 1
        if status == "safe":
            cases[index] = inputs_for(rng, function, options.inputs)
        elif status == "mayTrap":
            for example in [found.get("counterexample")] + found.get("moreTraps", []):
                if not example:
                    continue
                named = dict(text.split(" = ", 1) for text in example["inputs"] if " = " in text)
                values = [named.get(name) for name, _ in function.params]
                if all(v is not None and re.fullmatch(r"-?\d+|true|false|nil", v) for v in values):
                    counterexamples.append((index, values))
                    described.append(example)
    (directory / "main.swift").write_text(driver(functions, cases, counterexamples))
    built = compile_driver(directory, options.optimize)
    if built.returncode != 0:
        print(f"seed {seed}: the driver did not compile:\n{built.stderr[:1500]}")
        return 1, counts

    start = 0
    while True:
        result = run(["./driver", "run", str(start)], cwd=directory, timeout=options.timeout)
        if result.returncode == 0:
            break
        last = result.stderr.strip().splitlines()
        marker = next((line for line in reversed(last) if re.fullmatch(r"\d+ \d+", line)), None)
        if marker is None:
            print(f"seed {seed}: the driver stopped before any call: {result.stderr[-500:]}")
            return 1, counts
        index, case = map(int, marker.split())
        values = ", ".join(map(literal, cases[index][case]))
        print(f"seed {seed}: FALSE SAFE: {functions[index].name}({values}) trapped\n{functions[index].source()}")
        failures += 1
        start = index + 1
    for position, (index, values) in enumerate(counterexamples):
        result = run(["./driver", "ce", str(position)], cwd=directory, timeout=options.timeout)
        if result.returncode == 0:
            print(f"seed {seed}: FALSE ALARM: {functions[index].name}({', '.join(values)}) did not trap, though "
                  f"sfverify reported {described[position]['failure']}\n{functions[index].source()}")
            failures += 1
    counts["counterexamples run"] = len(counterexamples)
    return failures, counts


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--seed", type=int, default=1, help="first seed (default 1)")
    parser.add_argument("--rounds", type=int, default=1, help="seeds to try, from --seed on (default 1)")
    parser.add_argument("--functions", type=int, default=60, help="functions per round (default 60)")
    parser.add_argument("--inputs", type=int, default=200, help="inputs per safe function (default 200)")
    parser.add_argument("--optimize", action="store_true", help="verify -O SIL and run an -O binary")
    parser.add_argument("--sfverify", default=str(ROOT / ".build/debug/sfverify"))
    parser.add_argument("--out", default=None, help="folder for the generated files (default: a temporary one)")
    parser.add_argument("--timeout", type=int, default=900, help="seconds per step (default 900)")
    options = parser.parse_args()
    sfverify = pathlib.Path(options.sfverify).resolve()
    if not sfverify.exists():
        sys.exit(f"{sfverify} is missing: run `swift build --product sfverify`")
    options.out = options.out or tempfile.mkdtemp(prefix="sf-fuzz-")

    failures, totals = 0, {}
    for seed in range(options.seed, options.seed + options.rounds):
        found, counts = round_of(seed, options, sfverify)
        failures += found
        print(f"seed {seed}: " + ", ".join(f"{key} {value}" for key, value in sorted(counts.items())))
        for key, value in counts.items():
            totals[key] = totals.get(key, 0) + value
    print("total: " + ", ".join(f"{key} {value}" for key, value in sorted(totals.items())))
    print(f"{failures} wrong answer(s); files in {options.out}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
