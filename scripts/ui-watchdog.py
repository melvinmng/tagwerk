#!/usr/bin/python3
"""Runs a command (xcodebuild of a test stage) under a watchdog and shows its progress.

app/test-all.sh starts every xcodebuild call through this script. The command writes into the stage log; the watchdog follows
that log and
  - prints the test progress to its own stdout, so the job log of CI shows where the run stands: every `Test Case ... started`,
    `passed` and `failed` line, plus a heartbeat line every --heartbeat seconds (phase, elapsed time, time since the last log
    output, test counts, current test);
  - stops the run when the log stays silent for --silence seconds (a hang before or between tests, which the hang sampler
    cannot see), the run takes longer than --max-seconds, or --query-timeout-streak tests in a row fail with "Timed out while
    evaluating UI query" and no test passed in between (the simulator or the app no longer answers: a test that hits it needs
    about 5 minutes, so the rest of a shard would take an hour and fail test after test; run 47241182247 of 2026-12-04). Before it
    stops anything it collects diagnostics into
    <diag-dir>/watchdog-<phase>-<time>/: summary.txt (reason and the last log lines), host.txt (load, memory, swap and the busiest
    processes of the host, taken first because the other tools need a responsive host), ps.txt (`ps auxww`), simctl-booted.txt
    (`xcrun simctl list devices booted`), sample-<name>-<pid>.txt (`sample` of the app, the UI test runner, xcodebuild and
    testmanagerd of the run), simulator-log.txt (`simctl spawn <udid> log show --last 10m`). Then it terminates the process group
    of the command and its other descendants (TERM, then KILL after --grace seconds) and, with --shutdown-simulator, shuts the
    simulator of the run down.

Exit status: the status of the command (128 + n for a signal); 124 when the watchdog stopped it (the message names the phase and
the reason); 143 when the watchdog itself was terminated (the command is stopped as well).

Usage: ui-watchdog.py --phase NAME --log LOG --diag-dir DIR [--append] [--silence S] [--max-seconds S] [--heartbeat S]
                      [--query-timeout-streak N] [--simulator-id UDID] [--shutdown-simulator] [--grace S] [--poll S] -- COMMAND [ARGS...]
`sample`, `ps`, `pgrep` and `xcrun` are looked up in PATH.
"""
import argparse
import os
import re
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

TEST_LINE = re.compile(r"Test [Cc]ase '([^']+)' (started|passed|failed)")
# XCTest reports a query that the app did not answer in time with this text (after three attempts of 30 s each).
QUERY_TIMEOUT_LINE = re.compile(r"Timed out while evaluating UI query")
# Processes that are sampled when the run hangs: the app, the UI test runner and the test daemon of the simulator, filtered by the
# simulator id; xcodebuild and its children are taken from the process tree of the command.
SAMPLE_PATTERNS = [
    ("app", re.compile(r"Tagwerk\.app/Tagwerk")),
    ("runner", re.compile(r"TagwerkUITests-Runner")),
    ("testmanagerd", re.compile(r"testmanagerd")),
]
TIMEOUT_EXIT_CODE = 124
MAX_SAMPLED_PROCESSES = 8


def log(message):
    print(message, flush=True)


