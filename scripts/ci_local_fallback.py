"""Local fallback of scripts/ci-remote-test.py: decides whether a test selection runs on this Mac instead of on GitHub, and runs it there.

GitHub gives the repository five macOS jobs (label xcode-27) at the same time; when they are taken, a manual run waits in the queue for
hours. This module lets scripts/ci-remote-test.py (--where auto) run a small selection on the Mac of the owner instead, but only while the
Mac has room for it, and move the run to GitHub when that changes. Nothing here is used by the pull request checks.

Parts (all of them take their commands, clock and file system access as arguments, so scripts/tests/test_ci_local_fallback.py runs them
without a network, without xcodebuild and without sysctl):
  Settings           thresholds with their defaults; every one can be changed by an environment variable (see Settings.from_env)
  parse_*            readers of the output of sysctl and pmset
  read_snapshot      one measurement of this Mac (memory pressure, swap, load, power, disk, locks)
  evaluate_start_gate / evaluate_run_gate / GateMonitor   the gate before the start and the monitor during the run
  summarize_runs / fetch_github_load                       the demand on the five macOS jobs of GitHub
  decide             auto / github / local -> where the run goes and why
  LocalRunner        worktree at the pushed commit, app/test-all.sh under supervision, abort, cleanup

The gate. Measured on the owner's Mac (M4, 10 logical CPUs: 4 performance + 6 efficiency cores, 16 GB) while the owner worked normally:
load average 11.9 / 9.2 / 7.5, memory pressure level 1 (normal), swap used 7.05 of 8 GB. Two consequences:
  * Memory pressure is the signal. kern.memorystatus_vm_pressure_level is 1 (normal), 2 (warn) or 4 (critical) and is what macOS itself
    uses to decide that apps must give memory back. A run starts only at 1 and is stopped when it is 2 or higher for a minute.
  * The load average and the swap size are not usable as limits. The load average counts runnable threads including the efficiency cores
    and threads that wait for I/O, and macOS runs interactive work at a higher quality of service than a test run, so a load of 12 on
    10 CPUs is a Mac that is still pleasant to use. Swap stays full for hours after the pressure is gone (7 GB used at pressure 1), so an
    absolute swap limit would never open. The load average is therefore only a generous start criterion (1.5 x the CPUs), never a reason
    to stop a run (the run itself is the load), and swap is used as growth over the value at the start of the run.
"""
import dataclasses
import fcntl
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PRESSURE_NORMAL, PRESSURE_WARN, PRESSURE_CRITICAL = 1, 2, 4
PRESSURE_LABELS = {PRESSURE_NORMAL: "normal", PRESSURE_WARN: "warn", PRESSURE_CRITICAL: "critical"}

# The label of the macOS runners of the repository (runs-on of .github/workflows/tests.yml).
MACOS_LABEL = "xcode-27"
# Run states of GitHub that still need or hold a runner (the API calls them status).
OPEN_RUN_STATES = ("queued", "in_progress", "waiting", "pending", "requested")
# A run whose job "Changes" has not finished has no macOS jobs yet (the matrix is created afterwards); it counts as this many.
UNEXPANDED_RUN_JOBS = 1

SIMULATOR_POOL_PREFIX = "Tagwerk Tests Slot"

SIMULATOR_ID_LINE = re.compile(r"^==> setup: .*platform=iOS Simulator,id=([0-9A-Fa-f-]{36})")
SIMULATOR_READY_LINE = re.compile(r"simulator \S+: ready after")
# Lines of the output of app/test-all.sh that are echoed to the console; the complete output goes to the log file of the stage.
ECHO_LINE = re.compile(r"^==> |^\s+(build succeeded|test run took|UI tests:|taking the UI|preparing the simulator|simulator \S+: ready|"
                       r"repetition \d+|\d+ UI test|running the UI tests)|FAILED|HUNG|STOPPED BY|INCOMPLETE|RUN BUDGET|error:|ALL (TESTS|BUILDS)")


class SettingsError(Exception):
    """An environment variable has a value that cannot be used."""


