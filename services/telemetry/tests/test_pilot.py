"""Reject drift in the effective Compose model, including settings inherited from the test service."""

import json
import os
import shutil
import subprocess

import pytest
from conftest import ROOT

from pilot import verify


@pytest.mark.skipif(not shutil.which("docker"), reason="Requires the Docker Compose CLI only")
def test_effective_pilot_configuration_is_isolated_and_held():
    command = [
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
    ]
    env = {key: value for key, value in os.environ.items() if not key.startswith(("COMPOSE_", "PILOT_"))}
    env.update(RELEASE_AGGREGATES="approved", RELEASES="9.9:99")
    assert subprocess.run(command, env=env, cwd=ROOT, capture_output=True).returncode != 0
    env["PILOT_RELEASES"] = "1.0:42"
    config = json.loads(subprocess.check_output(command, cwd=ROOT, env=env))
    verify(config, "1.0:42", "held")
    for role in ("edge", "db", "ingest"):
        service = config["services"][role]
        old = service.get("ports", [])
        service["ports"] = [{"host_ip": "0.0.0.0", "target": 9443, "published": "19443"}]
        with pytest.raises(ValueError):
            verify(config, "1.0:42", "held")
        service["ports"] = old
    data = next(m for m in config["services"]["db"]["volumes"] if not m.get("read_only"))
    data["source"] = "/tmp/plain"
    with pytest.raises(ValueError):
        verify(config, "1.0:42", "held")
    data["type"] = "volume"
    with pytest.raises(ValueError):
        verify(config, "1.0:42", "held")
