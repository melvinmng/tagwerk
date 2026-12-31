"""Install twice, verify file identity, and exercise an offline rollback with only temporary paths."""

import json
from unittest.mock import Mock

import pytest

import deploy
import storage


def fixture(root, sha, schema="v1"):
    root.mkdir()
    for unit in deploy.FILES:
        (root / unit).write_text(sha)
    (root / "schema.sql").write_text(schema)
    (root / "usage-v2.sql").write_text("usage migration")
    (root / "bootstrap.sql").write_text("role setup")
    (root / "nginx.conf").write_text("proxy")
    (root / "pilot-nginx.conf").write_text("pilot")
    (root / "telemetry").mkdir()
    (root / "telemetry/server.py").write_text("pass")
    (root / "release.json").write_text(json.dumps({"commit": sha, "files": deploy.inventory(root)}))
    return root


def test_private_archive_allows_unprivileged_container_reads_only_where_needed(tmp_path):
    sha = "f" * 40
    source = fixture(tmp_path / "source", sha)
    for path in source.rglob("*"):
        path.chmod(0o700 if path.is_dir() else 0o600)
    release = deploy.stage(source, tmp_path / "releases", sha)
    assert release.stat().st_mode & 0o777 == 0o700
    assert (release / "telemetry").stat().st_mode & 0o777 == 0o755
    for name in ("nginx.conf", "pilot-nginx.conf", "schema.sql", "bootstrap.sql", "telemetry/server.py"):
        assert (release / name).stat().st_mode & 0o777 == 0o644
        assert (source / name).stat().st_mode & 0o777 == 0o600
    assert (release / "release.json").stat().st_mode & 0o777 == 0o600
    deploy.validate(release, sha)


@pytest.mark.parametrize(
    "relative,mode",
    [
        ("schema.sql", 0o600),
        ("pilot-nginx.conf", 0o600),
        ("telemetry", 0o700),
        ("telemetry/server.py", 0o600),
    ],
)
def test_install_and_audit_reject_permission_drift_without_repair(tmp_path, relative, mode):
    sha = "e" * 40
    prefix, units = tmp_path / "releases", tmp_path / "units"
    units.mkdir()
    source = fixture(tmp_path / "source", sha)
    path = deploy.stage(source, prefix, sha) / relative
    deploy.select(prefix, units, sha)
    path.chmod(mode)
    with pytest.raises(ValueError, match="Container access mode"):
        deploy.stage(source, prefix, sha)
    with pytest.raises(ValueError, match="Container access mode"):
        deploy.audit(sha, prefix=prefix, units=units)
    with pytest.raises(ValueError, match="Container access mode"):
        deploy.select(prefix, units, sha)
    assert path.stat().st_mode & 0o777 == mode


def test_repeated_install_update_and_rollback_preserve_state(tmp_path):
    prefix, units = tmp_path / "releases", tmp_path / "units"
    units.mkdir()
    volume = tmp_path / "database.luks"
    volume.write_bytes(b"synthetic volume")
    one = "a" * 40
    two = "b" * 40
    first = fixture(tmp_path / "first", one)
    for _ in range(2):
        deploy.stage(first, prefix, one)
        deploy.select(prefix, units, one)
    deploy.stage(fixture(tmp_path / "second", two), prefix, two)
    for sha in (two, one):
        deploy.select(prefix, units, sha)
        assert (prefix / "current").resolve() == (prefix / sha).resolve()
        assert all((units / unit).read_text() == sha for unit in deploy.FILES)
    three = "c" * 40
    deploy.stage(fixture(tmp_path / "third", three, schema="v2"), prefix, three)
    with pytest.raises(ValueError, match="migration"):
        deploy.select(prefix, units, three)
    assert volume.read_bytes() == b"synthetic volume"
    (units / deploy.SYSTEM).write_text("external")
    with pytest.raises(ValueError, match="Unmanaged"):
        deploy.select(prefix, units, one)
    (first / "schema.sql").write_text("unexpected")
    with pytest.raises(ValueError, match="drift"):
        deploy.stage(first, prefix, one)


def test_existing_volume_is_never_reformatted(monkeypatch, tmp_path):
    root = tmp_path / "test"
    root.mkdir()
    image = root / "database.luks"
    image.write_bytes(b"existing")
    recipient = tmp_path / "recipient"
    recipient.write_text("test")
    credential = tmp_path / "key"
    monkeypatch.setattr(storage, "IMAGE", image)
    monkeypatch.setattr(storage, "CREDENTIAL", credential)
    monkeypatch.setattr(storage, "RECIPIENT", recipient)
    monkeypatch.setattr(storage, "CHECKPOINTS", root / "checkpoints")
    monkeypatch.setattr(storage, "secure", lambda p: p.exists())
    monkeypatch.setattr(storage, "output", lambda *args: "/data")
    monkeypatch.setattr(storage, "run", Mock())
    with pytest.raises(ValueError, match="Incomplete"):
        storage.provision()
    credential.write_bytes(b"existing")
    (root / "unlock.age").touch()
    for _ in range(2):
        storage.provision()
    assert all(call.args[1] == "isLuks" for call in storage.run.call_args_list)
    assert image.read_bytes() == credential.read_bytes() == b"existing"