@dataclasses.dataclass
class Settings:
    """Thresholds of the local fallback. Defaults and reasons: see the module docstring and README ("Lange Läufe auf GitHub")."""
    load_factor: float = 1.5            # start only below load_factor x CPUs (1-minute load average); a weak criterion, see above
    swap_growth_gb: float = 1.5         # abort when swap used grew by more than this since the start of the run
    disk_free_gb: float = 25.0          # start only with this much free space (a cold build, DerivedData and the simulator need about 10)
    grace_seconds: float = 60.0         # the gate has to stay closed this long before the run is moved to GitHub
    interval_seconds: float = 15.0      # time between two measurements during the run
    budget_minutes: float = 30.0        # a run starts locally only when its estimate fits; it is moved to GitHub at twice this time
    job_limit: int = 5                  # macOS jobs that GitHub runs at the same time for this repository
    require_ac: bool = True             # start only on AC power
    priority: str = "utility"           # utility | background | nice | none: how the test script is started (see priority_prefix)
    terminate_wait_seconds: float = 150.0   # how long an aborted run may take to stop itself before it is killed
    local_overhead_seconds: float = 600.0   # estimate: worktree, cold build and simulator boot (measured on an M4: 150 s build + 50 s boot + setup, about 210 s)
    local_fast_seconds: float = 1200.0      # estimate: the fast stage (package and app unit tests) of a local run

    @classmethod
    def from_env(cls, env):
        """Reads the TAGWERK_CI_* variables of `env`:
        TAGWERK_CI_LOAD_FACTOR, TAGWERK_CI_SWAP_GROWTH_GB, TAGWERK_CI_DISK_FREE_GB, TAGWERK_CI_GATE_GRACE_SECONDS,
        TAGWERK_CI_GATE_INTERVAL_SECONDS, TAGWERK_CI_LOCAL_BUDGET_MINUTES, TAGWERK_CI_MACOS_JOB_LIMIT, TAGWERK_CI_REQUIRE_AC (1 or 0),
        TAGWERK_CI_PRIORITY, TAGWERK_CI_TERMINATE_WAIT_SECONDS, TAGWERK_CI_LOCAL_OVERHEAD_SECONDS, TAGWERK_CI_LOCAL_FAST_SECONDS."""
        settings = cls()

        def number(name, current, kind=float, minimum=0.0):
            raw = env.get(name, "").strip()
            if not raw:
                return current
            try:
                value = kind(raw)
            except ValueError:
                raise SettingsError(f"{name}={raw!r} is not a number")
            if value < minimum:
                raise SettingsError(f"{name}={raw!r} must be at least {minimum}")
            return value

        settings.load_factor = number("TAGWERK_CI_LOAD_FACTOR", settings.load_factor, minimum=0.1)
        settings.swap_growth_gb = number("TAGWERK_CI_SWAP_GROWTH_GB", settings.swap_growth_gb)
        settings.disk_free_gb = number("TAGWERK_CI_DISK_FREE_GB", settings.disk_free_gb)
        settings.grace_seconds = number("TAGWERK_CI_GATE_GRACE_SECONDS", settings.grace_seconds)
        settings.interval_seconds = number("TAGWERK_CI_GATE_INTERVAL_SECONDS", settings.interval_seconds, minimum=0.01)
        settings.budget_minutes = number("TAGWERK_CI_LOCAL_BUDGET_MINUTES", settings.budget_minutes)
        settings.job_limit = number("TAGWERK_CI_MACOS_JOB_LIMIT", settings.job_limit, kind=int, minimum=1)
        settings.terminate_wait_seconds = number("TAGWERK_CI_TERMINATE_WAIT_SECONDS", settings.terminate_wait_seconds)
        settings.local_overhead_seconds = number("TAGWERK_CI_LOCAL_OVERHEAD_SECONDS", settings.local_overhead_seconds)
        settings.local_fast_seconds = number("TAGWERK_CI_LOCAL_FAST_SECONDS", settings.local_fast_seconds)
        ac = env.get("TAGWERK_CI_REQUIRE_AC", "").strip()
        if ac:
            if ac not in ("0", "1"):
                raise SettingsError(f"TAGWERK_CI_REQUIRE_AC={ac!r} must be 0 or 1")
            settings.require_ac = ac == "1"
        priority = env.get("TAGWERK_CI_PRIORITY", "").strip()
        if priority:
            if priority not in PRIORITY_PREFIXES:
                raise SettingsError(f"TAGWERK_CI_PRIORITY={priority!r} must be one of {', '.join(sorted(PRIORITY_PREFIXES))}")
            settings.priority = priority
        return settings


# How the test script is started. taskpolicy and nice are inherited by every child of the script (xcodebuild, the build service, the
# compilers) but not by the simulator: CoreSimulator starts it, so its processes (launchd_sim, the app, the XCTest runner) keep their
# normal priority. That is deliberate for the test run itself, which has timeouts of its own and should not be slowed down, and it is the
# reason why the compile phase is where a lower priority helps. "background" (taskpolicy -b) would also throttle I/O and keep the work on
# the efficiency cores; the default only lowers the quality-of-service ceiling.
PRIORITY_PREFIXES = {
    "utility": ["taskpolicy", "-c", "utility"],
    "background": ["taskpolicy", "-b"],
    "nice": ["nice", "-n", "10"],
    "none": [],
}


def say_now(text):
    """Prints at once: the output goes to a pipe or a file when an agent runs the script, and a buffered line would show up minutes late."""
    print(text, flush=True)


def priority_prefix(settings):
    return list(PRIORITY_PREFIXES[settings.priority])


# --- readers of command output ---------------------------------------------------------------------------------------------------------

def parse_pressure(text):
    """kern.memorystatus_vm_pressure_level: 1 normal, 2 warn, 4 critical."""
    match = re.match(r"^\s*(\d+)\s*$", text or "")
    return int(match.group(1)) if match else None


def parse_swap_used_gb(text):
    """'vm.swapusage: total = 8192.00M  used = 6989.62M  free = 1202.38M  (encrypted)' -> 6.83 (units K, M, G, T)."""
    match = re.search(r"used\s*=\s*([0-9.]+)\s*([KMGT])", text or "")
    if not match:
        return None
    factor = {"K": 1 / 1024 / 1024, "M": 1 / 1024, "G": 1.0, "T": 1024.0}[match.group(2)]
    return float(match.group(1)) * factor


def parse_load1(text):
    """'{ 11.89 9.18 7.53 }' -> 11.89."""
    match = re.search(r"([0-9]+(?:\.[0-9]+)?)\s+[0-9]+(?:\.[0-9]+)?\s+[0-9]+(?:\.[0-9]+)?", text or "")
    return float(match.group(1)) if match else None


def parse_int(text):
    match = re.match(r"^\s*(\d+)\s*$", text or "")
    return int(match.group(1)) if match else None


