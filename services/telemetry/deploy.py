"""Export a committed service, install an immutable revision, verify it, or select a previous revision."""

import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
from pathlib import Path

from pilot import ROOT, require, supported_host

PREFIX = Path("/opt/tagwerk-telemetry")
UNITS = Path("/etc/systemd/system")
SYSTEM = "tagwerk-telemetry.service"
FILES = (SYSTEM, "tagwerk-checkpoint.service", "tagwerk-checkpoint.timer")
LOCAL = {"release.json", "images.json", "installed.json"}
CONTAINER_MOUNTS = ("schema.sql", "bootstrap.sql", "usage-v2.sql", "nginx.conf", "pilot-nginx.conf")
DOCKER = ("docker", "--host", "unix:///var/run/docker.sock")


def capture(*args, cwd=ROOT):
    return subprocess.check_output(args, cwd=cwd, text=True, stderr=subprocess.DEVNULL).strip()


def inventory(root):
    contents = {}
    for path in sorted(root.rglob("*")):
        relative = str(path.relative_to(root))
        require(not path.is_symlink(), "Unexpected symlink")
        if path.is_dir() or relative in LOCAL:
            continue
        require(path.is_file(), "Unexpected file type")
        contents[relative] = [
            hashlib.sha256(path.read_bytes()).hexdigest(),
            bool(path.stat().st_mode & 0o111),
        ]
    return contents


def bundle(destination):
    # Only the Git tree supplies sources. No environment, ignored state, credentials or runtime files.
    sha = capture("git", "rev-parse", "HEAD")
    destination.mkdir(mode=0o700, parents=True, exist_ok=False)
    for name in capture("git", "ls-tree", "-r", "--name-only", sha, "--", ".").splitlines():
        path = destination / name
        require(not Path(name).is_absolute() and ".." not in Path(name).parts, "Invalid source path")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(
            subprocess.check_output(["git", "show", f"{sha}:services/telemetry/{name}"], cwd=ROOT)
        )
        path.chmod(0o700 if capture("git", "ls-tree", sha, "--", name).startswith("100755 ") else 0o600)
    manifest = {"commit": sha, "files": inventory(destination)}
    (destination / "release.json").write_text(json.dumps(manifest, sort_keys=True))
    print("Service bundle", sha, len(manifest["files"]), "files")


def validate(root, sha):
    require(re.fullmatch("[0-9a-f]{40}", sha), "Full revision required")
    require(root.is_dir() and not root.is_symlink(), "Invalid release directory")
    manifest = json.loads((root / "release.json").read_text())
    require(manifest == {"commit": sha, "files": inventory(root)}, "Release drift detected")
    require(all((root / name).is_file() for name in FILES), "Missing service unit")


def container_modes(release):
    yield release, 0o700
    package = release / "telemetry"
    yield package, 0o755
    for name in CONTAINER_MOUNTS:
        # A reviewed v1 bundle predates the additive migration and must remain selectable.
        if name == "usage-v2.sql" and not (release / name).exists():
            continue
        yield release / name, 0o644
    for path in package.glob("*.py"):
        yield path, 0o644


def validate_installation(release, sha):
    validate(release, sha)
    for path, expected in container_modes(release):
        require(
            stat.S_IMODE(path.stat().st_mode) == expected,
            f"Container access mode changed for {path.relative_to(release)} (expected {expected:04o})",
        )


def stage(source, prefix, sha):
    validate(source, sha)
    require(
        not any((source / name).exists() for name in ("installed.json", "images.json")),
        "Unexpected host state",
    )
    prefix.mkdir(mode=0o700, parents=True, exist_ok=True)
    release = prefix / sha
    if not release.exists():
        with tempfile.TemporaryDirectory(dir=prefix) as tmp:
            candidate = Path(tmp) / "release"
            shutil.copytree(source, candidate)
            validate(candidate, sha)
            # Private archives lose checkout read bits. Only these files cross the root-only
            # release boundary as individual bind mounts or as code copied into the image.
            for path, mode in container_modes(candidate):
                path.chmod(mode)
            candidate.rename(release)
    validate_installation(release, sha)
    require(
        (release / "release.json").read_bytes() == (source / "release.json").read_bytes(),
        "Manifest changed",
    )
    return release


def image_id(name):
    return capture(*DOCKER, "image", "inspect", "--format", "{{.Id}}", name)


def build(release, sha):
    if (release / "installed.json").exists():
        check_images(release)
        return
    command = (
        *DOCKER,
        "compose",
        "--env-file",
        "/dev/null",
        "-p",
        "tagwerk-pilot",
        "-f",
        "compose.yaml",
        "-f",
        "compose.pilot.yaml",
    )
    env = {"PATH": os.environ["PATH"], "PILOT_RELEASES": "1.0:42", "PILOT_REPORTS": "held"}
    for args in (("pull", "db", "edge"), ("build", "--pull", "ingest", "report")):
        subprocess.run([*command, *args], cwd=release, env=env, check=True)
    config = json.loads(
        subprocess.check_output([*command, "config", "--format", "json"], cwd=release, env=env)
    )
    tags, ids = {}, {}
    for role, spec in config["services"].items():
        name = f"tagwerk-telemetry-{role}:{sha}"
        identity = image_id(spec["image"])
        subprocess.run([*DOCKER, "image", "tag", identity, name], check=True)
        tags[role] = {"image": name}
        ids[name] = identity
    (release / "images.json").write_text(json.dumps({"services": tags}, sort_keys=True))
    (release / "installed.json").write_text(json.dumps(ids, sort_keys=True))
    check_images(release)


