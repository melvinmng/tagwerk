#!/usr/bin/env python3
"""Check the Remote inventory and test references without claiming that the tests ran."""
from collections import Counter, defaultdict
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "app"
KIT = APP / "Packages/GitHubKit/Sources/GitHubKit"
CATALOG = ROOT / "docs/superpowers/specs/2026-12-26-remote-verifikation.md"
FUNCTION = re.compile(
    r"^ *(?:(?:private|fileprivate|public|mutating|static|class|package|internal|final|nonisolated) +)*func +(\w+)\b",
    re.MULTILINE,
)
TEST = re.compile(r"^ *(?:@Test\b[^\n]*?(?:\n +| +)func +(\w+)|func +(test\w+))\(", re.MULTILINE)


def main():
    actual = Counter((path.stem, function) for path in KIT.rglob("*.swift")
                     for function in FUNCTION.findall(path.read_text(encoding="utf-8")))
    inventory = Counter()
    references = set()
    errors = []
    rows = 0
    for number, line in enumerate(CATALOG.read_text(encoding="utf-8").splitlines(), start=1):
        if not line.startswith("| ") or line.startswith(("| Bereich |", "| Datei in GitHubKit |", "| ---")):
            continue
        columns = [cell.strip().strip("`") for cell in line.strip("|").split("|")]
        if len(columns) == 5:
            file, functions = columns[:2]
            inventory.update((file, name.strip("`")) for name in functions.split(", "))
        elif len(columns) != 4:
            errors.append(f"Unexpected table columns on line {number}")
            continue
        rows += 1
        for value in columns[-2:]:
            if not re.fullmatch(r"\w+Tests\.\w+", value):
                errors.append(f"Missing test reference on line {number}")
            else:
                references.add(tuple(value.split(".")))
    for side, delta in [("Missing", actual - inventory), ("Outdated", inventory - actual)]:
        for (file, name), count in sorted(delta.items()):
            errors.append(f"{side}: {file}.{name} ({count} declarations)")

    tests = defaultdict(set)
    needed = {file for file, _ in references}
    for path in APP.rglob("*Tests.swift"):
        if path.stem not in needed or not any(part.endswith("Tests") for part in path.parts[:-1]):
            continue
        for unit, ui in TEST.findall(path.read_text(encoding="utf-8")):
            tests[path.stem].add(unit or ui)
    for file, name in sorted(references):
        if name not in tests[file]:
            errors.append(f"Test not found: {file}.{name}")
    if not actual or not references or errors:
        print("\n".join(errors) or "Empty inventory", file=sys.stderr)
        return 1
    print(f"Remote inventory: {sum(actual.values())} function declarations, {rows} rows, "
          f"{len(references)} distinct test references. Test execution is separate.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