@pytest.mark.parametrize("index", [0, 1, 2])
def test_interrupted_first_install_resumes_only_its_own_units(index, monkeypatch, tmp_path):
    prefix, units = tmp_path / "releases", tmp_path / "units"
    units.mkdir()
    sha = "a" * 40
    deploy.stage(fixture(tmp_path / "first", sha), prefix, sha)
    replace = deploy.os.replace

    def interrupt(src, dst):
        replace(src, dst)
        if dst == units / deploy.FILES[index]:
            raise InterruptedError

    with monkeypatch.context() as patch:
        patch.setattr(deploy.os, "replace", interrupt)
        with pytest.raises(InterruptedError):
            deploy.select(prefix, units, sha)
    assert not (prefix / "current").exists()
    deploy.select(prefix, units, sha)
    assert (prefix / "current").resolve() == (prefix / sha).resolve()
    assert not (prefix / ".installing").exists()


def test_never_adopt_foreign_units_or_dangling_links(tmp_path):
    prefix, units = tmp_path / "releases", tmp_path / "units"
    units.mkdir()
    sha = "a" * 40
    deploy.stage(fixture(tmp_path / "first", sha), prefix, sha)
    target = units / deploy.SYSTEM
    target.write_text(sha)
    with pytest.raises(ValueError, match="Unmanaged"):
        deploy.select(prefix, units, sha)
    target.unlink()
    target.symlink_to(tmp_path / "missing")
    with pytest.raises(ValueError, match="Unmanaged"):
        deploy.select(prefix, units, sha)
    assert target.is_symlink() and not (prefix / ".installing").exists()


def test_recovery_rejects_stale_or_discarded_generations(monkeypatch, tmp_path):
    import hashlib
    import os
    import time

    monkeypatch.setattr(storage, "STORAGE", tmp_path)
    monkeypatch.setattr(storage, "CHECKPOINTS", tmp_path)
    monkeypatch.setattr(storage, "secure", lambda p: p.is_file())
    monkeypatch.setattr(storage, "swap", Mock())
    copy = tmp_path / "tagwerk.pgdump.age"
    copy.write_bytes(b"synthetic")
    generation = tmp_path / ".generation"
    receipt = tmp_path / "restored-generation"
    digest = hashlib.sha256(copy.read_bytes()).hexdigest()
    generation.write_text(digest)
    receipt.write_text("previous")
    with pytest.raises(ValueError):
        storage.recover("promote")
    receipt.write_text(digest)
    then = time.time() - 43201
    os.utime(copy, (then, then))
    with pytest.raises(ValueError):
        storage.recover("promote")
    os.utime(copy, None)
    generation.unlink()
    with pytest.raises(ValueError):
        storage.recover("revert")
    storage.swap.assert_not_called()


def test_select_previous_bundle_without_rewriting_published_migrations(tmp_path):
    prefix, units = tmp_path / "releases", tmp_path / "units"
    units.mkdir()
    one, two, three = ("1" * 40, "2" * 40, "3" * 40)
    for sha, content in ((one, None), (two, "migration"), (three, "unexpected")):
        source = fixture(tmp_path / sha, sha)
        if content is None:
            (source / "usage-v2.sql").unlink()
        else:
            (source / "usage-v2.sql").write_text(content)
        (source / "release.json").write_text(json.dumps({"commit": sha, "files": deploy.inventory(source)}))
        deploy.stage(source, prefix, sha)
    for sha in (one, two, one, two):
        deploy.select(prefix, units, sha)
    with pytest.raises(ValueError, match="Published migration"):
        deploy.select(prefix, units, three)


def test_usage_migration_requires_held_reports_and_resolved_recovery(monkeypatch, tmp_path):
    monkeypatch.setattr(storage, "STORAGE", tmp_path)
    monkeypatch.setattr(storage, "run", Mock())
    monkeypatch.setenv("PILOT_REPORTS", "approved")
    with pytest.raises(ValueError, match="Pause reporting"):
        storage.migrate_usage("upgrade-usage")
    monkeypatch.setenv("PILOT_REPORTS", "held")
    receipt = tmp_path / "restored-generation"
    receipt.touch()
    with pytest.raises(ValueError, match="pending recovery"):
        storage.migrate_usage("rollback-usage")
    storage.run.assert_not_called()
    receipt.unlink()
    for operation, filename in (("upgrade-usage", "usage-v2.sql"), ("rollback-usage", "usage-v2-down.sql")):
        storage.migrate_usage(operation)
        assert storage.run.call_args.args == storage.sql("tagwerk", (storage.ROOT / filename).read_text())
