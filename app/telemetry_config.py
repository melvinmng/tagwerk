"""Generate the private destination separately from release approval. Never log either file."""

import os
import plistlib
import re
import stat
import sys
import tempfile
from pathlib import Path

APP = Path(__file__).resolve().parent
LOCAL = Path.home() / "Library/Application Support/Tagwerk/Telemetry"
RESOURCE = "TelemetryTarget.plist"
OUTPUT = APP / "build" / RESOURCE
LABEL = r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
MANIFEST = "PrivacyInfo.xcprivacy"


def require(condition):
    if not condition:
        raise ValueError("Invalid telemetry configuration")


def read(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def write(path, data):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as stream:
        temporary = Path(stream.name)
        plistlib.dump(data, stream)
    os.replace(temporary, path)


def write_if_changed(path, data):
    payload = plistlib.dumps(data)
    if path.exists() and not path.is_symlink() and path.is_file():
        try:
            if path.read_bytes() == payload:
                return
        except OSError:
            pass
    path.unlink(missing_ok=True)
    write(path, data)


def local_file(source):
    require(not LOCAL.is_symlink() and LOCAL.stat().st_uid == os.getuid())
    require(stat.S_IMODE(LOCAL.stat().st_mode) == 0o700)
    descriptor = os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(descriptor, "rb") as stream:
        metadata = os.fstat(descriptor)
        require(stat.S_ISREG(metadata.st_mode) and metadata.st_nlink == 1)
        require(metadata.st_uid == os.getuid() and stat.S_IMODE(metadata.st_mode) == 0o600)
        return plistlib.load(stream)


def destination(required):
    source = LOCAL / "target.plist"
    if not required and not os.path.lexists(source):
        return {}
    target = local_file(source)
    require(isinstance(target, dict) and set(target) == {"host"})
    require(re.fullmatch(LABEL + r"\." + LABEL + r"\.ts\.net", target["host"]))
    return target


def release_configuration(commit, version, build, internal):
    target = destination(required=True)
    approval = LOCAL / "approval.plist"
    mandatory = LOCAL / "require-approval.plist"
    if internal == "false" and os.path.lexists(mandatory):
        require(local_file(mandatory) == {"policy": "funnel-v1"})
        require(os.path.lexists(approval))
    if os.path.lexists(approval) and internal == "false":
        require(re.fullmatch(r"[a-f0-9]{40}", commit))
        require(re.fullmatch(r"[0-9]{1,3}\.[0-9]{1,3}(?:\.[0-9]{1,3})?", version))
        require(re.fullmatch(r"[1-9][0-9]{0,5}", build))
        target.update(approval="funnel-v1", release=version + ":" + build)
        require(local_file(approval) == dict(target, commit=commit))
    return target


def main(operation, *args):
    if operation == "generate":
        # XcodeGen also runs on development machines and CI without a configured destination.
        # Keep the existing mtime when the generated plist bytes are unchanged so Xcode does not re-copy unchanged resources.
        try:
            write_if_changed(OUTPUT, destination(required=False))
        except Exception:
            OUTPUT.unlink(missing_ok=True)
            raise
        return
    commit, version, build, internal, *paths = args
    require(internal in ("true", "false"))
    target = release_configuration(commit, version, build, internal)
    enabled = "approval" in target
    expected = read(APP / ("TelemetryTest" if enabled else "Tagwerk") / MANIFEST)
    require(expected["NSPrivacyTracking"] is False)
    require(len(expected["NSPrivacyCollectedDataTypes"]) == (4 if enabled else 0))
    if enabled:
        interactions = [item for item in expected["NSPrivacyCollectedDataTypes"]
                        if item["NSPrivacyCollectedDataType"] == "NSPrivacyCollectedDataTypeProductInteraction"]
        require(len(interactions) == 1 and interactions[0]["NSPrivacyCollectedDataTypeTracking"] is False)
        require(interactions[0]["NSPrivacyCollectedDataTypePurposes"] == ["NSPrivacyCollectedDataTypePurposeAnalytics"])
    if operation == "prepare":
        # Only the release helper's disposable git archive is eligible for this operation.
        require(Path.cwd().resolve() == APP and APP.parent.name.startswith("work."))
        require(read(OUTPUT) == destination(required=True))
        if enabled:
            write(APP / "Tagwerk" / MANIFEST, expected)
            write(OUTPUT, target)
        print("Telemetry destination verified. Collection " + ("approved for this build." if enabled else "disabled."))
    elif operation == "verify":
        bundle = Path(paths[0])
        require(read(bundle / RESOURCE) == target)
        require(plistlib.dumps(read(bundle / MANIFEST)) == plistlib.dumps(expected))
        require(not (bundle / "TelemetryPilot.plist").exists())
        require(not list((bundle / "PlugIns").glob("*.appex/" + RESOURCE)))
        print("Archived telemetry destination, approval and manifest verified.")
    else:
        raise ValueError("Unknown operation")


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except Exception:
        sys.exit("Telemetry target, release approval or privacy manifest invalid. Release stopped.")
