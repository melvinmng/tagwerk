"""Simulate system startup without changing a host's routes, Docker or disks."""

import json
import subprocess
from unittest.mock import Mock

import pytest

import operate


def route():
    return {
        "TCP": {"10000": {"HTTPS": True}, "443": {"HTTPS": True}},
        "Web": {"receiver.example.ts.net:10000": {"Handlers": {"/": {"Proxy": operate.SOCKET}}}},
        "AllowFunnel": {"receiver.example.ts.net:10000": True},
    }


def setup(monkeypatch, tmp_path):
    monkeypatch.setenv("PILOT_APPROVAL", "funnel-v1")
    monkeypatch.setenv("PILOT_RELEASES", "1.0:42")
    monkeypatch.setattr(operate, "RUNTIME", tmp_path)
    monkeypatch.setattr(operate, "IMAGE", tmp_path / "database.luks")
    monkeypatch.setattr(operate, "CREDENTIAL", tmp_path / "credential")
    monkeypatch.setattr(operate, "supported_host", lambda: True)
    monkeypatch.setattr(operate, "secure", lambda p: True)
    monkeypatch.setattr(operate, "verify", lambda *args: None)
    monkeypatch.setattr(operate, "output", lambda *args: "yes" if args[0] == "timedatectl" else "{}")
    monkeypatch.setattr(operate, "run", Mock())
    monkeypatch.setattr(operate.subprocess, "Popen", Mock())


def test_unattended_boot_never_creates_a_disk_or_key(monkeypatch, tmp_path):
    setup(monkeypatch, tmp_path)
    with pytest.raises(ValueError, match="volume"):
        operate.supervise()
    assert not list(tmp_path.iterdir())
    operate.IMAGE.touch()
    with pytest.raises(ValueError, match="key"):
        operate.supervise()
    assert not operate.CREDENTIAL.exists()
    operate.run.assert_not_called()
    operate.subprocess.Popen.assert_not_called()


def test_failed_sweep_blocks_ingress_and_next_start_can_resume(monkeypatch, tmp_path):
    setup(monkeypatch, tmp_path)
    monkeypatch.setattr(operate, "unlock", lambda: (tmp_path / "opened").touch())

    def fail_sweep(*args, **kwargs):
        if "SELECT metrics.maintain()" in args:
            raise subprocess.CalledProcessError(1, args)

    operate.run.side_effect = fail_sweep
    with pytest.raises(subprocess.CalledProcessError):
        operate.supervise()
    operate.subprocess.Popen.assert_not_called()
    monkeypatch.setattr(operate, "STORAGE", tmp_path / "mount")
    operate.stop()
    assert not list(tmp_path.iterdir())
    operate.run.reset_mock()
    operate.run.side_effect = None
    monkeypatch.setattr(operate, "healthy", Mock())
    for _ in range(2):
        operate.prepare()
        operate.stop()
    assert operate.healthy.call_count == 2
    assert sum("SELECT metrics.maintain()" in item.args for item in operate.run.call_args_list) == 2
    assert not list(tmp_path.iterdir())


def test_only_exact_orphaned_route_can_be_removed(monkeypatch, tmp_path):
    setup(monkeypatch, tmp_path)
    status = route()

    def output(*args):
        return json.dumps(
            status if args[1] == "serve" else {"Self": {"DNSName": "receiver.example.ts.net."}}
        )

    monkeypatch.setattr(operate, "output", output)
    operate.recover_route()
    operate.run.assert_called_once_with("tailscale", "funnel", "--https=10000", "off")
    operate.run.reset_mock()
    status["Foreground"] = {"other": route()}
    with pytest.raises(ValueError):
        operate.recover_route()
    del status["Foreground"]
    status["Web"]["receiver.example.ts.net:10000"]["Handlers"]["/"]["Proxy"] = "http://127.0.0.1:8080"
    with pytest.raises(ValueError):
        operate.recover_route()
    status["TCP"].pop("10000")
    operate.recover_route()
    operate.run.assert_not_called()


def test_systemd_readiness_requires_foreground_route(monkeypatch, tmp_path):
    import socket

    setup(monkeypatch, tmp_path)
    monkeypatch.chdir(tmp_path)
    address = "notify"
    monkeypatch.setenv("NOTIFY_SOCKET", address)
    monkeypatch.setattr(
        operate,
        "output",
        lambda *args: json.dumps(
            {"Foreground": {"synthetic": route()}}
            if args[1] == "serve"
            else {"Self": {"DNSName": "receiver.example.ts.net."}}
        ),
    )
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as receiver:
        receiver.bind(address)
        receiver.settimeout(1)
        edge = Mock()
        edge.poll.return_value = None
        operate.notify_ready(edge)
        assert receiver.recv(128) == b"READY=1"
        edge.poll.return_value = 1
        with pytest.raises(ValueError):
            operate.notify_ready(edge)
