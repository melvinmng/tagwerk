"""Read-only preflight for the Linux pilot. No Docker start, network changes or secret output."""

import argparse
import json
import os
import platform
import subprocess
from datetime import UTC, datetime
from pathlib import Path

from telemetry.contract import allowed_releases

ROOT = Path(__file__).resolve().parent
RUNTIME = Path("/run/tagwerk-pilot")
STORAGE = RUNTIME / "storage"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def verify(config, releases, reports):
    require(config["name"] == "tagwerk-pilot", "Wrong Compose project")
    services = config["services"]
    require(
        set(services) == {"edge", "db", "ingest", "maintenance", "report", "watchdog"},
        "Unexpected services",
    )
    require(config["networks"]["private"]["internal"], "Database network must be internal")
    for role, service in services.items():
        require(service["logging"]["driver"] == "none", "Unexpected log driver")
        require(
            service["restart"] == "no" and "core" in service["ulimits"], "Unsafe restart or core settings"
        )
        require(not service.get("privileged") and not service.get("network_mode"), "Unsafe isolation")
        if role != "edge":
            require(not service.get("ports") and set(service["networks"]) == {"private"}, "Exposed service")
    edge = services["edge"]
    ports = edge["ports"]
    require(
        len(ports) == 1
        and ports[0]["host_ip"] == "127.0.0.1"
        and ports[0]["target"] == 9443
        and str(ports[0]["published"]) == "19443",
        "Only the private report listener is permitted",
    )
    require(
        any(
            m.get("source") == str(RUNTIME / "socket") and m["target"] == "/run/pilot"
            for m in edge["volumes"]
        ),
        "Missing private ingress socket",
    )
    db = services["db"]["volumes"]
    writable = [m for m in db if not m.get("read_only")]
    require(
        len(writable) == 1
        and writable[0]["type"] == "bind"
        and writable[0]["source"] == str(STORAGE / "pgdata")
        and writable[0]["target"] == "/var/lib/postgresql/data"
        and not writable[0].get("bind", {}).get("create_host_path", False),
        "Unexpected database storage",
    )
    require(
        set(config["volumes"]) == {"status"}
        and config["volumes"]["status"]["driver_opts"]["type"] == "tmpfs",
        "Unexpected persistent volume",
    )
    require(
        "admission" not in config["secrets"]
        and all(v["file"] == str(RUNTIME / "secrets" / k) for k, v in config["secrets"].items()),
        "Invalid secret path",
    )
    for role in ("report", "ingest", "maintenance"):
        require(services[role]["environment"]["DATASET"] == "approved-pilot", "Pilot mode missing")
    for role in ("report", "maintenance"):
        require(
            services[role]["environment"]["RELEASE_AGGREGATES"] == reports, "Unexpected report approval"
        )
    require(services["ingest"]["environment"]["RELEASES"] == releases, "Wrong release list")


def output(*args):
    return subprocess.check_output(
        args,
        cwd=ROOT,
        text=True,
        stderr=subprocess.STDOUT if "--help" in args else subprocess.DEVNULL,
        timeout=15,
    ).strip()


def encrypted_store():
    source = output("findmnt", "-nro", "SOURCE", "--mountpoint", str(STORAGE))
    return (
        source == "/dev/mapper/tagwerk-telemetry"
        and output("lsblk", "-dnro", "TYPE", source) == "crypt"
        and ["type:", "LUKS2"]
        in [line.split() for line in output("cryptsetup", "status", source).splitlines()]
        and STORAGE.resolve() == STORAGE
        and not (STORAGE / "pgdata").is_symlink()
        and not (STORAGE / "credentials").is_symlink()
        and STORAGE.stat().st_uid == 0
        and STORAGE.stat().st_mode & 0o077 == 0
    )


def supported_host():
    distro = platform.freedesktop_os_release()
    return (
        distro.get("ID") == "ubuntu"
        and distro.get("VERSION_ID") == "26.04"
        and 2026 <= datetime.now(UTC).year < 2031
    )


def host_checks():
    checks = {
        "Reviewed Ubuntu LTS": supported_host,
        "Dedicated encrypted storage": encrypted_store,
        "Volatile runtime": lambda: output("findmnt", "-no", "FSTYPE", "-T", "/run") == "tmpfs",
        "No swap": lambda: len(Path("/proc/swaps").read_text().splitlines()) == 1,
        "No piped crash collector": lambda: (
            not Path("/proc/sys/kernel/core_pattern").read_text().startswith("|")
        ),
        "Local Docker Engine 28+": lambda: (
            not os.getenv("DOCKER_HOST")
            and output("docker", "context", "inspect", "--format", "{{.Endpoints.docker.Host}}").startswith(
                "unix://"
            )
            and int(output("docker", "version", "--format", "{{.Server.Version}}").split(".")[0]) >= 28
        ),
        "Funnel HTTPS and Unix socket support": lambda: (
            "unix:" in output("tailscale", "funnel", "--help")
            and "--https" in output("tailscale", "funnel", "--help")
        ),
        "Free dedicated intake port": lambda: (
            not output("ss", "-Hlt", "sport", "=", ":10000")
            and "10000" not in json.loads(output("tailscale", "serve", "status", "--json")).get("TCP", {})
        ),
        "No Funnel": lambda: (
            not any(
                json.loads(output("tailscale", "serve", "status", "--json")).get("AllowFunnel", {}).values()
            )
        ),
        "Free loopback report port": lambda: not output("ss", "-Hlt", "sport", "=", ":19443"),
    }
    ready = True
    for name, check in checks.items():
        try:
            ok = check()
        except (OSError, ValueError, subprocess.SubprocessError):
            ok = False
        print("PASS" if ok else "BLOCKED", name)
        ready = ready and ok
    return ready


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--config", metavar="VERSION:BUILD", help="Validate the isolated Compose configuration only"
    )
    parser.add_argument("--reports", choices=("held", "approved"), default="held")
    args = parser.parse_args()
    if not args.config:
        if not host_checks():
            raise SystemExit("Host prerequisites incomplete. Keep intake closed.")
        print("Local prerequisites passed. Operator, network and privacy approval still required.")
        return
    allowed_releases(args.config)
    require(not os.getenv("COMPOSE_PROJECT_NAME"), "Clear COMPOSE_PROJECT_NAME")
    os.environ.update(PILOT_RELEASES=args.config, PILOT_REPORTS=args.reports)
    config = json.loads(
        output(
            "docker",
            "compose",
            "--env-file",
            "/dev/null",
            "-f",
            "compose.yaml",
            "-f",
            "compose.pilot.yaml",
            "config",
            "--format",
            "json",
        )
    )
    verify(config, args.config, args.reports)
    require("X-Tagwerk-Ticket" in (ROOT / "pilot-nginx.conf").read_text(), "Missing admission header")
    print("Pilot isolation checked. No containers or listeners started.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        raise SystemExit("Pilot configuration rejected: " + type(error).__name__) from None