def check_images(release):
    images = json.loads((release / "installed.json").read_text())
    tags = json.loads((release / "images.json").read_text())["services"]
    require(
        set(tags) == {"db", "ingest", "maintenance", "report", "watchdog", "edge"}, "Incomplete release"
    )
    require(
        {k: {"image": f"tagwerk-telemetry-{k}:{release.name}"} for k in tags} == tags, "Unexpected tags"
    )
    require({t["image"]: image_id(t["image"]) for t in tags.values()} == images, "Image drift")


def select(prefix, units, sha):
    release = prefix / sha
    validate_installation(release, sha)
    current = prefix / "current"
    require(not prefix.is_symlink() and not units.is_symlink(), "Invalid installation root")
    pending = prefix / ".installing"
    old = None
    if os.path.lexists(current):
        require(current.is_symlink() and current.exists(), "Invalid current release")
        old = current.resolve(strict=True)
        require(old.parent == prefix, "Foreign release")
        validate(old, old.name)
        for file in ("schema.sql", "bootstrap.sql"):
            require(
                (release / file).read_bytes() == (old / file).read_bytes(),
                "Schema migration review required",
            )
        for file in ("usage-v2.sql", "usage-v2-down.sql"):
            if (old / file).exists() and (release / file).exists():
                require(
                    (old / file).read_bytes() == (release / file).read_bytes(),
                    "Published migration changed",
                )
    resume = os.path.lexists(pending)
    if resume:
        require(
            not pending.is_symlink()
            and pending.is_file()
            and pending.stat().st_uid == os.getuid()
            and pending.stat().st_mode & 0o077 == 0
            and pending.read_text() == sha,
            "Foreign transaction",
        )
    for name in FILES:
        target = units / name
        if os.path.lexists(target):
            allowed = [] if old is None else [(old / name).read_bytes()]
            if resume:
                allowed.append((release / name).read_bytes())
            require(
                not target.is_symlink()
                and target.is_file()
                and target.stat().st_uid == os.getuid()
                and target.read_bytes() in allowed,
                "Unmanaged system unit",
            )
    if not resume:
        with tempfile.NamedTemporaryFile(dir=prefix, delete=False, mode="w") as marker:
            marker.write(sha)
        os.replace(marker.name, pending)
    for name in FILES:
        with tempfile.NamedTemporaryFile(dir=units, delete=False) as handle:
            handle.write((release / name).read_bytes())
            os.fchmod(handle.fileno(), 0o644)
        os.replace(handle.name, units / name)
    with tempfile.TemporaryDirectory(dir=prefix) as tmp:
        link = Path(tmp) / "new"
        link.symlink_to(sha)
        os.replace(link, current)
    pending.unlink()


def audit(sha, *, prefix=PREFIX, units=UNITS):
    release = prefix / sha
    validate_installation(release, sha)
    require(not os.path.lexists(prefix / ".installing"), "Incomplete installation")
    require((prefix / "current").resolve(strict=True) == release, "Wrong active release")
    require(all((release / f).read_bytes() == (units / f).read_bytes() for f in FILES), "Unit drift")
    for path in (prefix, release, *release.rglob("*"), *(units / f for f in FILES)):
        require(
            not path.is_symlink()
            and path.stat().st_uid == 0
            and not stat.S_IMODE(path.stat().st_mode) & 0o022,
            "Untrusted release",
        )
    check_images(release)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("bundle", "check", "install", "select", "audit"))
    parser.add_argument("argument")
    args = parser.parse_args()
    os.umask(0o077)
    if args.operation == "bundle":
        bundle(Path(args.argument).resolve())
        return
    sha = args.argument
    if args.operation == "check":
        validate(ROOT, sha)
        print("Service source inventory matches", sha)
        return
    require(os.getuid() == 0 and supported_host(), "Use a reviewed LTS host")
    require(re.fullmatch("[0-9a-f]{40}", sha), "Full revision required")
    if args.operation != "audit":
        for unit in FILES:
            require(
                subprocess.run(["systemctl", "is-active", "--quiet", unit]).returncode in (3, 4),
                "Stop services first",
            )
        if args.operation == "install":
            release = stage(ROOT, PREFIX, sha)
            build(release, sha)
        else:
            validate(PREFIX / sha, sha)
            check_images(PREFIX / sha)
        select(PREFIX, UNITS, sha)
        subprocess.run(["systemctl", "daemon-reload"], check=True)
    audit(sha)
    print("Verified service sources, units and image identities", sha)


if __name__ == "__main__":
    main()
