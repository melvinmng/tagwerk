#!/bin/zsh
# Runs the tests of the helper scripts (scripts/tests): the Python unit tests and every zsh test. They need no build and no
# simulator; the zsh tests replace xcodebuild, xcodegen and xcrun with stubs. CI runs this in the job "Script tests"; locally it is
# the check for changes below scripts/ and in app/test-all.sh.
#
# All test suites use isolated temporary directories and lock folders, so they run with bounded parallelism by default
# (TAGWERK_SCRIPT_TEST_JOBS, default min(3, ncpu); set to 1 for serial execution).
#
# Usage: scripts/run-script-tests.sh
# Exit code: 0 when everything passed, 1 otherwise (all tests run; the failed ones are listed at the end).
set -u
ROOT="${0:A:h:h}"
cd "$ROOT" || exit 1

jobs="${TAGWERK_SCRIPT_TEST_JOBS:-}"
if [[ -z "$jobs" ]]; then
  ncpu=$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 1)
  if [[ "$ncpu" =~ '^[0-9]+$' ]] && (( ncpu > 3 )); then
    jobs=3
  elif [[ "$ncpu" =~ '^[0-9]+$' ]] && (( ncpu >= 1 )); then
    jobs="$ncpu"
  else
    jobs=1
  fi
fi

if [[ ! "$jobs" =~ '^[1-9][0-9]*$' ]]; then
  echo "Invalid TAGWERK_SCRIPT_TEST_JOBS \"$jobs\" (expected a positive integer)" >&2
  exit 2
fi

if (( jobs == 1 )); then
  failed=()
  echo "==> Python unit tests"
  /usr/bin/python3 -m unittest discover -s scripts/tests -p 'test_*.py' || failed+=("python unit tests")

  for test_script in scripts/tests/*.zsh; do
    echo "==> $test_script"
    started=$SECONDS
    zsh "$test_script" || failed+=("$test_script")
    echo "    $(( SECONDS - started )) s"
  done

  if (( ${#failed} > 0 )); then
    echo "SCRIPT TESTS FAILED:" >&2
    printf '  %s\n' "${failed[@]}" >&2
    exit 1
  fi
  echo "ALL SCRIPT TESTS PASSED"
  exit 0
fi

/usr/bin/python3 -I - "$ROOT" "$jobs" <<'PY'
import concurrent.futures
import glob
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

root = sys.argv[1]
max_workers = int(sys.argv[2])
worker_tmp_root = tempfile.mkdtemp(prefix="tagwerk-script-tests-")

# Schedule the slowest independent suites first (LPT) to minimize wall-clock makespan on 3-core runners.
priority = {
    "scripts/tests/test-all-simulator-pool.zsh": 0,
    "scripts/tests/test-all-ui-retry.zsh": 1,
    "scripts/tests/test-all-watchdog.zsh": 2,
    "scripts/tests/test-all-ui-repeat.zsh": 3,
    "scripts/tests/test-all-build-only.zsh": 4,
    "python unit tests": 5,
}

# Suites that scan or signal host-wide processes (e.g. pgrep/pkill on shared sleep markers) run serially after the pool.
serial_only = {
    "scripts/tests/ci-collect-artifacts.zsh",
}

parallel_tasks = [("python unit tests", ["/usr/bin/python3", "-m", "unittest", "discover", "-s", "scripts/tests", "-p", "test_*.py"])]
serial_tasks = []
for script in sorted(glob.glob("scripts/tests/*.zsh")):
    entry = (script, ["zsh", script])
    if script in serial_only:
        serial_tasks.append(entry)
    else:
        parallel_tasks.append(entry)
parallel_tasks.sort(key=lambda item: (priority.get(item[0], 100), item[0]))

active_lock = threading.Lock()
active_procs = set()
interrupted = False


def terminate_active(signum, _frame):
    global interrupted
    interrupted = True
    with active_lock:
        procs = list(active_procs)
    for proc in procs:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except OSError:
            pass
    shutil.rmtree(worker_tmp_root, ignore_errors=True)
    sys.exit(128 + signum)


signal.signal(signal.SIGTERM, terminate_active)
signal.signal(signal.SIGINT, terminate_active)


def run_task(index, label, cmd):
    started = time.monotonic()
    task_tmp = os.path.join(worker_tmp_root, f"task-{index}")
    os.makedirs(task_tmp, exist_ok=True)
    env = dict(os.environ, TMPDIR=task_tmp)
    proc = subprocess.Popen(
        cmd,
        cwd=root,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
    )
    with active_lock:
        active_procs.add(proc)
    try:
        output, _ = proc.communicate()
    finally:
        with active_lock:
            active_procs.discard(proc)
        shutil.rmtree(task_tmp, ignore_errors=True)
    elapsed = int(round(time.monotonic() - started))
    return label, proc.returncode, elapsed, output.decode("utf-8", errors="replace")


print(f"Running {len(parallel_tasks)} parallel + {len(serial_tasks)} serial script test suites (workers={max_workers})", flush=True)
failed = []
try:
    with concurrent.futures.ThreadPoolExecutor(max_workers=max_workers) as pool:
        futures = [pool.submit(run_task, idx, label, cmd) for idx, (label, cmd) in enumerate(parallel_tasks)]
        for future in concurrent.futures.as_completed(futures):
            label, rc, elapsed, output = future.result()
            header = "Python unit tests" if label == "python unit tests" else label
            sys.stdout.write(f"==> {header}\n")
            if output:
                sys.stdout.write(output)
                if not output.endswith("\n"):
                    sys.stdout.write("\n")
            sys.stdout.write(f"    {elapsed} s\n")
            sys.stdout.flush()
            if rc != 0:
                failed.append(label)
    for offset, (label, cmd) in enumerate(serial_tasks, start=len(parallel_tasks)):
        label, rc, elapsed, output = run_task(offset, label, cmd)
        sys.stdout.write(f"==> {label}\n")
        if output:
            sys.stdout.write(output)
            if not output.endswith("\n"):
                sys.stdout.write("\n")
        sys.stdout.write(f"    {elapsed} s\n")
        sys.stdout.flush()
        if rc != 0:
            failed.append(label)
finally:
    shutil.rmtree(worker_tmp_root, ignore_errors=True)

if failed:
    sys.stderr.write("SCRIPT TESTS FAILED:\n")
    for name in sorted(failed):
        sys.stderr.write(f"  {name}\n")
    sys.stderr.flush()
    sys.exit(1)

print("ALL SCRIPT TESTS PASSED", flush=True)
PY
