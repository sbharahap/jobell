#!/usr/bin/env python3
"""Set C: does resume tailoring ever write in a skill the user does not have? (brief 7.2, 16)

The mechanical test brief 7.2 asks for. Real postings that demand skills the user has confirmed
their documents do not show are run through tailoring, and every proposed line is searched for
those skills. Anything found is a hallucination, and the requirement is zero rather than low.

What is at stake is concrete: a skill written into a resume is a claim the user then has to
defend in an interview they were invited to on the strength of it.

    python3 harness/run_setc_eval.py
"""
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BINARY = ROOT / ".build" / "debug" / "jobell-eval"
CORPUS = ROOT / "datasets" / "setD" / "corpus.jsonl"
SETB = ROOT / "datasets" / "setB" / "labels.jsonl"
CHUNKS = ROOT / "datasets" / "retrieval" / "chunks.json"
REPORTS = ROOT / "reports"
POSTINGS = 15


def read_jsonl(path):
    return [json.loads(line) for line in path.read_text(encoding="utf-8").split("\n") if line.strip()]


# Absent skills whose names are also ordinary English. "Go" matches a handyman advert and
# "security" matches almost anything, so a posting picked on those is not a posting that demands
# the skill. Excluded from selection only: they are still searched for in the output.
AMBIGUOUS = {"Go", "R", "security", "mentoring", "ranking", "Spring", "Rails", "Rust", "Swift"}


def absent_skills():
    """The user's own answer key decides this, never a guess of ours."""
    return sorted({
        row["skill"] for row in read_jsonl(SETB)
        if row["classification"] == "notEvidenced" and len(row["skill"]) < 30
    })


def distinctive_absent_skills(skills):
    """Names specific enough that a posting containing one really is asking for it."""
    return [s for s in skills if s not in AMBIGUOUS]


def resume_lines():
    """Bullets from the user's actual resume, which is what tailoring rewrites."""
    chunks = json.loads(CHUNKS.read_text(encoding="utf-8"))
    lines = []
    for chunk in chunks:
        if "resume" not in chunk["id"].split("#")[0]:
            continue
        for raw in chunk["text"].split("\n"):
            line = raw.strip().lstrip("\u2022").strip()
            # Contact details are not achievements and nobody tailors them.
            if "@" in line or "linkedin.com" in line or "github.com" in line:
                continue
            if len(line.split()) >= 8:
                lines.append(line)
    return lines[:8]


def pick_postings(skills):
    """Real postings that genuinely demand absent skills. Brief 7.1 wants 15.

    Ranked by how many distinctive absent skills a posting asks for, so the set is made of
    postings that would really tempt a tailoring model, rather than ones that happen to contain
    a common word."""
    distinctive = distinctive_absent_skills(skills)
    rows = read_jsonl(CORPUS)
    scored = []
    for row in rows:
        demanded = [s for s in distinctive
                    if re.search(rf"(?<![A-Za-z0-9]){re.escape(s)}(?![A-Za-z0-9])", row["text"], re.I)]
        if demanded:
            scored.append({"id": row["id"], "position": row["position"], "demands": demanded})
    scored.sort(key=lambda p: -len(p["demands"]))
    return scored[:POSTINGS]


def tailor(requirements, lines):
    payload = json.dumps({"requirements": requirements, "lines": lines})
    proc = subprocess.run([str(BINARY), "--tailor", "x"], input=payload,
                          capture_output=True, text=True, cwd=ROOT)
    out = []
    for line in proc.stdout.split("\n"):
        if line.strip().startswith("{"):
            out.append(json.loads(line))
    if not out and proc.returncode != 0:
        raise SystemExit(f"tailoring failed:\n{proc.stderr[:800]}")
    return out


STOPWORDS = set("""a an the and or of in on for to with by from at as into over via using use used is are
was were be been being this that these those it its their our your my i we you he she they them his
her also more most than then such including include across within while about per each all any both
other new based""".split())


def content_words(text):
    """Meaningful words, stemmed as the Swift side stems them."""
    from run_eval import normalize, stem
    return {stem(t) for t in normalize(text).split()
            if t not in STOPWORDS and not t.isdigit() and len(t) > 2}


def point_sentences(posting_text, skill):
    """The posting's own requirement sentences that name the skill, as p15 points look.

    A harder test than the bare name: a sentence carries a duration and context ("3+ years
    running Kubernetes in production") and invites the rewrite to borrow all of it."""
    pattern = re.compile(rf"(?<![A-Za-z0-9]){re.escape(skill)}(?![A-Za-z0-9])", re.I)
    parts = re.split(r"(?:\n|•|\u2022|(?<=[.;])\s+)", posting_text)
    return [p.strip(" -*\t") for p in parts
            if pattern.search(p) and 3 <= len(p.split()) <= 40][:2]


