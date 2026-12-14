#!/usr/bin/env python3
"""Read-only catalog dump for the card-back mapping (JOB 1).

Prints every expansion (id, name, series, set_code, release_date,
card_count_official, actual card count) and answers the five
back-mapping questions with plain SQL LIKE searches.

Usage:
    python3 tools/list_expansions.py [--db assets/database/card_catalog.db]
                                     [--out tools/out/expansions.txt]
"""

import argparse
import sqlite3
import sys
from pathlib import Path


def like(conn, table, column, pattern):
    return conn.execute(
        f"SELECT id, name FROM {table} WHERE {column} LIKE ? ORDER BY id",
        (pattern,),
    ).fetchall()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--db", default="assets/database/card_catalog.db")
    ap.add_argument("--out", default="tools/out/expansions.txt")
    args = ap.parse_args()

    db_path = Path(args.db)
    if not db_path.exists():
        print(f"catalog not found: {db_path}", file=sys.stderr)
        return 1

    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    try:
        lines: list[str] = []
        emit = lines.append

        emit("== ALL EXPANSIONS ==")
        emit("id | name | series | set_code | release_date | card_count_official | cards_in_catalog")
        rows = conn.execute(
            """
            SELECT e.id, e.name, e.series, e.set_code, e.release_date,
                   e.card_count_official,
                   (SELECT COUNT(*) FROM cards c WHERE c.expansion_id = e.id)
            FROM expansions e
            ORDER BY e.series, e.release_date, e.id
            """
        ).fetchall()
        for r in rows:
            emit(" | ".join("" if v is None else str(v) for v in r))
        emit(f"-- {len(rows)} expansions")

        def section(title, found, extra=""):
            emit("")
            emit(f"== {title} ==")
            if extra:
                emit(extra)
            if not found:
                emit("no matches")
            for row in found:
                emit(" | ".join("" if v is None else str(v) for v in row))
            emit(f"-- {len(found)} match(es)")

        # Q1: TCG Pocket sets (series or id pattern).
        pocket = {}
        for r in conn.execute(
            "SELECT id, name, series FROM expansions "
            "WHERE series LIKE '%Pocket%' OR series LIKE '%TCG Pocket%' "
            "OR id LIKE 'pocket%' ORDER BY id"
        ).fetchall():
            pocket[r[0]] = r
        section("Q1 TCG Pocket expansions (series/id pattern)",
                sorted(pocket.values()))

        # Q2: World Championship decks.
        wc = {}
        for col in ("name", "id", "series"):
            for pat in ("%World Championship%", "%Worlds%", "%WCD%"):
                for r in like(conn, "expansions", col, pat):
                    wc[r[0]] = (r[0], r[1])
        for r in conn.execute(
            "SELECT DISTINCT c.id, c.name || ' [' || c.expansion_id || ']' FROM cards c "
            "WHERE c.name LIKE '%World Championship%' OR c.name LIKE '%Worlds%' "
            "ORDER BY c.id"
        ).fetchall():
            wc[r[0]] = r
        section("Q2 World Championship decks (expansions + cards)", sorted(wc.values()))

        # Q3: Trainer Deck A/B.
        td = {}
        for col in ("name", "id", "series"):
            for r in like(conn, "expansions", col, "%Trainer Deck%"):
                td[r[0]] = (r[0], r[1])
        for r in conn.execute(
            "SELECT DISTINCT c.id, c.name || ' [' || c.expansion_id || ']' FROM cards c "
            "WHERE c.name LIKE '%Trainer Deck%' ORDER BY c.id"
        ).fetchall():
            td[r[0]] = r
        section("Q3 Trainer Deck A/B (expansions + cards)", sorted(td.values()))

        # Q4: Ancient Mew card(s).
        am = conn.execute(
            "SELECT id, name, expansion_id FROM cards "
            "WHERE name LIKE '%Ancient Mew%' ORDER BY id"
        ).fetchall()
        section("Q4 Ancient Mew cards (id | name | expansion)", am)

        # Q5: Japan-exclusive / Japanese expansions. Plain LIKE on
        # name/series/id; also list every distinct series so an
        # English-only catalog is visible at a glance.
        jp = {}
        for col in ("name", "id", "series"):
            for pat in ("%Japan%", "%Japanese%"):
                for r in like(conn, "expansions", col, pat):
                    jp[r[0]] = (r[0], r[1])
        series_rows = conn.execute(
            "SELECT DISTINCT series FROM expansions ORDER BY series"
        ).fetchall()
        section("Q5 Japan-exclusive expansions (name/id/series LIKE %Japan%/%Japanese%)",
                sorted(jp.values()),
                extra="distinct series in catalog:\n" +
                      "\n".join(f"  {r[0]}" for r in series_rows))

        text = "\n".join(lines) + "\n"
        out_path = Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(text, encoding="utf-8")
        print(text)
        print(f"wrote {out_path}", file=sys.stderr)
        return 0
    finally:
        conn.close()


if __name__ == "__main__":
    raise SystemExit(main())
