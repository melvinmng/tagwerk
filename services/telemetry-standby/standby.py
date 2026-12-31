"""Run a deny-only edge against the audited V1 installation, with no intake upstream."""

import http.client
import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, "/opt/tagwerk-telemetry/current")
import operate as pilot
from pilot import require

V1 = "f9b57bb5ecb1e8eab200649632a8e0f0285d9079"
IMAGE = "nginx@sha256:83cc137be6094da4a311e2882a048eb15d463ff06250f4c05dd611d27468bdce"
NAME = "tagwerk-standby"
DIRECTORY = pilot.RUNTIME / "socket"
SOCKET = DIRECTORY / "ingest.sock"
MARKER = pilot.RUNTIME / "standby"
CONFIG = Path(__file__).with_name("standby.conf")
APPROVAL = Path("/etc/tagwerk-telemetry/approved.env")


def guard():
    require(
        not APPROVAL.exists() and not os.getenv("PILOT_RELEASES"), "Release configured"
    )
    require(os.environ["PILOT_REPORTS"] == "held", "Reports must remain held")
    require(
        os.environ["PILOT_COMMIT"] == V1 == pilot.ROOT.name,
        "Unexpected service revision",
    )
    require(
        not pilot.DEVICE.exists() and not pilot.STORAGE.is_mount(),
        "Volume must stay sealed",
    )
    require(
        pilot.secure(pilot.IMAGE) and pilot.secure(pilot.CREDENTIAL),
        "Unsafe volume or key",
    )
    require(
        pilot.output("cryptsetup", "luksUUID", pilot.IMAGE)
        == os.environ["PILOT_VOLUME_UUID"],
        "Unexpected production volume",
    )
    main = json.loads(pilot.output("tailscale", "serve", "status", "--json"))
    require(
        not any(main.get("AllowFunnel", {}).values()), "Main route must stay private"
    )


def probe(method, path, expected):
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(4)
        client.connect(str(SOCKET))
        client.sendall(
            f"{method} {path} HTTP/1.1\r\nHost: standby\r\nContent-Length: 0\r\n\r\n".encode()
        )
        with http.client.HTTPResponse(client) as response:
            response.begin()
            require(
                response.status == expected
                and not response.getheader("X-Tagwerk-Ticket"),
                "Unexpected standby response",
            )


def health():
    guard()
    probe("POST", "/v1/events", 503)
    probe("GET", "/v1/events", 405)
    probe("GET", "/api/report", 404)
    probe("GET", "/ready", 404)


def stop():
    if not MARKER.exists():
        return
    pilot.run("./isolated-edge.sh", "stop")
    if pilot.output("docker", "ps", "-aq", "--filter", f"name=^/{NAME}$"):
        require(
            pilot.output(
                "docker",
                "inspect",
                "-f",
                '{{index .Config.Labels "tagwerk.role"}}',
                NAME,
            )
            == "standby-v1",
            "Unexpected container",
        )
        pilot.run("docker", "rm", "-f", NAME)
    SOCKET.unlink(missing_ok=True)
    DIRECTORY.rmdir()
    MARKER.unlink()


def start(*, preflight=False):
    guard()
    pilot.audit(V1)
    require(
        pilot.supported_host()
        and pilot.secure(CONFIG.parent)
        and CONFIG.stat().st_uid == 0
        and not CONFIG.stat().st_mode & 0o022,
        "Unsupported installation",
    )
    pilot.RUNTIME.mkdir(mode=0o700, exist_ok=True)
    require(pilot.secure(pilot.RUNTIME), "Unprotected runtime")
    require(
        not pilot.output(
            "docker", "ps", "-aq", "--filter", "name=^/tagwerk-(edge|standby)$"
        ),
        "Edge already in use",
    )
    DIRECTORY.mkdir(mode=0o700)
    MARKER.touch(exist_ok=False)
    os.chown(DIRECTORY, 101, 101)
    pilot.run(
        "docker",
        "run",
        "-d",
        "--rm",
        "--pull",
        "never",
        "--name",
        NAME,
        "--label",
        "tagwerk.role=standby-v1",
        "--network",
        "none",
        "--read-only",
        "--cap-drop",
        "ALL",
        "--security-opt",
        "no-new-privileges",
        "--user",
        "101:101",
        "--log-driver",
        "none",
        "--memory",
        "64m",
        "--pids-limit",
        "16",
        "--tmpfs",
        "/tmp:rw,noexec,nosuid,nodev,size=8m",
        "-v",
        f"{DIRECTORY}:/run/pilot",
        "-v",
        f"{CONFIG}:/etc/nginx/nginx.conf:ro",
        "--entrypoint",
        "nginx",
        IMAGE,
        "-g",
        "daemon off;",
    )
    for _ in range(50):
        if SOCKET.is_socket():
            break
        time.sleep(0.1)
    health()
    pilot.run("./isolated-edge.sh", "start")
    dns = pilot.edge_identity()
    require(
        not any(
            json.loads(pilot.output(*pilot.EDGE, "serve", "status", "--json")).values()
        ),
        "Occupied edge",
    )
    if preflight:
        print("Local standby responses and dedicated edge identity verified")
        return
    with subprocess.Popen(
        [*pilot.EDGE, "funnel", "--https=10000", pilot.SOCKET],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    ) as edge:
        try:
            pilot.notify_ready(edge)
            while True:
                health()
                require(
                    dns == pilot.edge_identity() and pilot.active_edge(dns),
                    "Lost isolated route",
                )
                with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sender:
                    sender.sendto(
                        b"WATCHDOG=1", os.environ["NOTIFY_SOCKET"].replace("@", "\0", 1)
                    )
                try:
                    edge.wait(timeout=45)
                    raise RuntimeError("Edge exited")
                except subprocess.TimeoutExpired:
                    pass
        finally:
            edge.terminate()


if __name__ == "__main__":
    if sys.argv[1:] == ["stop"]:
        stop()
    elif sys.argv[1:] == ["preflight"]:
        require(not MARKER.exists(), "Standby already running")
        try:
            start(preflight=True)
        finally:
            stop()
    elif not sys.argv[1:]:
        start()
    else:
        raise SystemExit(2)
