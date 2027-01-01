"""Role-scoped database operations. Never include a connection, query, payload or exception in a log."""

from collections.abc import Callable
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import date

import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb

from .contract import Batch


@dataclass(frozen=True)
class Snapshot:
    today: date
    healthy: bool
    daily: list[dict]
    monthly: list[dict]


class NotReady(Exception):
    pass


class Store:
    def __init__(
        self,
        connect: Callable[[], psycopg.Connection],
        *,
        report_scope: frozenset[tuple[str, int]] | None = frozenset(),
    ):
        self.report_scope = report_scope
        self.connect = connect

    @contextmanager
    def transaction(self):
        with self.connect() as connection, connection.cursor(row_factory=dict_row) as cursor:
            cursor.execute("SET LOCAL TIME ZONE 'UTC'")
            yield cursor

    def ready(self):
        with self.transaction() as cursor:
            cursor.execute("SELECT 1")

    def require_usage_v2(self):
        with self.transaction() as cursor:
            self._check_usage_v2(cursor)

    @staticmethod
    def _check_usage_v2(cursor):
        cursor.execute(
            "SELECT 1 FROM pg_constraint WHERE conrelid = 'metrics.samples'::regclass "
            "AND conname = 'samples_usage_v2' AND convalidated"
        )
        if not cursor.fetchone():
            raise NotReady

    def accept(self, batch: Batch):
        # Keep schema provenance through existing daily/monthly rollups without adding an identifier.
        events = batch.events
        if batch.schema == 2:
            events = [{**event, "kind": "v2" + event["kind"]} for event in events]
        with self.transaction() as cursor:
            if batch.schema == 2:
                self._check_usage_v2(cursor)
            cursor.execute(
                "SELECT metrics.accept_batch(%s, %s, %s, %s, %s) AS accepted",
                (
                    batch.session,
                    batch.channel,
                    batch.version,
                    batch.build,
                    Jsonb(events),
                ),
            )
            if not cursor.fetchone()["accepted"]:
                raise NotReady

    def maintain(self):
        with self.transaction() as cursor:
            cursor.execute("SELECT metrics.maintain()")

    def snapshot(self, *, enabled: bool) -> Snapshot:
        with self.transaction() as cursor:
            cursor.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            # Just after midnight, the hourly sweep may not have closed yesterday yet.
            cursor.execute(
                "SELECT coalesce((SELECT maintained_at::date FROM metrics.health), CURRENT_DATE) AS today, "
                "EXISTS (SELECT FROM metrics.health WHERE maintained_at BETWEEN now() - interval '3 hours' "
                "AND clock_timestamp()) AS healthy"
            )
            status = cursor.fetchone()
            daily, monthly = [], []
            if enabled and status["healthy"] and self.report_scope != frozenset():
                # Match exact pairs before grouping. Two independent lists would allow cross-pair leakage.
                scope = ""
                params = None
                if self.report_scope:
                    versions, builds = zip(*self.report_scope, strict=True)
                    scope = "AND (version, build) IN (SELECT * FROM unnest(%s::text[], %s::integer[])) "
                    params = (list(versions), list(builds))
                cursor.execute(
                    "SELECT period, version, build, channel, kind, n, histogram FROM metrics.daily "
                    "WHERE period > CURRENT_DATE - 89 AND period < CURRENT_DATE "
                    + scope
                    + "ORDER BY period, build, kind",
                    params,
                )
                daily = cursor.fetchall()
                # The month view only shows usage totals and rates. Do not copy every historical build,
                # diagnostic group and latency histogram into the report worker for that summary.
                cursor.execute(
                    "SELECT period, channel, kind, sum(n)::bigint AS n, NULL::bigint[] AS histogram "
                    "FROM metrics.monthly WHERE channel = 'usage' "
                    "AND period >= date_trunc('month', CURRENT_DATE) - interval '22 months' "
                    "AND period < date_trunc('month', CURRENT_DATE) "
                    + scope
                    + "GROUP BY period, channel, kind ORDER BY period, kind",
                    params,
                )
                monthly = cursor.fetchall()
            return Snapshot(status["today"], status["healthy"], daily, monthly)
