"""Bundle only the isolated test database's synthetic report. No server, credentials or external resources."""

import base64
import json
import re
from pathlib import Path


def data_uri(file: Path) -> str:
    media_type = {".png": "image/png", ".woff2": "font/woff2", ".txt": "text/plain"}[file.suffix]
    return "data:" + media_type + ";base64," + base64.b64encode(file.read_bytes()).decode()


def write_demo(dist: Path, payload: dict, output: Path):
    assert payload.get("synthetic") is True and payload["state"] == "ready"
    report = json.dumps(payload, ensure_ascii=True, separators=(",", ":")).encode("ascii")
    assert b'"session":' not in report and b'"offset":' not in report
    html = (dist / "index.html").read_text()
    (script,) = (dist / "assets").glob("*.js")
    (css,) = (dist / "assets").glob("*.css")
    code = script.read_text()
    assert "</script" not in code.lower()
    # Limit the inlined module to the same API as the private report, with no network fallback.
    stub = (
        'const fetch = async path => { if (path !== "/api/report") throw Error("Offline");'
        f'return new Response(atob("{base64.b64encode(report).decode()}")) }};\n'
    )
    html = re.sub(
        r'<script type="module"[^>]+></script>',
        lambda _: '<script type="module">' + stub + code + "</script>",
        html,
    )
    html = re.sub(r'<link rel="stylesheet"[^>]+>', lambda _: "<style>" + css.read_text() + "</style>", html)
    html = html.replace(
        "<head>",
        """<head>
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline';
    style-src 'unsafe-inline'; font-src data:; img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'">""",
    )
    for asset in (dist / "assets").iterdir():
        if asset.suffix in {".png", ".woff2"}:
            html = html.replace("/assets/" + asset.name, data_uri(asset))
    html = html.replace("/NOTICE.txt", data_uri(dist / "NOTICE.txt"))
    assert "/assets/" not in html
    output.write_text(html, encoding="utf-8")
