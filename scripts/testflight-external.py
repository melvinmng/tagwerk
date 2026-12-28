#!/usr/bin/python3
"""Read upload receipts and validate external TestFlight release plans. No Apple writes."""
import argparse
import json
import os
import plistlib
import subprocess
import time
import sys
from pathlib import Path

ROOT = Path.home() / "Library/Developer/Tagwerk/TestFlight"
GROUPS = {"friends": "Tagwerk Friends & Family", "beta": "Tagwerk Beta"}
BASE = "991033d7649901fb0e4a4d1adc37492df091d1e1"  # Build 2 app tree
APP = "https://appstoreconnect.apple.com/teams/47247050-afe7-4cca-82d6-35eb6d3450cd/apps/6850422989/testflight/ios"


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT / "repository.git"), *args], text=True).strip()


def receipt(number):
    folder = ROOT / f"Build-{number}"
    log = folder / "upload.log"
    if not log.exists() or "** EXPORT SUCCEEDED **" not in log.read_text(errors="replace"):
        return None
    with (folder / "Tagwerk.xcarchive/Info.plist").open("rb") as stream:
        props = plistlib.load(stream)["ApplicationProperties"]
    if props["CFBundleIdentifier"] != "com.melvinmng.tagwerk" or str(props["CFBundleVersion"]) != str(number):
        raise ValueError("Unexpected archive identity")
    commit = (folder / "commit").read_text().strip()
    if len(commit) != 40 or git("rev-parse", "--verify", commit + "^{commit}") != commit:
        raise ValueError("Invalid upload revision")
    return dict(build=number, version=props["CFBundleShortVersionString"], commit=commit)


def plan(target, rows, groups):
    """Require a complete, fresh snapshot of the version's build table."""
    if not groups or not set(groups) <= GROUPS.keys():
        raise ValueError("Explicit external group selection required")
    if not rows or any(row["version"] != target["version"] for row in rows):
        raise ValueError("Check the full version in App Store Connect")
    matches = [row for row in rows if row["build"] == target["build"]]
    if len(matches) != 1:
        raise ValueError("Build missing or ambiguous")
    selected = matches[0]
    for row in rows:
        if row["status"] in ("Waiting for Review", "In Review", "In Beta Review", "Waiting for Beta Review"):
            raise ValueError(f"Review already pending for build {row['build']}")
        if row["status"] not in ("Ready to Submit", "Ready to Test", "Testing", "Expired", "Rejected", "Approved"):
            raise ValueError("Check unexpected build status: " + row["status"])
    if selected["status"] not in ("Ready to Submit", "Ready to Test", "Testing", "Approved"):
        raise ValueError("Build not eligible")
    wanted = {GROUPS[key] for key in groups}
    assigned = set(selected["groups"]) - {"Tagwerk intern"}
    if assigned - wanted and selected["status"] == "Ready to Submit":
        raise ValueError("Submission would include other groups")
    return dict(target=target, add=sorted(wanted - assigned), notify=True,
                submit_if_requested=selected["status"] == "Ready to Submit", url=APP)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["pending", "changes", "saved", "plan", "request", "claim"])
    parser.add_argument("number", nargs="?", type=int)
    parser.add_argument("--since", type=int, default=2)
    parser.add_argument("--groups", nargs="+", choices=list(GROUPS))
    args = parser.parse_args()
    if args.action == "pending":
        for folder in sorted(ROOT.glob("Build-[0-9]*")):
            if folder.name[6:].isdigit() and not (folder / "what-to-test.saved").exists():
                info = receipt(int(folder.name[6:]))
                if info:
                    print(json.dumps(info))
        request = ROOT / "external-request.json"
        if request.exists():
            print(request.read_text())
        return
    if not args.number or not (info := receipt(args.number)):
        parser.error("A completed local upload is required")
    if args.action == "claim":
        source = ROOT / "external-request.json"
        claimed = ROOT / f"external-{args.number}-{time.time_ns()}.json"
        source.rename(claimed)
        data = json.loads(claimed.read_text())
        if data["target"] != info or data["groups"] != args.groups or data["expires"] <= time.time():
            raise ValueError("Expired or mismatched release request")
        result = plan(info, json.load(sys.stdin), args.groups)
        print(json.dumps(result, indent=2))
    elif args.action == "request":
        if not args.groups:
            parser.error("Choose friends, beta or both")
        request = dict(target=info, groups=args.groups, expires=int(time.time()) + 3600)
        print(json.dumps(request, indent=2))
        if input(f"Type RELEASE {args.number} to authorize external testing and notification: ") != f"RELEASE {args.number}":
            parser.error("Cancelled")
        with (ROOT / "external-request.json").open("x") as stream:
            json.dump(request, stream)
    elif args.action == "plan":
        print(json.dumps(plan(info, json.load(sys.stdin), args.groups), indent=2))
    elif args.action == "saved":
        (ROOT / f"Build-{args.number}/what-to-test.saved").write_text(json.dumps(info))
    else:
        if not 2 <= args.since < args.number:
            parser.error("Expected an earlier baseline build")
        base = BASE if args.since == 2 else receipt(args.since)["commit"]
        if git("merge-base", base, info["commit"]) != base:
            parser.error("Invalid baseline history")
        print(json.dumps(info))
        print(git("log", "--reverse", "--format=%h %s", "--stat", base + ".." + info["commit"],
                  "--", "app/Tagwerk", "app/Packages", "app/TagwerkShare", "app/TagwerkWidget", "app/TagwerkFocusMonitor", "app/Design", "app/project.yml"))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, FileExistsError, FileNotFoundError) as error:
        sys.exit(str(error))