def parse_power_source(text):
    """First line of `pmset -g batt`: "Now drawing from 'AC Power'" -> 'AC Power' (also on a desktop Mac without a battery)."""
    match = re.search(r"Now drawing from '([^']+)'", text or "")
    return match.group(1) if match else None


def on_ac_power(source):
    """None when unknown; a UPS counts as mains power."""
    return None if source is None else source != "Battery Power"


# --- measurement and gate ----------------------------------------------------------------------------------------------------------------

@dataclasses.dataclass
class Snapshot:
    pressure: object = None          # int or None (unreadable)
    swap_used_gb: object = None
    load1: object = None
    ncpu: object = None
    power_source: object = None
    disk_free_gb: object = None
    ui_lock_pid: object = None       # process that holds the machine-wide UI stage lock, or None
    local_lock_busy: bool = False    # another local fallback run is active
    source: str = "measured"         # "measured" or "test override"


def lock_is_live(lock, process_start=None):
    """Mirrors _tagwerk_lock_is_live of scripts/test-env.sh: a lock folder whose pid file names a process that still exists (with the
    same start time as recorded), or one without a pid file that is younger than 10 seconds. Returns the pid (0 when unknown) or None."""
    lock = Path(lock)
    if not lock.is_dir():
        return None
    try:
        holder = (lock / "pid").read_text().strip()
    except OSError:
        holder = ""
    if not holder:
        try:
            return 0 if time.time() - lock.stat().st_mtime < 10 else None
        except OSError:
            return None
    if not re.match(r"^[1-9][0-9]*$", holder):
        return None
    try:
        os.kill(int(holder), 0)
    except ProcessLookupError:
        return None
    except PermissionError:
        pass
    try:
        expected = (lock / "lstart").read_text().strip()
    except OSError:
        expected = ""
    if expected and process_start is not None:
        actual = process_start(int(holder))
        if not actual or actual != expected:
            return None
    return int(holder)


