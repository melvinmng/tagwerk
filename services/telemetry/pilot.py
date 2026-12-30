"""Read-only preflight for the Linux pilot. No Docker start, network changes or secret output."""

import argparse
import json
import os
import subprocess
from pathlib import Path

from telemetry.contract import allowed_releases

ROOT = Path(__file__).resolve().parent
RUNTIME = Path("/run/tagwerk-pilot")
CAPABILITY = "melvinmng.github.io/cap/tagwerk-ingest"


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
    require(
        any(m["type"] == "tmpfs" and m["target"] == "/var/lib/postgresql/data" for m in db)
        and all(m["type"] == "tmpfs" or m.get("read_only") for m in db),
        "Database must be volatile",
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
    for role in ("report", "ingest"):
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


def host_checks():
    checks = {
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
        "Serve with app capabilities": lambda: (
            "--accept-app-caps" in output("tailscale", "serve", "--help")
        ),
        "Free private ingress port": lambda: (
            "10443" not in json.loads(output("tailscale", "serve", "status", "--json")).get("TCP", {})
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
    require(CAPABILITY in (ROOT / "pilot-nginx.conf").read_text(), "Missing capability")
    print("Pilot isolation checked. No containers or listeners started.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        raise SystemExit("Pilot configuration rejected: " + type(error).__name__) from None
