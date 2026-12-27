"""Bound the entire wire vocabulary. Nothing coming from a local log has a field here."""

import base64
import hashlib
import hmac
import json
import re
from dataclasses import dataclass
from uuid import UUID

DURATIONS = ("lt250", "lt1000", "lt3000", "lt10000", "gte10000")
FAMILIES = {
    "day": ("day_generated", "day_empty", "day_cancelled"),
    "assisted": (
        "assisted_generated",
        "assisted_empty",
        "assisted_cancelled",
        "assisted_failed",
    ),
    "proposal": ("proposal_accepted", "proposal_discarded", "proposal_failed"),
    "task": ("task_saved", "task_cancelled", "task_failed"),
    "calendar": (
        "calendar_saved",
        "calendar_system_saved",
        "calendar_cancelled",
        "calendar_failed",
    ),
    "sync": ("sync_completed", "sync_cancelled", "sync_failed"),
}
USAGE = frozenset(kind for family in FAMILIES.values() for kind in family)
DIAGNOSTICS = frozenset(
    {
        "planner_unavailable",
        "planner_response",
        "proposal_write",
        "task_write",
        "reminder_write",
        "calendar_write",
        "sync_offline",
        "sync_denied",
        "sync_service",
    }
)
TIMED = {
    "day_generated",
    "assisted_generated",
    "task_saved",
    "calendar_saved",
    "sync_completed",
}
CHANNELS = {"usage": USAGE, "diagnostics": DIAGNOSTICS}
PERMITTED_FIELDS = {"schema", "version", "build", "channel", "session", "events"}
VERSION = re.compile(r"[0-9]{1,3}\.[0-9]{1,3}(?:\.[0-9]{1,3})?")
SESSION = re.compile(r"[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}")
MAX_BYTES = 8192
MAX_BATCH = 20


def require(condition: bool) -> None:
    if not condition:
        raise ValueError("Invalid batch")


def unique_object(items: list) -> dict:
    result = dict(items)
    require(len(result) == len(items))
    return result


def allowed_releases(text: str) -> frozenset[tuple[str, int]]:
    releases = set()
    for item in text.split(","):
        version, build = item.split(":")
        require(bool(VERSION.fullmatch(version) and re.fullmatch(r"[1-9][0-9]{0,5}", build)))
        releases.add((version, int(build)))
    require(1 <= len(releases) <= 32)
    return frozenset(releases)


@dataclass(frozen=True)
class Batch:
    channel: str
    version: str
    build: int
    session: UUID
    events: list[dict]


def parse(body: bytes, releases: frozenset[tuple[str, int]]) -> Batch:
    require(0 < len(body) <= MAX_BYTES)
    data = json.loads(body.decode("ascii"), object_pairs_hook=unique_object)
    require(type(data) is dict and data.keys() == PERMITTED_FIELDS)
    require(type(data["schema"]) is int and data["schema"] == 1)
    channel = data["channel"]
    require(type(channel) is str and channel in CHANNELS)
    version, build = data["version"], data["build"]
    require(type(version) is str and type(build) is int and (version, build) in releases)
    require(type(data["session"]) is str and bool(SESSION.fullmatch(data["session"])))
    events = data["events"]
    require(type(events) is list and 1 <= len(events) <= MAX_BATCH)
    previous_seq = previous_offset = 0
    for event in events:
        require(type(event) is dict)
        kind = event.get("kind")
        require(type(kind) is str and kind in CHANNELS[channel])
        timed = kind in TIMED or kind in DIAGNOSTICS
        fields = {"seq", "kind", "offset"}
        if timed:
            fields.add("duration")
            require(event.get("duration") in DURATIONS)
        require(event.keys() == fields)
        seq, offset = event["seq"], event["offset"]
        require(type(seq) is int and previous_seq < seq <= 120)
        require(type(offset) is int and previous_offset <= offset < 240)
        require(seq != 1 or offset == 0)
        previous_seq, previous_offset = seq, offset
    return Batch(channel, version, build, UUID(data["session"]), events)


def signature(body: bytes, key: bytes, day: int) -> bytes:
    message = f"tagwerk-v1/{day}\n".encode("ascii") + body
    return base64.b64encode(hmac.digest(key, message, hashlib.sha256))


def authenticated(body: bytes, signed: bytes, key: bytes, day: int) -> bool:
    # Committing a batch is idempotent for longer than this rollover window.
    return len(signed) == 44 and any(
        hmac.compare_digest(signed, signature(body, key, value)) for value in (day, day - 1)
    )