def process_start_time(pid):
    result = subprocess.run(["ps", "-o", "lstart=", "-p", str(pid)], capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else ""


def local_lock_path(lock_dir):
    return Path(lock_dir) / "local-ci.flock"


def try_local_lock(lock_dir):
    """Takes the machine-wide lock of the local fallback (at most one such run at a time) without waiting. Returns the open file (keep
    it open for the whole run; the kernel releases the lock when the process ends, however it ends) or None when another run holds it."""
    path = local_lock_path(lock_dir)
    path.parent.mkdir(parents=True, exist_ok=True)
    handle = open(path, "a+")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        handle.close()
        return None
    return handle


def local_lock_is_busy(lock_dir):
    handle = try_local_lock(lock_dir)
    if handle is None:
        return True
    handle.close()
    return False


def run_text(arguments, timeout=15):
    """stdout of a command, or None when it fails; the default command runner of read_snapshot."""
    try:
        result = subprocess.run(arguments, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None
    return result.stdout if result.returncode == 0 else None


def read_snapshot(runner=run_text, lock_dir=None, disk_path=None, disk_free=None, process_start=process_start_time, with_locks=True):
    """One measurement of this Mac. `runner(arguments)` returns the stdout of a command or None; `disk_free(path)` the free bytes."""
    lock_dir = Path(lock_dir or os.path.expanduser("~/Library/Developer/Tagwerk/locks"))
    disk_path = disk_path or os.path.expanduser("~")
    if disk_free is None:
        def disk_free(path):
            stat = os.statvfs(path)
            return stat.f_bavail * stat.f_frsize
    try:
        free_bytes = disk_free(disk_path)
    except OSError:
        free_bytes = None
    snapshot = Snapshot(
        pressure=parse_pressure(runner(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"])),
        swap_used_gb=parse_swap_used_gb(runner(["sysctl", "vm.swapusage"])),
        load1=parse_load1(runner(["sysctl", "-n", "vm.loadavg"])),
        ncpu=parse_int(runner(["sysctl", "-n", "hw.ncpu"])),
        power_source=parse_power_source(runner(["pmset", "-g", "batt"])),
        disk_free_gb=None if free_bytes is None else free_bytes / 1024 ** 3,
    )
    if with_locks:
        snapshot.ui_lock_pid = lock_is_live(lock_dir / "ui-stage.lock", process_start)
        snapshot.local_lock_busy = local_lock_is_busy(lock_dir)
    return snapshot


def evaluate_start_gate(snapshot, settings):
    """Reasons why a local run must not start now; an empty list means the gate is open. A value that could not be read closes the gate."""
    reasons = []
    if snapshot.pressure is None:
        reasons.append("the memory pressure could not be read")
    elif snapshot.pressure != PRESSURE_NORMAL:
        label = PRESSURE_LABELS.get(snapshot.pressure, "unknown")
        reasons.append(f"memory pressure is {label} (level {snapshot.pressure}), a run starts only at normal (level 1)")
    if snapshot.load1 is None or not snapshot.ncpu:
        reasons.append("the load average could not be read")
    elif snapshot.load1 >= settings.load_factor * snapshot.ncpu:
        reasons.append(f"load average {snapshot.load1:.1f} is not below {settings.load_factor:g} x {snapshot.ncpu} CPUs "
                       f"= {settings.load_factor * snapshot.ncpu:.1f}")
    if settings.require_ac:
        if snapshot.power_source is None:
            reasons.append("the power source could not be read")
        elif on_ac_power(snapshot.power_source) is False:
            reasons.append(f"the Mac runs on {snapshot.power_source}, a run needs AC power")
    if snapshot.disk_free_gb is None:
        reasons.append("the free disk space could not be read")
    elif snapshot.disk_free_gb < settings.disk_free_gb:
        reasons.append(f"only {snapshot.disk_free_gb:.0f} GB of disk space are free, a run needs {settings.disk_free_gb:g} GB")
    if snapshot.ui_lock_pid is not None:
        holder = f" (process {snapshot.ui_lock_pid})" if snapshot.ui_lock_pid else ""
        reasons.append(f"another UI test stage runs on this Mac{holder}; the local fallback never waits for it")
    if snapshot.local_lock_busy:
        reasons.append("another local fallback run is active (one at a time)")
    return reasons


def evaluate_run_gate(snapshot, baseline_swap_gb, settings):
    """Reasons why a running local run has to give way. Only memory pressure and swap growth count: the load average is produced by the run
    itself (xcodebuild and the simulator), so it would stop every run, and power and disk were checked before the start. A value that cannot
    be read is not a reason (one failed sysctl call must not move a run)."""
    reasons = []
    if snapshot.pressure is not None and snapshot.pressure >= PRESSURE_WARN:
        label = PRESSURE_LABELS.get(snapshot.pressure, "unknown")
        reasons.append(f"memory pressure is {label} (level {snapshot.pressure})")
    if snapshot.swap_used_gb is not None and baseline_swap_gb is not None:
        growth = snapshot.swap_used_gb - baseline_swap_gb
        if growth > settings.swap_growth_gb:
            reasons.append(f"swap grew by {growth:.1f} GB since the start of the run (limit {settings.swap_growth_gb:g} GB)")
    return reasons


class GateMonitor:
    """Turns a series of measurements into open / closed / abort: abort when the gate has stayed closed for `grace` seconds without a
    single open measurement in between."""

    def __init__(self, grace_seconds):
        self.grace_seconds = grace_seconds
        self.closed_since = None

    def observe(self, now, reasons):
        if not reasons:
            self.closed_since = None
            return "open"
        if self.closed_since is None:
            self.closed_since = now
        return "abort" if now - self.closed_since >= self.grace_seconds else "closed"


class GateOverride:
    """Test-only replacement of the measurements, so that the abort path can be shown on a Mac that is fine. TAGWERK_CI_TEST_GATE:
    'open' (all values good), optionally followed by ';close-on=TEXT': from the first line of the test output that contains TEXT the memory
    pressure reads critical. It never changes the real gate silently: the script prints a line while it is set."""

    def __init__(self, text):
        self.close_on = None
        parts = [part.strip() for part in text.split(";") if part.strip()]
        if not parts or parts[0] != "open":
            raise SettingsError("TAGWERK_CI_TEST_GATE must start with 'open' (optionally ';close-on=TEXT')")
        for part in parts[1:]:
            if part.startswith("close-on="):
                self.close_on = part[len("close-on="):]
            else:
                raise SettingsError(f"TAGWERK_CI_TEST_GATE: unknown part {part!r}")
        self.closed = False

    def notice_output(self, line):
        if self.close_on and not self.closed and self.close_on in line:
            self.closed = True

    def snapshot(self):
        return Snapshot(pressure=PRESSURE_CRITICAL if self.closed else PRESSURE_NORMAL, swap_used_gb=2.0, load1=1.0, ncpu=10,
                        power_source="AC Power", disk_free_gb=100.0, source="test override")


# --- demand on the macOS jobs of GitHub ----------------------------------------------------------------------------------------------

class GithubUnavailable(Exception):
    """The queue of GitHub could not be read."""


@dataclasses.dataclass
class GithubLoad:
    running: int = 0
    queued: int = 0
    unexpanded_runs: int = 0
    runs: int = 0

    @property
    def demand(self):
        return self.running + self.queued + self.unexpanded_runs * UNEXPANDED_RUN_JOBS


def summarize_runs(runs_jobs):
    """`runs_jobs`: for every run that is not completed, its jobs as dicts with name, status and labels. Counts the macOS jobs that run
    and that wait. A run without any macOS job whose job "Changes" has not finished (or that has no jobs yet) is a run whose matrix does
    not exist yet; it is counted as UNEXPANDED_RUN_JOBS, because a run that is only waiting for its first job will need runners."""
    load = GithubLoad(runs=len(runs_jobs))
    for jobs in runs_jobs:
        mac_jobs = [job for job in jobs if MACOS_LABEL in (job.get("labels") or [])]
        for job in mac_jobs:
            if job.get("status") == "in_progress":
                load.running += 1
            elif job.get("status") in ("queued", "waiting", "pending", "requested"):
                load.queued += 1
        if not mac_jobs and (not jobs or any(job.get("name") == "Changes" and job.get("status") != "completed" for job in jobs)):
            load.unexpanded_runs += 1
    return load


def fetch_github_load(gh, threads=8):
    """Reads the runs that are not completed and their jobs through `gh(arguments) -> stdout` (raises GithubUnavailable on any failure).
    The API lists at most 100 runs per state; a repository with more open runs is full in any case."""
    def call(arguments):
        try:
            return gh(arguments)
        except Exception as failure:  # the runner raises RuntimeError, tests raise whatever they like
            raise GithubUnavailable(str(failure))

    def run_ids(state):
        text = call(["api", f"repos/{{owner}}/{{repo}}/actions/runs?status={state}&per_page=100", "--jq", ".workflow_runs[].id"])
        return text.split()

    def run_jobs(run_id):
        text = call(["api", f"repos/{{owner}}/{{repo}}/actions/runs/{run_id}/jobs?per_page=100", "--jq",
                     "[.jobs[] | {name: .name, status: .status, labels: .labels}]"])
        try:
            return json.loads(text or "[]")
        except ValueError as failure:
            raise GithubUnavailable(f"unreadable jobs of run {run_id}: {failure}")

    with ThreadPoolExecutor(max_workers=threads) as pool:
        ids = []
        for found in pool.map(run_ids, OPEN_RUN_STATES):
            ids.extend(identifier for identifier in found if identifier not in ids)
        return summarize_runs(list(pool.map(run_jobs, ids)))


# --- decision ------------------------------------------------------------------------------------------------------------------------------

def estimate_seconds(per_repetition, repeat, run_fast, settings, load_factor=1.3):
    """Estimated duration of a local run: worktree, cold build and simulator boot, the repetitions (the estimate of
    scripts/ci-dispatch-plan.py, with its factor for a loaded machine) and, with --fast yes, the stage of the unit tests."""
    return settings.local_overhead_seconds + repeat * per_repetition * load_factor + (settings.local_fast_seconds if run_fast else 0.0)


def local_blockers(full, no_wait, estimate, settings):
    """Reasons why this run cannot run locally whatever the Mac is doing."""
    blockers = []
    if full:
        blockers.append("--full never runs locally (about an hour per shard)")
    if no_wait:
        blockers.append("--no-wait asks for a detached run and a local run is not detached")
    if estimate is not None and estimate > settings.budget_minutes * 60:
        blockers.append(f"the estimate of {estimate / 60:.0f} min does not fit the local budget of {settings.budget_minutes:g} min")
    return blockers


@dataclasses.dataclass
class Decision:
    target: str                      # "github", "local" or "refused"
    reasons: list


def decide(where, github, needed_jobs, blockers, gate_reasons, ignore_load, job_limit):
    """Where the run goes. `github` is a GithubLoad, or None when the queue could not be read (only needed for auto)."""
    if where == "github":
        return Decision("github", ["--where github: the run goes to GitHub"])
    if where == "local":
        if blockers:
            return Decision("refused", ["--where local is not possible: " + "; ".join(blockers)])
        if gate_reasons and not ignore_load:
            return Decision("refused", ["--where local: the Mac has no room now: " + "; ".join(gate_reasons)
                                        + " (--ignore-load starts anyway; the monitor during the run stays on)"])
        return Decision("local", ["--where local" + (" (start gate ignored: --ignore-load)" if gate_reasons else "")])
    if github is None:
        return Decision("github", ["the queue of GitHub could not be read, so GitHub is used"])
    if github.demand + needed_jobs <= job_limit:
        return Decision("github", [f"GitHub starts it at once: {github.running} running + {github.queued} queued"
                                   + (f" + {github.unexpanded_runs} not expanded yet" if github.unexpanded_runs else "")
                                   + f" + {needed_jobs} needed <= {job_limit} macOS jobs"])
    queue = (f"GitHub is full: {github.running} running + {github.queued} queued"
             + (f" + {github.unexpanded_runs} not expanded yet" if github.unexpanded_runs else "")
             + f" + {needed_jobs} needed > {job_limit} macOS jobs")
    if blockers:
        return Decision("github", [queue, "not possible locally: " + "; ".join(blockers)])
    if gate_reasons and not ignore_load:
        return Decision("github", [queue, "the Mac has no room: " + "; ".join(gate_reasons)])
    return Decision("local", [queue, "the Mac has room" + (" (start gate ignored: --ignore-load)" if gate_reasons else "")])


def explain_lines(github, needed_jobs, snapshot, gate_reasons, settings, estimate, blockers, decision, github_error=None):
    """The text of --explain: every measured value next to its threshold."""
    def mark(open_):
        return "ok    " if open_ else "CLOSED"

    lines = []
    if github is not None:
        lines.append(f"GitHub (label {MACOS_LABEL}, {settings.job_limit} jobs at the same time): {github.running} running, {github.queued} queued, "
                     f"{github.unexpanded_runs} run(s) not expanded yet, in {github.runs} open run(s); this run needs {needed_jobs}")
    else:
        lines.append(f"GitHub: queue not read ({github_error or 'not asked'})")
    free_slots = "free" if snapshot.ui_lock_pid is None else f"held by process {snapshot.ui_lock_pid or '?'}"
    pressure = "unreadable" if snapshot.pressure is None else f"{snapshot.pressure} ({PRESSURE_LABELS.get(snapshot.pressure, 'unknown')})"
    load = "unreadable" if snapshot.load1 is None or not snapshot.ncpu else f"{snapshot.load1:.2f} on {snapshot.ncpu} CPUs"
    limit = "-" if not snapshot.ncpu else f"{settings.load_factor * snapshot.ncpu:.1f}"
    swap = "unreadable" if snapshot.swap_used_gb is None else f"{snapshot.swap_used_gb:.2f} GB"
    disk = "unreadable" if snapshot.disk_free_gb is None else f"{snapshot.disk_free_gb:.0f} GB"
    reasons = " ".join(gate_reasons)
    lines += [
        f"Local gate ({snapshot.source}): {'CLOSED' if gate_reasons else 'open'}",
        f"  {mark(snapshot.pressure == PRESSURE_NORMAL)} memory pressure   {pressure}; start at 1 (normal), stop when >= 2 for {settings.grace_seconds:g} s",
        f"  {mark('load average' not in reasons)} load average 1 min {load}; start below {limit} (= {settings.load_factor:g} x CPUs), not used during the run",
        f"  {mark('swap' not in reasons)} swap used         {swap}; informational at the start, during the run growth above {settings.swap_growth_gb:g} GB stops it",
        f"  {mark('AC power' not in reasons and 'power source' not in reasons)} power             {snapshot.power_source or 'unreadable'}"
        f"{'; needs AC power' if settings.require_ac else '; battery allowed (TAGWERK_CI_REQUIRE_AC=0)'}",
        f"  {mark('disk' not in reasons)} free disk space    {disk}; needs {settings.disk_free_gb:g} GB",
        f"  {mark(snapshot.ui_lock_pid is None)} UI stage lock      {free_slots}",
        f"  {mark(not snapshot.local_lock_busy)} local fallback lock {'busy' if snapshot.local_lock_busy else 'free'}",
    ]
    if estimate is not None:
        lines.append(f"Estimate of a local run: {estimate / 60:.0f} min (budget {settings.budget_minutes:g} min, moved to GitHub at {2 * settings.budget_minutes:g} min)")
    if blockers:
        lines.append("Not possible locally: " + "; ".join(blockers))
    lines.append(f"Decision: {decision.target.upper()}: " + "; ".join(decision.reasons))
    return lines


# --- the local run ---------------------------------------------------------------------------------------------------------------------------

@dataclasses.dataclass
class LocalPlan:
    """What a local run does: the same inputs as the dispatch of the workflow."""
    selection: str
    repeat: int
    run_fast: bool
    collect: str          # none, collect or collect-all
    token: str
    sha: str


@dataclasses.dataclass
class LocalResult:
    status: str                      # "passed", "failed" or "moved" (the run did not complete here; GitHub runs it)
    reason: str = ""
    log_dir: str = ""
    stages: list = dataclasses.field(default_factory=list)   # (name, exit code, log folder)


class Stage:
    """One call of app/test-all.sh in its own session (so a signal to its process group reaches only this run), with its output on a thread
    that writes the complete log and echoes the important lines."""

    def __init__(self, name, argv, env, cwd, log_file, echo, on_line):
        self.name, self.argv, self.env, self.cwd = name, argv, env, cwd
        self.log_file, self.echo, self.on_line = log_file, echo, on_line
        self.process = None
        self.simulator_id = None
        self.simulator_ready = False
        self._thread = None

    def start(self):
        self.log_file.parent.mkdir(parents=True, exist_ok=True)
        self.process = subprocess.Popen(self.argv, cwd=self.cwd, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                        bufsize=1, start_new_session=True)
        self._thread = threading.Thread(target=self._read, daemon=True)
        self._thread.start()

    def _read(self):
        with open(self.log_file, "w") as handle:
            for line in self.process.stdout:
                handle.write(line)
                handle.flush()
                match = SIMULATOR_ID_LINE.match(line)
                if match:
                    self.simulator_id = match.group(1)
                if SIMULATOR_READY_LINE.search(line):
                    self.simulator_ready = True
                self.on_line(line)
                if ECHO_LINE.search(line):
                    self.echo(line.rstrip())

    def wait_for(self, seconds):
        """Exit code when the process has ended within `seconds`, otherwise None."""
        try:
            code = self.process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            return None
        self._thread.join(timeout=10)
        return code

    def signal_group(self, signum):
        try:
            os.killpg(self.process.pid, signum)
        except OSError:
            pass


def process_table(runner=run_text):
    """[(pid, ppid, nice, priority, command)] of all processes."""
    text = runner(["ps", "-axo", "pid=,ppid=,nice=,pri=,command="]) or ""
    rows = []
    for line in text.splitlines():
        parts = line.split(None, 4)
        if len(parts) == 5 and all(part.lstrip("-").isdigit() for part in parts[:4]):
            rows.append((int(parts[0]), int(parts[1]), int(parts[2]), int(parts[3]), parts[4]))
    return rows


def processes_of_run(table, base, own_pid):
    """Processes whose command line contains the unique folder of this run (token included): xcodebuild, the watchdog, the compilers,
    the test runner. Never matched by name, so nothing that another run or the owner started can be hit."""
    marker = str(base)
    return [row for row in table if marker in row[4] and row[0] != own_pid]


class LocalRunner:
    """Runs a LocalPlan on this Mac. Every outside effect is a parameter, so the tests replace them."""

    def __init__(self, settings, git, home, lock_dir, snapshot_reader, environment=None, say=say_now, clock=time.monotonic, sleep=time.sleep,
                 spawn=None, runner=run_text, test_gate=None, repo_root=None):
        self.settings, self.git, self.home, self.lock_dir = settings, git, Path(home), Path(lock_dir)
        self.read = snapshot_reader
        self.environment = dict(os.environ if environment is None else environment)
        self.say, self.clock, self.sleep, self.runner = say, clock, sleep, runner
        self.spawn = spawn or Stage
        self.test_gate = test_gate
        self.repo_root = Path(repo_root or Path(__file__).resolve().parent.parent)

    # paths
    def base_for(self, token):
        return self.home / "local-ci" / token

    def logs_for(self, token):
        return self.home / "local-ci-logs" / token

    def stage_environment(self, plan, stage_name, logs, base):
        """The environment of app/test-all.sh: the inputs of the workflow job (the manual run of a selection: no retry, repetitions
        numbered from 1) and the settings that keep a local run from waiting, writing outside of its folders or running unbounded."""
        # Settings of the calling shell must not change what this run does (TAGWERK_TEST_SIMULATOR would bypass the simulator pool, a
        # TAGWERK_UI_ONLY of the caller would replace the selection); only the machine-wide settings of the test scripts are passed on.
        keep = ("TAGWERK_LOCK_DIR", "TAGWERK_DEVELOPER_DIR", "TAGWERK_SIMULATOR_SLOTS", "TAGWERK_BOOT_TIMEOUT_SECONDS")
        env = {name: value for name, value in self.environment.items() if not name.startswith("TAGWERK_") or name in keep}
        env.update({
            "TAGWERK_TEST_DERIVED_DATA": str(base / "DerivedData"),
            "TAGWERK_TEST_LOG_DIR": str(logs / stage_name),
            "TAGWERK_TEST_RESULTS_DIR": str(logs / stage_name / "results"),
            # Never wait for the machine: another UI stage or all simulator slots taken means "move to GitHub" (exit code 2).
            "TAGWERK_UI_LOCK_WAIT_SECONDS": "0",
            "TAGWERK_SLOT_WAIT_SECONDS": "0",
            # The run stops itself with its own diagnostics at twice the budget; the supervisor moves it to GitHub at the same time.
            "TAGWERK_RUN_BUDGET_SECONDS": str(int(2 * self.settings.budget_minutes * 60)),
            "TAGWERK_UI_SILENCE_SECONDS": "600",
            "TAGWERK_STAGE_SILENCE_SECONDS": "900",
        })
        if stage_name == "fast":
            env["TAGWERK_SKIP_UI_TESTS"] = "1"
        else:
            env.update({"TAGWERK_UI_ONLY": plan.selection, "TAGWERK_UI_REPEAT": str(plan.repeat), "TAGWERK_UI_REPEAT_OFFSET": "0",
                        "TAGWERK_UI_TEST_SET": "full", "TAGWERK_UI_TEST_RETRIES": "1"})
            if plan.collect != "none":
                env["TAGWERK_UI_COLLECT"] = plan.collect
        return env

    def stage_names(self, plan):
        return (["fast"] if plan.run_fast else []) + ["ui"]

    def run(self, plan):
        lock = try_local_lock(self.lock_dir)
        if lock is None:
            return LocalResult("moved", "another local fallback run is active")
        token = plan.token
        base, logs = self.base_for(token), self.logs_for(token)
        result = LocalResult("moved", log_dir=str(logs))
        stage = None
        simulator_id = None
        samples_open = None
        try:
            base.mkdir(parents=True, exist_ok=True)
            logs.mkdir(parents=True, exist_ok=True)
            self.git("worktree", "add", "--detach", str(base / "src"), plan.sha)
            self.say(f"Local run: worktree at {plan.sha[:10]} in {base / 'src'}")
            self.say(f"Local logs: {logs}  (priority: {self.settings.priority}, stages: {', '.join(self.stage_names(plan))})")
            baseline = self.test_gate.snapshot() if self.test_gate else self.read()
            baseline_swap = baseline.swap_used_gb
            samples = open(logs / "gate-samples.txt", "w")
            samples_open = samples
            samples.write("elapsed_s\tpressure\tswap_used_gb\tswap_growth_gb\tload1\tverdict\n")
            started = self.clock()
            monitor = GateMonitor(self.settings.grace_seconds)
            evidence_taken = {"build": False, "tests": False}
            for name in self.stage_names(plan):
                stage_log = logs / name
                env = self.stage_environment(plan, name, logs, base)
                argv = priority_prefix(self.settings) + [str(base / "src" / "app" / "test-all.sh")]
                self.say(f"==> local stage {name}: {' '.join(argv)}")
                stage = self.spawn(name, argv, env, str(base / "src"), stage_log / "local-run.log", self.say, self._on_line)
                stage.start()
                outcome = None
                while outcome is None:
                    code = stage.wait_for(self.settings.interval_seconds)
                    if stage.simulator_id:
                        simulator_id = stage.simulator_id
                    if code is not None:
                        outcome = ("exited", code)
                        break
                    snapshot = self.test_gate.snapshot() if self.test_gate else self.read()
                    reasons = evaluate_run_gate(snapshot, baseline_swap, self.settings)
                    now = self.clock()
                    verdict = monitor.observe(now, reasons)
                    growth = "" if snapshot.swap_used_gb is None or baseline_swap is None else f"{snapshot.swap_used_gb - baseline_swap:+.2f}"
                    samples.write(f"{now - started:.0f}\t{snapshot.pressure}\t{snapshot.swap_used_gb}\t{growth}\t{snapshot.load1}\t{verdict}"
                                  f"{' ' + '; '.join(reasons) if reasons else ''}\n")
                    samples.flush()
                    self._take_priority_evidence(base, simulator_id if getattr(stage, "simulator_ready", False) else None, logs,
                                                 now - started, evidence_taken)
                    if verdict == "abort":
                        outcome = ("abort", f"{'; '.join(reasons)} for {self.settings.grace_seconds:g} s")
                    elif now - started > 2 * self.settings.budget_minutes * 60:
                        outcome = ("abort", f"the local run needed more than twice its budget ({self.settings.budget_minutes:g} min)")
                if outcome[0] == "abort":
                    self.say(f"LOCAL RUN STOPPED after {self.clock() - started:.0f} s: {outcome[1]}")
                    self._terminate(stage, base, simulator_id)
                    result = LocalResult("moved", outcome[1], str(logs))
                    return result
                code = outcome[1]
                result.stages.append((name, code, str(stage_log)))
                if code == 2:
                    self._sweep(base, simulator_id)
                    return LocalResult("moved", "the Mac is busy with other test runs (lock or simulator slot not free; test-all.sh exit code 2)", str(logs))
                if code != 0:
                    result.status = "failed"
                    return result
            result.status = "passed"
            return result
        finally:
            if samples_open is not None:
                samples_open.close()
            self._cleanup(base, simulator_id, stage)
            lock.close()

    def _on_line(self, line):
        if self.test_gate:
            self.test_gate.notice_output(line)

    def _take_priority_evidence(self, base, simulator_id, logs, elapsed, taken):
        """Two snapshots of the process table for the README: during the build (processes of the run) and as soon as the tests run
        (processes of the run and of the simulator), with nice and priority, so the claim about what the priority reaches can be checked."""
        phase = "tests" if simulator_id else "build" if elapsed >= 45 else None
        if phase is None or taken[phase]:
            return
        taken[phase] = True
        table = process_table(self.runner)
        own = processes_of_run(table, base, os.getpid())
        lines = [f"# {phase}: processes whose command line contains {base}  (pid ppid nice pri command)"]
        lines += [f"{pid}\t{ppid}\t{nice}\t{pri}\t{command[:110]}" for pid, ppid, nice, pri, command in own[:40]]
        if simulator_id:
            simulator_rows = [row for row in table if simulator_id in row[4] and row not in own]
            lines.append(f"# processes of the simulator {simulator_id} (started by CoreSimulator, not by the test script)")
            lines += [f"{pid}\t{ppid}\t{nice}\t{pri}\t{command[:110]}" for pid, ppid, nice, pri, command in simulator_rows[:25]]
        with open(logs / "priority-snapshot.txt", "a") as handle:
            handle.write("\n".join(lines) + "\n")

    def _terminate(self, stage, base, simulator_id):
        """TERM to the process group of the test script first: its trap stops the watchdog (which stops xcodebuild, which runs in a session of
        its own), shuts down the pool simulator and releases the locks. Only after the wait is anything killed, and then only what has the
        unique folder of this run in its command line."""
        stage.signal_group(signal.SIGTERM)
        deadline = self.clock() + self.settings.terminate_wait_seconds
        while self.clock() < deadline and stage.wait_for(1.0) is None:
            pass
        if stage.process.poll() is None:
            self.say("The test script did not stop within the wait; killing it and the processes of this run.")
            stage.signal_group(signal.SIGKILL)
        self._sweep(base, simulator_id)

    def _sweep(self, base, simulator_id):
        """Whatever of this run is still alive (found by its unique folder), then the pool simulator it booted."""
        for signum in (signal.SIGTERM, signal.SIGKILL):
            leftovers = processes_of_run(process_table(self.runner), base, os.getpid())
            if not leftovers:
                break
            for pid, *_ in leftovers:
                try:
                    os.kill(pid, signum)
                except OSError:
                    pass
            self.sleep(5 if signum == signal.SIGTERM else 1)
        self._shutdown_pool_simulator(simulator_id)

    def _shutdown_pool_simulator(self, simulator_id):
        """Shuts the simulator of this run down when it is still booted. Only a device of the pool ("Tagwerk Tests Slot N") whose id the
        run reported is touched."""
        if not simulator_id:
            return
        text = self.runner(["xcrun", "simctl", "list", "devices", "-j"]) or ""
        try:
            devices = json.loads(text).get("devices", {})
        except ValueError:
            return
        for group in devices.values():
            for device in group:
                if device.get("udid") == simulator_id and str(device.get("name", "")).startswith(SIMULATOR_POOL_PREFIX) \
                        and device.get("state") == "Booted":
                    self.runner(["xcrun", "simctl", "shutdown", simulator_id])
                    self.say(f"Shut down the simulator {simulator_id} of this run.")

    def _cleanup(self, base, simulator_id, stage):
        """Removes the worktree and its DerivedData, whatever the outcome (the logs stay). The signal and the sweep of an aborted run have
        happened already; a run that ended on its own has nothing left but the folders."""
        if stage is not None and stage.process is not None and stage.process.poll() is None:
            self._terminate(stage, base, simulator_id)
        else:
            self._shutdown_pool_simulator(simulator_id)
        src = base / "src"
        try:
            self.git("worktree", "remove", "--force", str(src))
        except Exception:
            pass
        shutil.rmtree(base, ignore_errors=True)
        try:
            self.git("worktree", "prune")
        except Exception:
            pass
        self.say(f"Cleaned up: worktree and DerivedData of this run removed ({base}).")


def prune_old_logs(home, days=7, now=None):
    """Deletes log folders of local runs older than `days`; returns the names. Keeps the logs of recent runs for the agents to read."""
    now = now or time.time()
    removed = []
    root = Path(home) / "local-ci-logs"
    if not root.is_dir():
        return removed
    for folder in root.iterdir():
        try:
            if folder.is_dir() and now - folder.stat().st_mtime > days * 86400:
                shutil.rmtree(folder, ignore_errors=True)
                removed.append(folder.name)
        except OSError:
            continue
    return removed
