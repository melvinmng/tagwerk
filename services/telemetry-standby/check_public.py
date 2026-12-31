"""Verify standby via a public DNS answer while preserving TLS hostname checks."""

import http.client
import ipaddress
import json
import re
import socket
import ssl
import sys
import urllib.request


def check(host):
    if not re.fullmatch(r"[a-z0-9-]+\.[a-z0-9-]+\.ts\.net", host):
        raise ValueError("Invalid host")
    query = urllib.request.Request(
        f"https://cloudflare-dns.com/dns-query?name={host}&type=A",
        headers={"Accept": "application/dns-json"},
    )
    with urllib.request.urlopen(query, timeout=10) as response:
        addresses = [
            ipaddress.IPv4Address(x["data"])
            for x in json.load(response)["Answer"]
            if x["type"] == 1
        ]
    if not addresses or not all(address.is_global for address in addresses):
        raise ValueError("Missing public DNS answer")
    context = ssl.create_default_context()
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    for index, address in enumerate(addresses):
        cases = [("POST", "/v1/events", 503)]
        if index == 0:
            cases += [("GET", "/v1/events", 405), ("POST", "/v1/events?extra=x", 400)]
            cases += [
                ("GET", path, 404)
                for path in (
                    "/",
                    "/ready",
                    "/status",
                    "/jira",
                    "/api/report",
                    "/v1/events/",
                )
            ]
        for method, path, expected in cases:
            with (
                socket.create_connection((str(address), 10000), timeout=12) as raw,
                context.wrap_socket(raw, server_hostname=host) as stream,
            ):
                body = (
                    b'{"schema":1,"version":"1.0","build":42}'
                    if method == "POST"
                    else b""
                )
                stream.sendall(
                    (
                        f"{method} {path} HTTP/1.1\r\nHost: {host}:10000\r\n"
                        f"X-Tagwerk-Ticket: request\r\nContent-Type: application/json\r\n"
                        f"Content-Length: {len(body)}\r\nConnection: close\r\n\r\n"
                    ).encode()
                    + body
                )
                with http.client.HTTPResponse(stream) as result:
                    result.begin()
                    print(
                        index + 1,
                        stream.version(),
                        method,
                        path,
                        result.status,
                        flush=True,
                    )
                    if result.status != expected or result.getheader(
                        "X-Tagwerk-Ticket"
                    ):
                        raise RuntimeError("Standby check failed")


if __name__ == "__main__":
    check(sys.stdin.readline().strip())
