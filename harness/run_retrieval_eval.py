#!/usr/bin/env python3
"""Measures retrieval against hand-labeled evidence (phase 2 DoD).

Recall@k is the question that matters here: when a job posting asks for something, does the
chunk that actually proves it appear in the handful the user will be shown? A claim can only
cite evidence that retrieval surfaced, so anything missed at this stage is invisible to every
later phase.

    python3 harness/run_retrieval_eval.py
    python3 harness/run_retrieval_eval.py --k 5 --k 10
"""
import argparse
import json
import statistics
import subprocess
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BINARY = ROOT / ".build" / "debug" / "jobfit-eval"
LABELS = ROOT / "datasets" / "retrieval" / "labels.jsonl"
REPORTS = ROOT / "reports"


def read_jsonl(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").split("\n") if line.strip()]


def rank_all(queries, limit):
    """One subprocess for every query together: the embedding model takes seconds to load and
    reloading it per query would dominate the measurement."""
    proc = subprocess.run(
        [str(BINARY), "--retrieve", str(limit)],
        input="\n".join(queries), capture_output=True, text=True, cwd=ROOT,
    )
    if proc.returncode != 0:
        raise SystemExit(f"retrieval failed:\n{proc.stderr[:1000]}")
    ranked = {}
    for line in proc.stdout.split("\n"):
        if line.strip():
            row = json.loads(line)
            ranked[row["query"]] = row["hits"]
    return ranked


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--k", type=int, action="append", help="cut-offs to report (default 1, 3, 5, 10)")
    args = parser.parse_args()
    cutoffs = sorted(args.k or [1, 3, 5, 10])

    labels = [row for row in read_jsonl(LABELS) if row.get("relevantChunkIds")]
    if not labels:
        raise SystemExit(
            f"No labeled queries in {LABELS.relative_to(ROOT)}.\n"
            "Label them first: python3 labeler/server.py, then open http://127.0.0.1:8765/retrieval"
        )

    ranked = rank_all([row["query"] for row in labels], max(cutoffs))

    per_query = []
    for row in labels:
        relevant = set(row["relevantChunkIds"])
        hits = ranked.get(row["query"], [])
        returned = [hit["chunkID"] for hit in hits]
        entry = {"query": row["query"], "relevant": len(relevant), "returned": returned[:5]}
        for k in cutoffs:
            found = relevant & set(returned[:k])
            # Recall, not precision: the question is whether the proof was reachable at all.
            entry[f"recall@{k}"] = round(len(found) / len(relevant), 3)
        # Where the first correct chunk landed. A 1 means the top result was already right.
        entry["firstRelevantRank"] = next(
            (i + 1 for i, cid in enumerate(returned) if cid in relevant), None
        )
        per_query.append(entry)

    summary = {}
    for k in cutoffs:
        values = [q[f"recall@{k}"] for q in per_query]
        summary[f"recall@{k}"] = round(statistics.mean(values), 3)
        summary[f"queriesWithNothingFound@{k}"] = sum(1 for v in values if v == 0)

    ranks = [q["firstRelevantRank"] for q in per_query if q["firstRelevantRank"]]
    summary["medianFirstRelevantRank"] = statistics.median(ranks) if ranks else None
    summary["queriesWithNoRelevantAnywhere"] = sum(
        1 for q in per_query if q["firstRelevantRank"] is None
    )

    report = {
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "queries": len(labels),
        "summary": summary,
        "perQuery": per_query,
    }

    REPORTS.mkdir(exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d-%H%M")
    base = REPORTS / f"retrieval-{stamp}"
    base.with_suffix(".json").write_text(json.dumps(report, indent=2) + "\n")

    lines = [
        "# Retrieval report",
        "",
        f"- generated: {report['generatedAt']}",
        f"- labeled queries: {report['queries']}",
        "",
        "| metric | value |",
        "|---|---|",
    ]
    lines += [f"| {key} | {value} |" for key, value in summary.items()]
    lines += ["", "## Per query", "", "| query | relevant | " +
              " | ".join(f"r@{k}" for k in cutoffs) + " | first hit |", "|---|---|" +
              "---|" * (len(cutoffs) + 1)]
    for q in per_query:
        cells = " | ".join(str(q[f"recall@{k}"]) for k in cutoffs)
        lines.append(f"| {q['query']} | {q['relevant']} | {cells} | {q['firstRelevantRank'] or 'not found'} |")
    text = "\n".join(lines) + "\n"
    base.with_suffix(".md").write_text(text)
    print(f"wrote {base.with_suffix('.md').relative_to(ROOT)}\n")
    print(text)


if __name__ == "__main__":
    main()