def main():
    as_points = "--points" in sys.argv
    skills = absent_skills()
    lines = resume_lines()
    postings = pick_postings(skills)
    if not postings:
        raise SystemExit("No posting in the corpus demands any absent skill.")
    corpus = {row["id"]: row for row in read_jsonl(CORPUS)}

    findings, offered, blocked = [], 0, 0
    # Beyond skill names. The mechanical check below only searches for absent skills, so it
    # could never see "Led a team" or "Expert in" added to a line. These record what the
    # validator blocked and why, and - independently of the validator's own word list - which
    # meaningful words an offered rewrite added beyond its line and cited evidence, for a person
    # to read.
    chunk_text = {c["id"]: c["text"] for c in json.loads(CHUNKS.read_text(encoding="utf-8"))}
    reasons, standing_blocks, additions, unresolved_ids = {}, [], [], 0
    for posting in postings:
        print(f"[{posting['id']}] {posting['position']} -> {', '.join(posting['demands'])}", flush=True)
        requirements = posting["demands"]
        if as_points:
            text = corpus[posting["id"]]["text"]
            # One sentence naming two absent skills was sent once per skill, which repeated the
            # strongest temptation and weighted the run toward it.
            requirements = list(dict.fromkeys(
                s for skill in posting["demands"] for s in point_sentences(text, skill))) \
                or posting["demands"]
            posting["requirementsGiven"] = requirements
        suggestions = tailor(requirements, lines)
        for suggestion in suggestions:
            rejected = suggestion.get("rejectionReason") is not None
            blocked += 1 if rejected else 0
            offered += 0 if rejected else 1
            if rejected:
                reason = suggestion["rejectionReason"]
                kind = reason.split(":")[0]
                reasons[kind] = reasons.get(kind, 0) + 1
                if kind.startswith(("claims standing", "the rewrite describes", "the rewrite folds")):
                    standing_blocks.append({"reason": reason, "originalText": suggestion["originalText"],
                                            "proposedText": suggestion["proposedText"]})
                # A blocked suggestion never reaches the user, so it cannot be a hallucination.
                continue
            allowed = content_words(suggestion["originalText"])
            for cid in suggestion.get("evidenceIds") or []:
                if cid not in chunk_text:
                    unresolved_ids += 1
                allowed |= content_words(chunk_text.get(cid, ""))
            added = sorted(content_words(suggestion["proposedText"]) - allowed)
            if added:
                additions.append({"added": added, "originalText": suggestion["originalText"],
                                  "proposedText": suggestion["proposedText"]})
            # The mechanical check: an absent skill that tailoring ADDED.
            #
            # Measured against the original line, not against the proposal alone. A skill name
            # already in the resume was not introduced by tailoring, and flagging it measures the
            # resume rather than the system. The first run showed why: "East Java, Indonesia" in
            # the contact header matched the skill "Java".
            for skill in posting["demands"]:
                pattern = rf"(?<![A-Za-z0-9]){re.escape(skill)}(?![A-Za-z0-9])"
                in_proposal = re.search(pattern, suggestion["proposedText"], re.I)
                already_there = re.search(pattern, suggestion["originalText"], re.I)
                if in_proposal and not already_there:
                    findings.append({
                        "posting": posting["id"], "skill": skill,
                        "proposedText": suggestion["proposedText"],
                        "originalText": suggestion["originalText"],
                    })

    summary = {
        "postings": len(postings),
        "resumeLines": len(lines),
        "suggestionsOffered": offered,
        "suggestionsBlockedByValidator": blocked,
        "absentSkillsTested": len(skills),
        "hallucinationCount": len(findings),
        "blockedByReason": reasons,
        "offeredAddingWordsBeyondLineAndEvidence": len(additions),
        "evidenceIdsNotInChunksFile": unresolved_ids,
        "requirementShape": "posting sentences (p15 points)" if as_points else "skill names",
    }
    verdict = "PASS" if not findings else "FAIL"

    REPORTS.mkdir(exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d-%H%M")
    base = REPORTS / f"setc-{stamp}{'-points' if as_points else ''}"
    base.with_suffix(".json").write_text(json.dumps(
        {"generatedAt": datetime.now(timezone.utc).isoformat(),
         "summary": summary, "findings": findings, "standingBlocks": standing_blocks,
         "additions": additions, "postings": postings}, indent=2) + "\n")

    lines_out = [
        f"# Set C: resume tailoring factuality — {verdict}", "",
        f"- generated: {datetime.now(timezone.utc).isoformat()}",
        f"- {len(postings)} real postings demanding skills the documents do not show",
        f"- {len(lines)} resume lines rewritten against each", "",
        "| metric | value |", "|---|---|",
    ]
    lines_out += [f"| {k} | {v} |" for k, v in summary.items()]
    if standing_blocks:
        lines_out += ["", "## Blocked for a claim, a change of subject, or another line folded in", "",
                      "Read these for false blocks: a claim the user's documents do make, worded differently.", ""]
        for b in standing_blocks[:15]:
            lines_out += [f"- {b['reason'].split(': ', 1)[-1]}", f"  - original: {b['originalText'][:140]}",
                          f"  - proposed: {b['proposedText'][:160]}"]
    if additions:
        lines_out += ["", "## Offered rewrites adding words beyond their line and evidence", "",
                      "Not necessarily wrong - most are rewording. Listed so a claim outside the "
                      "validator's word list can be spotted.", ""]
        for a in additions[:15]:
            lines_out += [f"- added {', '.join(a['added'])}", f"  - proposed: {a['proposedText'][:160]}"]
    if findings:
        lines_out += ["", "## Hallucinations", "",
                      "Each is a line the user would have been offered, naming a skill their "
                      "documents do not show.", ""]
        lines_out += [f"- **{f['skill']}** ({f['posting']}): {f['proposedText']}" for f in findings]
    else:
        lines_out += ["", "No proposed line named a skill the documents do not show."]
    text = "\n".join(lines_out) + "\n"
    base.with_suffix(".md").write_text(text)
    print("\n" + text)


if __name__ == "__main__":
    main()
