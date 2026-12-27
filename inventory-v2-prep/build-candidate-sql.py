#!/usr/bin/env python3
"""Reconstruct one review-only SQL bundle from the exact rehearsed file order.
Never connects to a database, never enables the control row, never publishes.
"""
import hashlib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent
if len(sys.argv) != 2:
    raise SystemExit("Usage: build-candidate-sql.py <new local output.sql>")
out = Path(sys.argv[1]).resolve()
if out.exists():
    raise SystemExit("Refusing to overwrite a file")
manifest = json.loads((ROOT / "candidate-install-manifest.json").read_text())
assert len({x["path"] for x in manifest}) == len(manifest)
expected = {p.name for p in ROOT.glob("*.sql")} - {"catalog-preflight.sql", "reconcile.sql"}
assert {x["path"] for x in manifest} == expected
parts = ["-- REVIEW ONLY: disabled Inventory V2 candidate. Do not execute on production.",
         "begin;",
         "do $$begin if to_regnamespace('bb_inventory_v2') is not null then raise exception 'Existing V2 schema: stop and inspect';end if;end $$;"]
for entry in manifest:
    p = ROOT / entry["path"]
    raw = p.read_bytes()
    if hashlib.sha256(raw).hexdigest() != entry["sha256"]:
        raise SystemExit(f"Source drift: {p.name}; review and rehearse before refreshing manifest")
    body = raw.decode("utf8")
    # Each candidate source wraps itself in a transaction; the entire bundle
    # is instead one transaction. Remove only the standalone outer wrappers.
    lines = body.splitlines(keepends=True)
    wrappers=[i for i,line in enumerate(lines) if line.strip().lower() in ("begin;","commit;")]
    if not wrappers or len(wrappers)!=2 or lines[wrappers[0]].strip().lower()!="begin;" or lines[wrappers[1]].strip().lower()!="commit;":
        raise SystemExit(f"Unexpected transaction wrapper: {p.name}")
    body = "".join(line for i,line in enumerate(lines) if i not in wrappers)
    parts += ["\n-- Candidate source: " + p.name, body]
parts += ["do $$begin if not exists(select from bb_inventory_v2.control where singleton and not enabled and cutover is null and snapshot_ref is null) then raise exception 'Candidate must remain unseeded and disabled';end if;end $$;", "commit;\n"]
with out.open("x",encoding="utf8",newline="\n") as handle:
    handle.write("\n".join(parts))
print("PASS assembled",len(manifest),"hash-pinned SQL files; offline only")
