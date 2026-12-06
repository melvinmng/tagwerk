#!/usr/bin/python3
"""Report of a repetition run of UI tests: which tests failed or were aborted how often, and (collect mode) which audit findings are flaky.

Reads the logs `iteration-<n>.log` (one xcodebuild test run each) and, in collect mode, the files `collect-<n>.txt` of RUN_DIR. The
iteration numbers only have to be unique and are sorted numerically; a run split over several machines numbers its iterations
globally (see TAGWERK_UI_REPEAT_OFFSET in app/test-all.sh). Used by scripts/stress-audits.sh (local) and by app/test-all.sh and the
"UI report" job of .github/workflows/tests.yml (repetition runs on GitHub Actions, scripts/ci-remote-test.sh).

Usage: stress-report.py RUN_DIR [--collect] [--collect-all] [--all-classes] [--first M] [--expected N]
  --collect      report the findings of the collect files (TEST_RUNNER_AUDIT_COLLECT_FILE) by the number of iterations they appeared in
  --collect-all  like --collect, plus the table per allowlist entry (needs the files of TEST_RUNNER_AUDIT_COLLECT_ALL=1)
  --all-classes  the run covered every audit class: also list the allowlist entries and patterns that no finding matched
  --expected N   iterations M..N (M = --first, default 1) were planned: iterations without a log (a job that timed out or never
                 started) are listed and count as failed, so they cannot vanish from the totals
  --first M      first planned iteration number (default 1)
Exit code: 0 when every test run passed (collect mode: when no expected iteration is missing), 1 when a test failed or was aborted or an expected iteration is missing.
"""
import argparse
import collections
import glob
import os
import re
import sys

parser = argparse.ArgumentParser(description="Report of a repetition run of UI tests.")
parser.add_argument("run_dir")
parser.add_argument("--collect", action="store_true")
parser.add_argument("--collect-all", action="store_true")
parser.add_argument("--all-classes", action="store_true")
parser.add_argument("--expected", type=int, default=0)
parser.add_argument("--first", type=int, default=1)
arguments = parser.parse_args()
run_dir, collect, all_classes, collect_all = arguments.run_dir, arguments.collect or arguments.collect_all, arguments.all_classes, arguments.collect_all
logs = sorted(glob.glob(os.path.join(run_dir, "iteration-*.log")), key=lambda path: int(re.findall(r"\d+", os.path.basename(path))[0]))
def normalize_test_name(raw: str) -> str:
    raw = raw.strip()
    if raw.startswith("-[") and raw.endswith("]"):
        inner = raw[2:-1]
        cls, _, method = inner.partition(" ")
        return f"{cls.rsplit('.', 1)[-1]}/{method}"
    if raw.endswith("()"):
        raw = raw[:-2]
    parts = raw.rsplit(".", 1)
    if len(parts) == 2:
        cls, method = parts
        return f"{cls.rsplit('.', 1)[-1]}/{method}"
    return raw

start_pattern = re.compile(r"^Test [Cc]ase '([^']+)' started\.")
case_pattern = re.compile(r"^Test [Cc]ase '([^']+)' (passed|failed).*?\(([\d.]+) seconds\)")
error_pattern = re.compile(r"error: (?:-?\[(?:\S+\.)?(\S+) (\S+)\]|([^:\s]+\.[^():\s]+(?:\(\))?)) : (.*)")

runs = collections.Counter()
aborted = collections.Counter()
starts = collections.Counter()
failures = collections.Counter()
seconds = collections.defaultdict(float)
messages = collections.defaultdict(collections.Counter)
timeouts = 0
for path in logs:
    with open(path, errors="replace") as handle:
        for line in handle:
            match = start_pattern.match(line)
            if match:
                starts[normalize_test_name(match.group(1))] += 1
                continue
            match = case_pattern.match(line)
            if match:
                name = normalize_test_name(match.group(1))
                runs[name] += 1
                seconds[name] += float(match.group(3))
                if match.group(2) == "failed":
                    failures[name] += 1
                continue
            match = error_pattern.search(line)
            if match:
                if match.group(1) is not None:
                    err_name = f"{match.group(1)}/{match.group(2)}"
                else:
                    err_name = normalize_test_name(match.group(3))
                text = re.sub(r"0x[0-9a-f]+|\d+(\.\d+)?", "N", match.group(4))[:200]
                messages[err_name][text] += 1
            if "Accessibility audit timed out" in line:
                timeouts += 1

# A test that started but has no result line was cut off (crash or test timeout: "Restarting after unexpected exit, crash, or test
# timeout"); it counts as a failed run.
for name in starts:
    aborted[name] = max(0, starts[name] - runs[name])
iteration_numbers = [int(re.findall(r"\d+", os.path.basename(path))[0]) for path in logs]
missing_iterations = sorted(set(range(arguments.first, arguments.expected + 1)) - set(iteration_numbers)) if arguments.expected else []
if arguments.expected:
    print(f"Iterations: {len(logs)} of {arguments.expected - arguments.first + 1} expected")
else:
    print(f"Iterations: {len(logs)}")
if missing_iterations:
    print(f"MISSING iterations (no log: the job timed out, was cancelled or never ran; they count as failed): {', '.join(map(str, missing_iterations))}")