def process_table():
    """All processes as (pid, ppid, command)."""
    result = subprocess.run(["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True)
    table = []
    for line in result.stdout.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
            table.append((int(parts[0]), int(parts[1]), parts[2] if len(parts) > 2 else ""))
    return table


def descendants(table, root):
    """Process ids below `root` (not including it)."""
    children = {}
    for pid, ppid, _ in table:
        children.setdefault(ppid, []).append(pid)
    found, queue = [], list(children.get(root, []))
    while queue:
        pid = queue.pop()
        if pid not in found:
            found.append(pid)
            queue.extend(children.get(pid, []))
    return found


def run_capture(command, target, timeout):
    """Runs `command`, writes its output to `target` and gives up after `timeout` seconds (the partial output stays)."""
    try:
        with open(target, "wb") as handle:
            process = subprocess.Popen(command, stdout=handle, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                process.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.wait()
                handle.write(f"\n[watchdog] stopped after {timeout} s\n".encode())
    except OSError as error:
        Path(target).write_text(f"could not run {' '.join(command)}: {error}\n")


def host_state():
    """One line about the host for the heartbeat: load average and swap in use (a starved host explains slow UI queries)."""
    load = " ".join(f"{value:.1f}" for value in os.getloadavg())
    swap = "n/a"
    try:
        result = subprocess.run(["sysctl", "-n", "vm.swapusage"], capture_output=True, text=True, timeout=5)
        match = re.search(r"used = (\S+)", result.stdout)
        if match:
            swap = match.group(1)
    except (OSError, subprocess.SubprocessError):
        pass
    return f"load {load}, swap used {swap}"


def safe_name(text):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", text).strip("_")[:60] or "x"


class Watchdog:
    def __init__(self, arguments, command):
        self.arguments = arguments
        self.command = command
        self.started = time.monotonic()
        self.last_activity = self.started
        self.last_heartbeat = self.started
        self.recent_lines = []
        self.passed = self.failed = 0
        self.current_test = ""
        # Tests in a row that failed with a query timeout, and whether the running test has seen one yet.
        self.query_timeout_streak = 0
        self.current_test_timed_out = False
        self.process = None
        self.interrupted = False
        self.initial_ppid = os.getppid()

    def elapsed(self):
        return int(time.monotonic() - self.started)

    def prefix(self):
        return f"    [{self.arguments.phase} +{self.elapsed()} s]"

    def handle_line(self, line):
        self.recent_lines.append(line)
        del self.recent_lines[:-60]
        if QUERY_TIMEOUT_LINE.search(line):
            self.current_test_timed_out = True
        match = TEST_LINE.search(line)
        if not match:
            return
        name, outcome = match.groups()
        if outcome == "started":
            self.current_test = name
            self.current_test_timed_out = False
        elif outcome == "passed":
            self.passed += 1
            self.query_timeout_streak = 0
        else:
            self.failed += 1
            # Any other failure (a failed assertion, an audit finding) ends the streak: only the same symptom in a row counts.
            self.query_timeout_streak = self.query_timeout_streak + 1 if self.current_test_timed_out else 0
        log(f"{self.prefix()} {outcome:7} {name}")

    def heartbeat(self, now):
        log(f"{self.prefix()} running; last log output {int(now - self.last_activity)} s ago; "
            f"tests: {self.passed} passed, {self.failed} failed; current: {self.current_test or '-'}; host: {host_state()}")

    def run(self):
        arguments = self.arguments
        log_path = Path(arguments.log)
        log_path.parent.mkdir(parents=True, exist_ok=True)
        with open(log_path, "ab" if arguments.append else "wb") as output, open(log_path, "rb") as reader:
            # The start offset is fixed before the command exists, so nothing it writes right away can be skipped.
            if arguments.append:
                reader.seek(0, os.SEEK_END)
            environment = dict(os.environ, NSUnbufferedIO="YES")
            self.process = subprocess.Popen(self.command, stdout=output, stderr=subprocess.STDOUT,
                                            env=environment, start_new_session=True)
            self.install_signal_handlers()
            status = self.follow(reader)
        return status

    def install_signal_handlers(self):
        def stop(signum, _frame):
            if self.interrupted:
                return
            self.interrupted = True
            self.terminate_command()
            sys.exit(128 + signum)
        if threading.current_thread() is threading.main_thread():
            for signum in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
                signal.signal(signum, stop)

    def follow(self, reader):
        arguments = self.arguments
        # A blocking wait wakes the log reader on exit. Popen.wait(timeout=...) can poll the child
        # repeatedly on POSIX, so put the timeout on the thread join instead.
        waiter = threading.Thread(target=self.process.wait, daemon=True)
        waiter.start()
        pending = b""
        while True:
            chunk = reader.read(65536)
            now = time.monotonic()
            if chunk:
                self.last_activity = now
                pending += chunk
                *lines, pending = pending.split(b"\n")
                for line in lines:
                    self.handle_line(line.decode(errors="replace"))
            code = self.process.poll()
            if code is not None:
                # Read what the command wrote last.
                rest = reader.read()
                for line in (pending + rest).split(b"\n"):
                    if line:
                        self.handle_line(line.decode(errors="replace"))
                return 128 - code if code < 0 else code
            if self.initial_ppid > 1 and os.getppid() == 1:
                self.terminate_command()
                return 143
            silent = now - self.last_activity
            if arguments.silence > 0 and silent >= arguments.silence:
                return self.trigger(f"no log output for {int(silent)} s (limit {arguments.silence} s)")
            if arguments.max_seconds > 0 and now - self.started >= arguments.max_seconds:
                return self.trigger(f"run time limit of {arguments.max_seconds} s reached")
            if arguments.query_timeout_streak > 0 and self.query_timeout_streak >= arguments.query_timeout_streak:
                return self.trigger(f"{self.query_timeout_streak} tests in a row failed with \"Timed out while evaluating UI query\" "
                                    f"and none passed in between: the simulator or the app no longer answers "
                                    f"(limit {arguments.query_timeout_streak}); the rest of the run would fail the same way")
            if arguments.heartbeat > 0 and now - self.last_heartbeat >= arguments.heartbeat:
                self.last_heartbeat = now
                self.heartbeat(now)
            if not chunk:
                waiter.join(timeout=arguments.poll)

    def trigger(self, reason):
        arguments = self.arguments
        message = f"WATCHDOG: phase \"{arguments.phase}\" stopped: {reason}"
        log(f"{self.prefix()} {message}")
        print(message, file=sys.stderr, flush=True)
        folder = Path(arguments.diag_dir) / f"watchdog-{safe_name(arguments.phase)}-{time.strftime('%H%M%S')}"
        try:
            folder.mkdir(parents=True, exist_ok=True)
            self.collect_diagnostics(folder, reason)
            log(f"{self.prefix()} diagnostics written to {folder}")
        except OSError as error:
            log(f"{self.prefix()} diagnostics failed: {error}")
        self.terminate_command()
        if arguments.shutdown_simulator and arguments.simulator_id:
            run_capture(["xcrun", "simctl", "shutdown", arguments.simulator_id], folder / "simctl-shutdown.txt", 60)
            log(f"{self.prefix()} simulator {arguments.simulator_id} shut down")
        return TIMEOUT_EXIT_CODE

    def collect_diagnostics(self, folder, reason):
        arguments = self.arguments
        table = process_table()
        below = set(descendants(table, self.process.pid)) | {self.process.pid}
        commands = {pid: command for pid, _, command in table}
        with open(folder / "summary.txt", "w") as summary:
            summary.write(f"phase: {arguments.phase}\nreason: {reason}\nelapsed: {self.elapsed()} s\n"
                          f"tests: {self.passed} passed, {self.failed} failed, current: {self.current_test or '-'}\n"
                          f"command: {' '.join(self.command)}\nlog: {arguments.log}\n\n"
                          f"processes of the command:\n")
            for pid in sorted(below):
                summary.write(f"  {pid} {commands.get(pid, '')[:200]}\n")
            summary.write("\nlast log lines:\n" + "\n".join(self.recent_lines[-40:]) + "\n")

        # The host state first and on its own: these commands are cheap, and they are the evidence for a starved host when the
        # heavier ones below run into their time limits (run 47241182247: ps, simctl and sample all stopped after their limit).
        self.write_host_state(folder / "host.txt")
        jobs = [threading.Thread(target=run_capture, args=(["ps", "auxww"], folder / "ps.txt", 30), daemon=True)]
        jobs.append(threading.Thread(target=run_capture, args=(["xcrun", "simctl", "list", "devices", "booted"],
                                                               folder / "simctl-booted.txt", 60), daemon=True))
        if arguments.simulator_id:
            jobs.append(threading.Thread(target=run_capture, args=(
                ["xcrun", "simctl", "spawn", arguments.simulator_id, "log", "show", "--last", "10m", "--style", "compact"],
                folder / "simulator-log.txt", 90), daemon=True))
        targets = []
        for pid, label in self.processes_to_sample(table, below):
            targets.append((pid, label))
        for pid, label in targets[:MAX_SAMPLED_PROCESSES]:
            target = folder / f"sample-{safe_name(label)}-{pid}.txt"
            jobs.append(threading.Thread(target=run_capture, args=(
                ["sample", str(pid), "3", "-file", str(target)], folder / f"sample-{safe_name(label)}-{pid}.out", 30),
                daemon=True))
        for job in jobs:
            job.start()
        for job in jobs:
            job.join()

    @staticmethod
    def write_host_state(target):
        """host.txt: load, memory and swap, and the busiest processes at the moment of the diagnostics. The commands run side by side
        and each has its own limit, so a starved host costs at most that limit, not the sum of them."""
        sections = [("uptime", ["uptime"]), ("sysctl vm.swapusage", ["sysctl", "vm.swapusage"]), ("memory_pressure", ["memory_pressure"]),
                    ("vm_stat", ["vm_stat"]), ("top by cpu", ["top", "-l", "1", "-n", "15", "-o", "cpu", "-stats", "pid,command,cpu,mem,state"])]
        outputs = {}

        def capture(title, command):
            try:
                result = subprocess.run(command, capture_output=True, text=True, timeout=20)
                outputs[title] = result.stdout + result.stderr
            except (OSError, subprocess.SubprocessError) as error:
                outputs[title] = f"not available: {error}\n"

        threads = [threading.Thread(target=capture, args=section, daemon=True) for section in sections]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=25)
        with open(target, "w") as handle:
            for title, _ in sections:
                handle.write(f"== {title}\n{outputs.get(title, 'no answer within the limit')}\n")

    def processes_to_sample(self, table, below):
        """(pid, label) of the processes worth a stack sample: xcodebuild below the command, and the processes of the simulator."""
        found = []
        for pid, _, command in table:
            if pid in below and re.search(r"xcodebuild|xctest|xcodebuild-runner", command):
                found.append((pid, "xcodebuild"))
                continue
            for label, pattern in SAMPLE_PATTERNS:
                if pattern.search(command):
                    # testmanagerd does not carry the simulator UDID in its command line, so it is never filtered by it.
                    if label != "testmanagerd" and self.arguments.simulator_id and self.arguments.simulator_id not in command:
                        break
                    found.append((pid, label))
                    break
        return found

    def terminate_command(self):
        """TERM, then KILL for the process group of the command and for the descendants that left the group."""
        process = self.process
        if process is None:
            return
        below = descendants(process_table(), process.pid)
        for send in (signal.SIGTERM, signal.SIGKILL):
            if send == signal.SIGKILL:
                below = [pid for pid in below if alive(pid)]
            try:
                os.killpg(process.pid, send)
            except OSError:
                pass
            for pid in below:
                try:
                    os.kill(pid, send)
                except OSError:
                    pass
            deadline = time.monotonic() + (self.arguments.grace if send == signal.SIGTERM else 5)
            # The window also covers descendants that outlive a parent which exits at once.
            while time.monotonic() < deadline and (process.poll() is None or any(alive(pid) for pid in below)):
                time.sleep(0.1)
            if process.poll() is not None and not any(alive(pid) for pid in below):
                return


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def main(argv):
    if "--" not in argv:
        print(__doc__, file=sys.stderr)
        return 2
    split = argv.index("--")
    command = argv[split + 1:]
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--phase", required=True)
    parser.add_argument("--log", required=True)
    parser.add_argument("--diag-dir", required=True)
    parser.add_argument("--append", action="store_true")
    parser.add_argument("--silence", type=int, default=0, help="seconds without log output before the run is stopped (0 = off)")
    parser.add_argument("--max-seconds", type=int, default=0, help="run time limit in seconds (0 = off)")
    parser.add_argument("--heartbeat", type=int, default=300)
    parser.add_argument("--query-timeout-streak", type=int, default=0,
                        help="stop the run when this many tests in a row fail with a UI query timeout and none passes (0 = off)")
    parser.add_argument("--simulator-id", default="")
    parser.add_argument("--shutdown-simulator", action="store_true")
    parser.add_argument("--grace", type=float, default=10.0)
    parser.add_argument("--poll", type=float, default=1.0)
    arguments = parser.parse_args(argv[:split])
    if not command:
        print("ui-watchdog: no command after --", file=sys.stderr)
        return 2
    try:
        return Watchdog(arguments, command).run()
    except FileNotFoundError as error:
        print(f"ui-watchdog: cannot start {command[0]}: {error}", file=sys.stderr)
        return 127


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
