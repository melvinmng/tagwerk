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
LEGACY_USAGE = frozenset(kind for family in FAMILIES.values() for kind in family)
# Each family is also a suppression unit in metrics.maintain (prefix before the first underscore).
FEATURES = {
    "tabs": ("tabs_plan", "tabs_tasks", "tabs_plugins", "tabs_settings"),
    "view": ("view_day", "view_week", "view_month", "view_date"),
    "planning": (
        "planning_assign",
        "planning_workday",
        "planning_block",
        "planning_travel",
        "planning_probe",
        "planning_assisted",
    ),
    "labels": (
        "labels_open",
        "labels_assign",
        "labels_remove",
        "labels_create",
        "labels_edit",
        "labels_delete",
    ),
    "tasks": (
        "tasks_filter",
        "tasks_edit",
        "tasks_complete",
        "tasks_postpone",
        "tasks_delete",
        "tasks_bulk",
        "tasks_wait",
    ),
    "search": ("search_open", "search_task", "search_event", "search_online", "search_settings"),
    "sources": ("sources_calendars", "sources_reminders", "sources_github", "sources_jira"),
    "projects": ("projects_overview", "projects_detail", "projects_board", "projects_move"),
    "inbox": ("inbox_github", "inbox_personal", "inbox_jira"),
    "focus": ("focus_settings", "focus_start", "focus_pause", "focus_resume", "focus_finish"),
    "alarm": ("alarm_save", "alarm_toggle", "alarm_delete"),
    "shopping": ("shopping_open", "shopping_add", "shopping_check", "shopping_sort", "shopping_translate"),
    "settings": (
        "settings_modules",
        "settings_language",
        "settings_schedule",
        "settings_reminders",
        "settings_quiet",
        "settings_planner",
        "settings_shortcuts",
        "settings_backup",
    ),
    "backup": ("backup_export", "backup_restore"),
    "setup": ("setup_finish",),
    "events": (
        "events_remind",
        "events_deadline",
        "events_time",
        "events_delete",
        "events_create",
        "events_import",
    ),
    "remote": ("remote_assign", "remote_personal", "remote_jira", "remote_create"),
    "assistant": ("assistant_open",),
    "reminders": ("reminders_edit",),
}
FAMILIES.update(FEATURES)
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


def allowed_releases(text: str) -> dict[tuple[str, int], int]:
    """Bind each reviewed build to exactly one usage schema. Existing entries stay on v1."""
    releases = {}
    for item in text.split(","):
        version, build = item.removesuffix(":v2").split(":")
        require(bool(VERSION.fullmatch(version) and re.fullmatch(r"[1-9][0-9]{0,5}", build)))
        key = (version, int(build))
        require(key not in releases)
        releases[key] = 2 if item.endswith(":v2") else 1
    require(1 <= len(releases) <= 32)
    return releases


@dataclass(frozen=True)
class Batch:
    schema: int
    channel: str
    version: str
    build: int
    session: UUID
    events: list[dict]


def parse(body: bytes, releases: dict[tuple[str, int], int]) -> Batch:
    require(0 < len(body) <= MAX_BYTES)
    data = json.loads(body.decode("ascii"), object_pairs_hook=unique_object)
    require(type(data) is dict and data.keys() == PERMITTED_FIELDS)
    schema = data["schema"]
    channel = data["channel"]
    require(type(channel) is str and channel in CHANNELS)
    version, build = data["version"], data["build"]
    require(type(version) is str and type(build) is int and (version, build) in releases)
    expected = releases[(version, build)] if channel == "usage" else 1
    require(type(schema) is int and schema == expected and schema in (1, 2))
    allowed = LEGACY_USAGE if channel == "usage" and schema == 1 else CHANNELS[channel]
    require(type(data["session"]) is str and bool(SESSION.fullmatch(data["session"])))
    events = data["events"]
    require(type(events) is list and 1 <= len(events) <= MAX_BATCH)
    previous_seq = previous_offset = 0
    for event in events:
        require(type(event) is dict)
        kind = event.get("kind")
        require(type(kind) is str and kind in allowed)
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
    return Batch(schema, channel, version, build, UUID(data["session"]), events)


def signature(body: bytes, key: bytes, day: int) -> bytes:
    message = f"tagwerk-v1/{day}\n".encode("ascii") + body
    return base64.b64encode(hmac.digest(key, message, hashlib.sha256))


def authenticated(body: bytes, signed: bytes, key: bytes, day: int) -> bool:
    # Committing a batch is idempotent for longer than this rollover window.
    return len(signed) == 44 and any(
        hmac.compare_digest(signed, signature(body, key, value)) for value in (day, day - 1)
    )