print(f"{'test':<95} {'runs':>5} {'failed':>7} {'aborted':>8} {'mean s':>7}")
for name in sorted(starts):
    mean = seconds[name] / runs[name] if runs[name] else 0.0
    print(f"{name:<95} {starts[name]:>5} {failures[name]:>7} {aborted[name]:>8} {mean:>7.1f}")
print(f"Audit timeout repetitions (\"Accessibility audit timed out\"): {timeouts}")
total_failed = sum(failures.values()) + sum(aborted.values())
print(f"Failed or aborted test runs in total: {total_failed} of {sum(starts.values())}")

if messages:
    print("\nFailure messages, grouped (digits replaced by N):")
    for name, counter in sorted(messages.items()):
        for text, count in counter.most_common():
            print(f"  {count:>3}x {name}: {text}")

if collect:
    findings = collections.defaultdict(set)
    defined, hit = {}, set()
    patterns = collections.defaultdict(list)
    # (entry index or "rule", screen, pattern) -> iterations in which a finding was covered, and the number of findings
    covered = collections.defaultdict(lambda: collections.Counter())
    covered_iterations = collections.defaultdict(set)
    files = sorted(glob.glob(os.path.join(run_dir, "collect-*.txt")))
    for path in files:
        iteration = int(re.findall(r"\d+", os.path.basename(path))[0])
        with open(path, errors="replace") as handle:
            for line in handle:
                if line.startswith("ENTRY-DEFINED "):
                    index, _, description = line[len("ENTRY-DEFINED "):].strip().partition(" | ")
                    defined[int(index)] = description
                    continue
                if line.startswith("ENTRY-HIT "):
                    hit.add(int(line.split()[1]))
                    continue
                if line.startswith("PATTERN-DEFINED "):
                    index, _, pattern = line[len("PATTERN-DEFINED "):].rstrip("\n").partition(" | ")
                    if pattern not in patterns[int(index)]:
                        patterns[int(index)].append(pattern)
                    continue
                accepted = re.search(r" accepted=(?!-)(.+)$", line.rstrip("\n"))
                if accepted:
                    raw = accepted.group(1)
                    index, sep, pattern = raw.partition(":")
                    screen = line.split(" | ", 1)[0]
                    if sep and index.isdigit():
                        covered_key = (int(index), screen, pattern)
                    else:
                        covered_key = (-1, screen, raw)
                    covered[covered_key][iteration] += 1
                    covered_iterations[covered_key].add(iteration)
                    continue
                # The frame is left out: a changing frame is part of what makes a finding flaky, not a different finding.
                key = re.sub(r" frame=.*$", "", line.strip())
                findings[key].add(iteration)
    total = len(files)
    print(f"\nCollected findings that are not on the allowlist, by number of iterations (of {total}):")
    for key, iterations in sorted(findings.items(), key=lambda item: (len(item[1]), item[0])):
        marker = "STABLE" if len(iterations) == total else "FLAKY "
        print(f"  {marker} {len(iterations):>3}/{total}  {key}")
    if not findings:
        print("  none")
    if collect_all:
        def size_of(screen):
            return "AX5/dark" if screen.startswith("AX5/dark ") else "default"
        by_entry = collections.defaultdict(list)
        for (index, screen, pattern), counter in covered.items():
            by_entry[index].append((screen, pattern, sum(counter.values()), len(counter)))
        print(f"\nFindings covered by the allowlist, per entry (findings summed over {total} iteration(s); in brackets: iterations that had it).")
        print("Columns per screen and pattern: findings (iterations). 'default' = default size run, 'AX5/dark' = largest text size in dark mode.")
        for index in sorted(by_entry):
            rows = by_entry[index]
            sums = collections.Counter()
            for screen, _, count, _ in rows:
                sums[size_of(screen)] += count
            title = "fixed rule for findings without an element" if index == -1 else defined.get(index, "?")
            print(f"  [{index if index >= 0 else 'rule'}] {title}")
            print(f"      total {sum(sums.values())}: default {sums['default']}, AX5/dark {sums['AX5/dark']}")
            for screen, pattern, count, iterations_with in sorted(rows):
                print(f"      {screen:<55} {pattern[:70]:<70} {count:>4} ({iterations_with}/{total})")
        if all_classes:
            print("\nPatterns of allowlist entries that covered no finding in any iteration (entry | pattern):")
            matched = collections.defaultdict(set)
            for (index, _, pattern) in covered:
                matched[index].add(pattern)
            unmatched = 0
            for index in sorted(patterns):
                for pattern in patterns[index]:
                    if pattern not in matched[index]:
                        unmatched += 1
                        print(f"  [{index}] {defined.get(index, '?').split(' | ')[0]} | {pattern}")
            print(f"  {unmatched} pattern(s) without a finding")
    if all_classes:
        dead = [index for index in sorted(defined) if index not in hit]
        print(f"\nAllowlist entries that no finding matched in any iteration ({len(dead)} of {len(defined)}; index | type | screens | first labels):")
        for index in dead:
            print(f"  [{index}] {defined[index]}")
    sys.exit(1 if missing_iterations else 0)

sys.exit(1 if total_failed or missing_iterations else 0)
