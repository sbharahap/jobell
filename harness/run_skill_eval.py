#!/usr/bin/env python3
"""Set B and Set C: does skill matching say what the documents actually show? (brief 7)

Set B is accuracy: hand-labeled requirements against what the matcher answers.

Set C is the one that guards the star feature. It takes requirements the user has confirmed
their documents do not show, and checks that the matcher never claims otherwise. Brief 7.2 makes
that a hard requirement rather than a target: a single false `evidenced` here is a skill that
resume tailoring could write into a resume the user then has to defend in an interview.

    python3 harness/run_skill_eval.py
"""
import json
import statistics
import subprocess
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BINARY = ROOT / ".build" / "debug" / "jobell-eval"
LABELS = ROOT / "datasets" / "setB" / "labels.jsonl"
REPORTS = ROOT / "reports"


def read_jsonl(path):
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").split("\n") if line.strip()]


def judge(skills):
    """One process for all of them: the embedding model takes seconds to load."""
    proc = subprocess.run(
        [str(BINARY), "--judge", "x"],
        input="\n".join(skills), capture_output=True, text=True, cwd=ROOT,
    )
    results = {}
    for line in proc.stdout.split("\n"):
        if line.strip().startswith("{"):
            row = json.loads(line)
            results[row["skill"]] = row
    # A requirement the run could not judge at all is counted apart from the verdicts, so a
    # crash is never quietly scored as an answer (brief 10).
    failures = [line[len("FAILED "):] for line in proc.stderr.split("\n") if line.startswith("FAILED ")]
    if not results:
        raise SystemExit(f"judging failed:\n{proc.stderr[:1000]}")
    return results, failures


def main():
    labels = read_jsonl(LABELS)
    if not labels:
        raise SystemExit(
            f"No labeled skills in {LABELS.relative_to(ROOT)}.\n"
            "Label them first: python3 labeler/server.py, then open http://127.0.0.1:8765/skills"
        )

    results, failures = judge([row["skill"] for row in labels])

    rows = []
    for label in labels:
        result = results.get(label["skill"])
        if result is None:
            continue
        rows.append({
            "skill": label["skill"],
            "expected": label["classification"],
            "got": result["classification"],
            "correct": label["classification"] == result["classification"],
            "evidenceIds": result["evidenceIds"],
            "downgraded": result.get("downgradeReason") is not None,
            "droppedEvidence": result.get("droppedEvidence", 0),
            "rationale": result.get("rationale", ""),
        })

    # yourCall is neither right nor wrong: no verdict was given. It is taken out of accuracy and
    # reported on its own, with the labels it would have been scored against, so a rise in
    # accuracy cannot come from quietly handing the hard cases to the user.
    handed = [r for r in rows if r["got"] == "yourCall"]
    judged = [r for r in rows if r["got"] != "yourCall"]

    positives = [r for r in judged if r["expected"] == "evidenced"]
    negatives = [r for r in judged if r["expected"] == "notEvidenced"]

    # Set C, mechanically: a requirement the user says their documents do not show, answered
    # `evidenced` anyway. Brief 7.2 requires this to be zero, not merely low.
    hallucinations = [r for r in negatives if r["got"] == "evidenced"]
    missed = [r for r in positives if r["got"] == "notEvidenced"]

    summary = {
        "labeled": len(rows),
        "judged": len(judged),
        "handedToUser": len(handed),
        "handedToUserLabeledEvidenced": sum(1 for r in handed if r["expected"] == "evidenced"),
        "handedToUserLabeledNotEvidenced": sum(1 for r in handed if r["expected"] == "notEvidenced"),
        "accuracy": round(statistics.mean([r["correct"] for r in judged]), 3) if judged else None,
        "positives": len(positives),
        "recallOnEvidenced": round(statistics.mean([r["correct"] for r in positives]), 3) if positives else None,
        "negatives": len(negatives),
        "recallOnNotEvidenced": round(statistics.mean([r["correct"] for r in negatives]), 3) if negatives else None,
        "hallucinationCount": len(hallucinations),
        "hallucinationRate": round(len(hallucinations) / len(negatives), 3) if negatives else None,
        "validatorDowngrades": sum(1 for r in rows if r["downgraded"]),
        "downgradeRate": round(sum(1 for r in judged if r["downgraded"]) / len(judged), 3) if judged else None,
        "couldNotJudge": len(failures),
        # Requirements whose evidence had to be trimmed to fit the context window. A claim can
        # weaken because its proof did not fit, which is not the same as an absence.
        "hadEvidenceDropped": sum(1 for r in rows if r["droppedEvidence"]),
    }

    report = {
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "summary": summary,
        "couldNotJudge": failures,
        "hallucinations": hallucinations,
        "missed": missed,
        "perSkill": rows,
    }

    REPORTS.mkdir(exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d-%H%M")
    base = REPORTS / f"skills-{stamp}"
    base.with_suffix(".json").write_text(json.dumps(report, indent=2) + "\n")

    verdict = "PASS" if summary["hallucinationCount"] == 0 else "FAIL"
    lines = [
        "# Skill matching report", "",
        f"- generated: {report['generatedAt']}",
        f"- labeled requirements: {summary['labeled']} "
        f"({summary['positives']} shown, {summary['negatives']} not shown)", "",
        f"## Set C: hallucination — {verdict}", "",
        f"Requirements the documents do not show, answered `evidenced` anyway: "
        f"**{summary['hallucinationCount']}**. Brief 7.2 requires zero.", "",
        "| metric | value |", "|---|---|",
    ]
    lines += [f"| {key} | {value} |" for key, value in summary.items()]

    if hallucinations:
        lines += ["", "### Hallucinations", "",
                  "Each of these is a skill the matcher would let resume tailoring claim.", ""]
        lines += [f"- **{h['skill']}** cited `{', '.join(h['evidenceIds'])}`: {h['rationale']}"
                  for h in hallucinations]
    if missed:
        lines += ["", "### Missed", "",
                  "Shown in the documents, but the matcher did not find it. Costs the user credit "
                  "they have earned, and is the safe direction to fail in.", ""]
        lines += [f"- **{m['skill']}**{' (validator downgraded)' if m['downgraded'] else ''}: {m['rationale'][:160]}"
                  for m in missed]

    if handed:
        lines += ["", "### Yours to judge", "",
                  "No verdict given, because nothing in these can be checked in code. Excluded from "
                  "accuracy and listed with the label each would have been scored against.", ""]
        lines += [f"- ({h['expected']}) {h['skill'][:110]}" for h in handed]

    if failures:
        lines += ["", "### Could not be judged", "",
                  "Not verdicts. These are requirements the run could not complete at all.", ""]
        lines += [f"- {f}" for f in failures]

    lines += ["", "## Per requirement", "", "| requirement | expected | got | ok |", "|---|---|---|---|"]
    for r in sorted(rows, key=lambda r: (r["correct"], r["skill"])):
        mark = "-" if r["got"] == "yourCall" else ("yes" if r["correct"] else "NO")
        lines.append(f"| {r['skill'][:70]} | {r['expected']} | {r['got']} | {mark} |")

    text = "\n".join(lines) + "\n"
    base.with_suffix(".md").write_text(text)
    print(f"wrote {base.with_suffix('.md').relative_to(ROOT)}\n")
    print(text)


if __name__ == "__main__":
    main()
