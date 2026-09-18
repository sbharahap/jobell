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
BINARY = ROOT / ".build" / "debug" / "jobell-eval"
LABELS = ROOT / "datasets" / "retrieval" / "labels.jsonl"
REPORTS = ROOT / "reports"


def read_jsonl(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").split("\n") if line.strip()]


def rank_all(queries, limit, weight=0.7):
    """One subprocess for every query together: the embedding model takes seconds to load and
    reloading it per query would dominate the measurement."""
    proc = subprocess.run(
        [str(BINARY), "--retrieve", str(limit), str(weight)],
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
    parser.add_argument("--weight", type=float, default=0.7, help="semantic weight, 0 is BM25 only")
    parser.add_argument("--sweep", action="store_true", help="try a range of weights and print recall for each")
    args = parser.parse_args()
    cutoffs = sorted(args.k or [1, 3, 5, 10])

    labels = [row for row in read_jsonl(LABELS) if row.get("relevantChunkIds")]
    if not labels:
        raise SystemExit(
            f"No labeled queries in {LABELS.relative_to(ROOT)}.\n"
            "Label them first: python3 labeler/server.py, then open http://127.0.0.1:8765/retrieval"
        )

    # Rank every chunk, not just the top cut-off. Otherwise "not found" is ambiguous between
    # "the ranking buried it" and "chunking destroyed it", and those need opposite fixes.
    total_chunks = len(json.loads(
        (ROOT / "datasets" / "retrieval" / "chunks.json").read_text(encoding="utf-8")
    ))
    if args.sweep:
        print(f"{'weight':>7} {'r@1':>6} {'r@3':>6} {'r@5':>6} {'r@10':>6} {'att@5':>6}")
        for weight in [0.0, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 1.0]:
            ranked = rank_all([row["query"] for row in labels], total_chunks, weight)
            row = {}
            for k in [1, 3, 5, 10]:
                recalls, attainable = [], []
                for label in labels:
                    relevant = set(label["relevantChunkIds"])
                    returned = [h["chunkID"] for h in ranked.get(label["query"], [])][:k]
                    found = len(relevant & set(returned))
                    recalls.append(found / len(relevant))
                    attainable.append(found / min(k, len(relevant)))
                row[k] = statistics.mean(recalls)
                if k == 5:
                    row["att5"] = statistics.mean(attainable)
            print(f"{weight:>7.1f} {row[1]:>6.3f} {row[3]:>6.3f} {row[5]:>6.3f} {row[10]:>6.3f} {row['att5']:>6.3f}")
        return

    ranked = rank_all([row["query"] for row in labels], total_chunks, args.weight)

    per_query = []
    for row in labels:
        relevant = set(row["relevantChunkIds"])
        hits = ranked.get(row["query"], [])
        returned = [hit["chunkID"] for hit in hits]
        entry = {"query": row["query"], "relevant": len(relevant), "returned": returned[:5]}
        # Worst rank among the relevant chunks: how deep the ranking would have to go to
        # surface all of them. A chunk missing from this list entirely was never retrievable.
        found_ranks = [i + 1 for i, cid in enumerate(returned) if cid in relevant]
        entry["worstRelevantRank"] = max(found_ranks) if len(found_ranks) == len(relevant) else None
        entry["missingFromCorpus"] = sorted(relevant - set(returned))
        for k in cutoffs:
            found = relevant & set(returned[:k])
            # Recall, not precision: the question is whether the proof was reachable at all.
            entry[f"recall@{k}"] = round(len(found) / len(relevant), 3)
            # A query with 7 relevant chunks can never score above 5/7 at k=5, so raw recall
            # punishes broad requirements for being broad. The attainable figure divides by
            # what k could hold, and is the one to read when they disagree.
            entry[f"attainable@{k}"] = round(len(found) / min(k, len(relevant)), 3)
            entry[f"ceiling@{k}"] = round(min(k, len(relevant)) / len(relevant), 3)
        # Where the first correct chunk landed. A 1 means the top result was already right.
        entry["firstRelevantRank"] = next(
            (i + 1 for i, cid in enumerate(returned) if cid in relevant), None
        )
        per_query.append(entry)

    summary = {}
    for k in cutoffs:
        values = [q[f"recall@{k}"] for q in per_query]
        attainable = [q[f"attainable@{k}"] for q in per_query]
        ceilings = [q[f"ceiling@{k}"] for q in per_query]
        summary[f"recall@{k}"] = round(statistics.mean(values), 3)
        summary[f"attainable@{k}"] = round(statistics.mean(attainable), 3)
        summary[f"ceiling@{k}"] = round(statistics.mean(ceilings), 3)
        summary[f"queriesWithNothingFound@{k}"] = sum(1 for v in values if v == 0)

    ranks = [q["firstRelevantRank"] for q in per_query if q["firstRelevantRank"]]
    summary["medianFirstRelevantRank"] = statistics.median(ranks) if ranks else None
    # Distinguishes a ranking problem from a chunking problem: a labeled chunk that never
    # appears at any rank was not ranked badly, it was made unreachable upstream.
    summary["queriesWithNoRelevantAnywhere"] = sum(
        1 for q in per_query if q["firstRelevantRank"] is None
    )
    summary["labeledChunksNeverRetrieved"] = sum(len(q["missingFromCorpus"]) for q in per_query)
    summary["totalChunksSearched"] = total_chunks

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
    lines += ["", "`recall@k` divides by every relevant chunk, so a query with more than k of them "
              "cannot reach 1.0. `attainable@k` divides by what k could hold instead. Read them "
              "together: a gap between the two is breadth, not failure.", ""]
    lines += ["", "## Per query", "", "| query | relevant | " +
              " | ".join(f"r@{k}" for k in cutoffs) + " | " +
              " | ".join(f"att@{k}" for k in cutoffs) + " | first hit | all found by |",
              "|---|---|" + "---|" * (2 * len(cutoffs) + 2)]
    for q in per_query:
        cells = " | ".join(str(q[f"recall@{k}"]) for k in cutoffs)
        cells += " | " + " | ".join(str(q[f"attainable@{k}"]) for k in cutoffs)
        worst = q["worstRelevantRank"] or "never"
        lines.append(
            f"| {q['query']} | {q['relevant']} | {cells} | "
            f"{q['firstRelevantRank'] or 'not found'} | {worst} |"
        )
    unreachable = [q for q in per_query if q["missingFromCorpus"]]
    if unreachable:
        lines += ["", "### Labeled chunks that never came back at any rank", "",
                  "These are not ranking failures. A chunk that cannot be retrieved at rank 73 "
                  "out of 73 was made unreachable before ranking, by chunking or by embedding.", ""]
        for q in unreachable:
            lines.append(f"- `{q['query']}`: {', '.join(q['missingFromCorpus'])}")
    text = "\n".join(lines) + "\n"
    base.with_suffix(".md").write_text(text)
    print(f"wrote {base.with_suffix('.md').relative_to(ROOT)}\n")
    print(text)


if __name__ == "__main__":
    main()
