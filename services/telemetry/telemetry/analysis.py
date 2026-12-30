"""Compute fixed windows over released cells. Never derive person counts or join different purposes."""

from collections import Counter, defaultdict
from datetime import date, timedelta
from math import ceil

from .contract import DIAGNOSTICS, DURATIONS, FAMILIES, LEGACY_USAGE, TIMED, USAGE
from .database import Snapshot

RATE_MINIMUM = 30
TIMING_MINIMUM = 40
COMPARISON_MINIMUM = 60


def ratio(numerator: int, denominator: int) -> dict | None:
    if denominator < RATE_MINIMUM:
        return None
    return {"num": numerator, "den": denominator}


def quantile(histogram: list[int], percentile: int) -> str:
    rank = ceil(sum(histogram) * percentile / 100)
    for bucket, n in zip(DURATIONS, histogram, strict=True):
        rank -= n
        if rank <= 0:
            return bucket
    raise ValueError("Missing duration sample")


def summarize(rows: list[dict]) -> dict:
    schemas = set()
    usage = Counter()
    errors = Counter()
    error_days = defaultdict(set)
    bins = defaultdict(lambda: [0] * len(DURATIONS))
    activity = Counter()
    for row in rows:
        kind, count = row["kind"], row["n"]
        if row["channel"] == "diagnostics" and kind in DIAGNOSTICS:
            errors[kind] += count
            error_days[kind].add(row["period"])
        elif row["channel"] == "usage" and (
            kind in LEGACY_USAGE or (kind.startswith("v2") and kind[2:] in USAGE)
        ):
            schemas.add(2 if kind.startswith("v2") else 1)
            kind = kind.removeprefix("v2")
            usage[kind] += count
            activity[row["period"]] += count
            if kind in TIMED and row["histogram"]:
                bins[kind] = [a + b for a, b in zip(bins[kind], row["histogram"], strict=True)]

    counts = {name: sum(usage[k] for k in family) for name, family in FAMILIES.items()}
    cancelled = sum(value for kind, value in usage.items() if kind.endswith("_cancelled"))
    generated = usage["day_generated"] + usage["assisted_generated"]
    accepted = usage["proposal_accepted"]
    timings = [
        {
            "kind": kind,
            "n": sum(hist),
            "median": quantile(hist, 50),
            "p95": quantile(hist, 95),
            "bins": hist,
        }
        for kind, hist in sorted(bins.items())
        if sum(hist) >= TIMING_MINIMUM
    ]
    return {
        "usageSchemas": sorted(schemas),
        "actions": usage.total(),
        "features": [{"key": name, "n": n} for name, n in counts.items() if n],
        "outcomes": dict(usage),
        "errors": [
            {"kind": kind, "n": n, "days": len(error_days[kind])} for kind, n in errors.most_common()
        ],
        "rates": {
            "planning": ratio(generated, counts["day"] + counts["assisted"]),
            "adoption": ratio(accepted, accepted + usage["proposal_discarded"]),
            "cancellation": ratio(
                cancelled, sum(counts[name] for name in ("day", "assisted", "task", "calendar", "sync"))
            ),
        },
        "timings": timings,
        "activity": [{"date": day.isoformat(), "n": n} for day, n in sorted(activity.items())],
    }


def window(rows: list[dict], start: date, end: date) -> dict:
    selected = [row for row in rows if start <= row["period"] < end]
    releases = defaultdict(list)
    for row in selected:
        releases[(row["version"], row["build"])].append(row)

    def order(release):
        version, build = release
        return tuple(int(part) for part in version.split(".")), build

    return {
        "start": start.isoformat(),
        "end": (end - timedelta(days=1)).isoformat(),
        "summary": summarize(selected),
        "builds": [
            {
                "version": version,
                "build": build,
                **summarize(releases[(version, build)]),
            }
            for version, build in sorted(releases, key=order, reverse=True)
        ],
    }


def findings(snapshot: Snapshot, windows: dict) -> list[dict]:
    """Deterministic keys coalesce repeated evaluations. No notifications, webhooks or issue publishing."""
    monday = snapshot.today - timedelta(days=snapshot.today.weekday())
    start = monday - timedelta(days=7)
    last_week = window(snapshot.daily, start, monday)["summary"]
    results = {}
    builds = windows["28"]["builds"]

    def add(category, signal, evidence):
        if category in {"rate", "latency"}:
            pair = "-".join(item["version"] + "." + str(item["build"]) for item in builds[:2])
            key = f"{category}-{signal}-{pair}"
        else:
            key = f"{monday.isoformat()}-{category}-{signal}"
        results[key] = {
            "id": key,
            "category": category,
            "signal": signal,
            "evidence": evidence,
        }

    if last_week["actions"] >= 50:
        add(
            "weekly",
            "summary",
            {
                "start": start.isoformat(),
                "actions": last_week["actions"],
                "rates": last_week["rates"],
            },
        )
    for error in windows["7"]["summary"]["errors"]:
        if error["days"] >= 2 and error["n"] >= 20:
            add("recurring", error["kind"], {"days": error["days"], "n": error["n"]})

    if len(builds) >= 2:
        current, previous = builds[:2]
        labels = {
            key: f"{item['version']} ({item['build']})"
            for key, item in (("current", current), ("previous", previous))
        }
        for name, new in current["rates"].items():
            old = previous["rates"][name]
            if new and old and min(new["den"], old["den"]) >= COMPARISON_MINIMUM:
                delta = new["num"] / new["den"] - old["num"] / old["den"]
                if (delta if name == "cancellation" else -delta) >= 0.1 - 1e-10:
                    add("rate", name, {**labels, "before": old, "after": new})
        by_kind = {item["kind"]: item for item in previous["timings"]}
        for new in current["timings"]:
            old = by_kind.get(new["kind"])
            if (
                old
                and min(old["n"], new["n"]) >= COMPARISON_MINIMUM
                and DURATIONS.index(new["p95"]) - DURATIONS.index(old["p95"]) >= 2
            ):
                add(
                    "latency",
                    new["kind"],
                    {
                        **labels,
                        "before": old["p95"],
                        "after": new["p95"],
                        "beforeN": old["n"],
                        "afterN": new["n"],
                    },
                )
    return list(results.values())


def report(snapshot: Snapshot, enabled: bool) -> dict:
    date_closed = snapshot.today - timedelta(days=1)
    response = {
        "through": date_closed.isoformat(),
        "state": "held" if not enabled else "ready" if snapshot.healthy else "stale",
        "limits": {
            "sessions": 10,
            "rate": RATE_MINIMUM,
            "timing": TIMING_MINIMUM,
            "comparison": COMPARISON_MINIMUM,
        },
        "windows": {},
        "findings": [],
        "months": [],
    }
    if not enabled or not snapshot.healthy:
        return response
    windows = {
        str(days): window(snapshot.daily, snapshot.today - timedelta(days=days), snapshot.today)
        for days in (7, 28, 84)
    }
    response["windows"] = windows
    response["findings"] = findings(snapshot, windows)
    for period in sorted({row["period"] for row in snapshot.monthly}):
        rows = [row for row in snapshot.monthly if row["period"] == period]
        summary = summarize(rows)
        response["months"].append(
            {
                "month": period.isoformat(),
                "actions": summary["actions"],
                "rates": summary["rates"],
            }
        )
    return response
