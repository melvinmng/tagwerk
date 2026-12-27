#!/usr/bin/env python3
"""Build a reproducible, credential-free server template for app-only archives."""
import argparse
import io
from pathlib import Path
from zipfile import ZIP_STORED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
SERVICE = ROOT / "services" / "jira-oauth"
ARCHIVE = ROOT / "app" / "Tagwerk" / "Jira" / "Tagwerk-Jira.zip"
# Never glob this directory. A deployment may hold credentials, overrides and local configuration.
FILES = ("README.md", "README.en.md", "config.mjs", "server.mjs", "preflight.mjs",
         "tagwerk-jira-oauth.service", "service.conf.example", "nginx.conf.example")


def package():
    output = io.BytesIO()
    with ZipFile(output, "w", compression=ZIP_STORED) as archive:
        for name in FILES:
            source = SERVICE / name
            if not source.is_file() or source.is_symlink():
                raise SystemExit(f"Invalid template file: {name}")
            info = ZipInfo("Tagwerk-Jira/" + name, date_time=(2026, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100600 << 16
            data = source.read_bytes()
            if b".ts.net" in data or b"BEGIN PRIVATE KEY" in data or b"JIRA_CLIENT_SECRET=" in data:
                raise SystemExit(f"Private deployment material is not allowed in {name}")
            archive.writestr(info, data)
    return output.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    content = package()
    if args.check:
        if not ARCHIVE.is_file() or ARCHIVE.read_bytes() != content:
            raise SystemExit("Regenerate the app template with python3 scripts/package-jira-service.py")
    else:
        ARCHIVE.write_bytes(content)
    print(f"Jira service template verified ({len(FILES)} files).")


if __name__ == "__main__":
    main()
