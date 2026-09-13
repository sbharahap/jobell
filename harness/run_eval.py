#!/usr/bin/env python3
"""Eval harness for Set A (screenshots) and Set D (full text).

Runs the real on-device model. Every model call goes through the `jobfit-eval` Swift binary,
which uses the same JobFitKit code the app uses, so these numbers describe the model that
actually ships rather than a stand-in (brief 2.2).

Python does the parts Python is good at: reading labels, comparing, and computing metrics.

    python3 harness/run_eval.py --set both
    python3 harness/run_eval.py --set D --limit 15
"""
import argparse
import json
import re
import statistics
import subprocess
import sys
import tempfile
import unicodedata
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCHEMA = json.loads((ROOT / "schema" / "fields.json").read_text())
BINARY = ROOT / ".build" / "debug" / "jobfit-eval"
REPORTS = ROOT / "reports"

# The labeling form collects every one of these, but a field may be marked `scored: false` in
# the schema when it is wanted in the UI yet does not belong in the metrics. remoteScope is the
# one such field: it overlaps eligibility, which decides the outcome on its own.
SCORED_FIELDS = [f["key"] for f in SCHEMA["labelFields"] if f.get("scored", True)]
UNSCORED_FIELDS = [f for f in SCHEMA["labelFields"] if not f.get("scored", True)]
FIELD_TYPES = {f["key"]: f["type"] for f in SCHEMA["labelFields"]}


def read_jsonl(path):
    if not path.exists():
        return []
    # split on "\n" only: str.splitlines() also breaks on U+2028/U+2029, which are legal
    # unescaped inside JSON strings and appear in scraped posting text.
    return [json.loads(line) for line in path.read_text(encoding="utf-8").split("\n") if line.strip()]


def normalize(value):
    """Comparison form for free-text fields. Case, accents, and punctuation are noise here;
    OCR routinely changes them and none of them change what the posting said."""
    if value is None:
        return None
    text = unicodedata.normalize("NFKD", str(value)).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", " ", text.lower()).strip()


# --- running the model -------------------------------------------------------------------

IMAGE_SUFFIXES = {".png", ".jpg", ".jpeg", ".heic", ".webp"}


def run_item(label, corpus_by_id):
    """Invoke the Swift binary for one labeled item and return its parsed output.

    The input path is chosen from the label's own `asset`, so the fixture set, the screenshot
    set, and the feed set all flow through one code path."""
    item_id = label["item_id"]
    # One posting can span several screenshots, so assets is a list. A single `asset` string
    # is still accepted for the text fixtures.
    assets = label.get("assets") or ([label["asset"]] if label.get("asset") else [])
    suffix = Path(assets[0]).suffix.lower() if assets else ""

    if suffix in IMAGE_SUFFIXES:
        proc = subprocess.run(
            [str(BINARY), "--image", *[str(ROOT / a) for a in assets], "--id", item_id],
            capture_output=True, text=True)
    elif suffix == ".txt":
        proc = subprocess.run([str(BINARY), "--text", str(ROOT / assets[0]), "--id", item_id],
                              capture_output=True, text=True)
    else:
        row = corpus_by_id.get(item_id)
        if row is None:
            return {"itemID": item_id, "ok": False, "error": "not in corpus"}
        with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False, encoding="utf-8") as f:
            f.write(row["text"])
            temp = f.name
        proc = subprocess.run([str(BINARY), "--text", temp, "--id", item_id],
                              capture_output=True, text=True)
        Path(temp).unlink(missing_ok=True)

    out = (proc.stdout or "").strip()
    if not out:
        return {"itemID": item_id, "ok": False, "error": (proc.stderr or "no output").strip()[:300]}
    try:
        return json.loads(out.split("\n")[-1])
    except json.JSONDecodeError:
        return {"itemID": item_id, "ok": False, "error": f"unparseable output: {out[:200]}"}


# --- comparison --------------------------------------------------------------------------

def predicted_value(extraction, field):
    if FIELD_TYPES.get(field) == "list":
        return extraction.get(field) or []
    return extraction.get(field)


# Agreed with the labeler, 2026-09-13, and stated in every report. Neither changes a label: both
# remove disagreements that are about how a value is written rather than what the posting says.
# "-" was the labeler's way of writing "not stated" in 5 company fields, and country was labeled
# "US" in 11 postings where the model writes "United States".
ABSENT_PLACEHOLDERS = {"-", "—", "n/a", "none"}
COUNTRY_ALIASES = {
    "us": "united states", "usa": "united states", "u s": "united states", "u s a": "united states",
    "united states of america": "united states",
    "uk": "united kingdom", "u k": "united kingdom", "great britain": "united kingdom",
    "uae": "united arab emirates",
}
EQUATING_NOTE = ('Scoring equates a label of "-" with "not stated", and country codes such as '
                 '"US" with the country\'s name. Labels themselves are unchanged.')


def equate(field, value):
    if isinstance(value, str) and value.strip().lower() in ABSENT_PLACEHOLDERS:
        return None
    if field == "country" and isinstance(value, str):
        key = normalize(value)
        return COUNTRY_ALIASES.get(key, value)
    return value


def field_matches(field, truth, predicted):
    ftype = FIELD_TYPES[field]

    if ftype == "list":
        # An exact list match is unreasonably strict for a free-text skill list, so this is
        # scored as set F1 and reported separately from the exact-match fields.
        return None

    truth = equate(field, truth)
    predicted = equate(field, predicted)
    truth_absent = truth is None or truth == ""
    pred_absent = predicted is None or predicted == "" or predicted == "unspecified"
    if truth_absent or pred_absent:
        # An empty label means "the posting does not state this", which is a real answer
        # to get right (brief 15).
        return truth_absent and pred_absent

    if ftype == "int":
        return int(truth) == int(predicted)
    if ftype == "enum":
        return str(truth) == str(predicted)
    return normalize(truth) == normalize(predicted)


def list_f1(truth, predicted):
    truth_set = {normalize(v) for v in (truth or [])}
    pred_set = {normalize(v) for v in (predicted or [])}
    if not truth_set and not pred_set:
        return 1.0
    if not truth_set or not pred_set:
        return 0.0
    overlap = len(truth_set & pred_set)
    if overlap == 0:
        return 0.0
    precision = overlap / len(pred_set)
    recall = overlap / len(truth_set)
    return 2 * precision * recall / (precision + recall)


# --- requirement text as the answer key --------------------------------------------------
#
# Set A's skill labels are the posting's own requirement bullets, pasted in, rather than skill
# names. That is a legitimate answer key - the app is meant to read those bullets itself, and a
# label naming "Python" adds nothing the bullet did not already say - but set F1 cannot use it,
# because no extracted name ever equals a sentence fragment. These metrics read it as text:
#
#   section precision  of what the model filed as required (or preferred), the share found inside
#                      the text the labeler marked as required (or preferred)
#   bullet recall      of the labeled bullets, the share that at least one extracted item came from
#
# Matching mirrors RequirementGrounding in Swift: stemmed tokens, allowed a few words of slack.

HEADER_WORDS = re.compile(
    r"^(requirements?|qualifications?|required( qualifications| skills)?|preferred( qualifications)?|"
    r"nice to haves?|basic qualifications|minimum qualifications|what (you'll|you will|we're looking for|you bring)"
    r".*|who you are.*|skills|technical skills|the must haves|bonus( points)?)$", re.I)
SLACK = 4


def stem(word):
    if len(word) > 4:
        for suffix in ("ing", "ed", "es", "s"):
            if word.endswith(suffix) and len(word) - len(suffix) >= 3:
                word = word[: -len(suffix)]
                if len(word) >= 2 and word[-1] == word[-2] and word[-1] not in "lsz":
                    word = word[:-1]
                break
    if len(word) > 4 and word.endswith("e"):
        word = word[:-1]
    return word


def tokens(text):
    return [stem(t) for t in normalize(text).split()] if text else []


def occurs(needle_text, haystack_tokens):
    needle = tokens(needle_text)
    if not needle or len(needle) > len(haystack_tokens) + SLACK:
        return False
    if len(needle) == 1:
        return needle[0] in haystack_tokens
    window = len(needle) + SLACK
    wanted = set(needle)
    if window >= len(haystack_tokens):
        return wanted <= set(haystack_tokens)
    return any(wanted <= set(haystack_tokens[i:i + window])
               for i in range(len(haystack_tokens) - window + 1))


def label_text(entries):
    # The labeler split the pasted text at commas; joining at commas restores it.
    return ", ".join(entries or [])


def bullets(text):
    parts = re.split(r"\s*(?:•|\*|\n|(?<!\d)\d{1,2}[.)]\s)\s*", text)
    return [b.strip(" ,.;:-") for b in parts
            if b.strip(" ,.;:-") and not HEADER_WORDS.match(normalize(b.strip(" ,.;:-")))]


def looks_like_requirement_text(rows):
    entries = [e for r in rows for k in ("requiredSkills", "preferredSkills")
               for e in (r["label"]["fields"].get(k) or [])]
    return bool(entries) and sum(len(e.split()) > 5 for e in entries) / len(entries) > 0.2


def section_precision(label_entries, predicted):
    if not predicted:
        return None
    hay = tokens(label_text(label_entries))
    return sum(occurs(item, hay) for item in predicted) / len(predicted)


def bullet_recall(label_entries, predicted):
    units = bullets(label_text(label_entries))
    if not units:
        return None
    return sum(any(occurs(item, tokens(u)) for item in predicted) for u in units) / len(units)


# --- metrics -----------------------------------------------------------------------------

def percentile(values, p):
    if not values:
        return None
    ordered = sorted(values)
    index = min(len(ordered) - 1, int(round((p / 100) * (len(ordered) - 1))))
    return ordered[index]


def build_report(rows, set_name):
    scored = [r for r in rows if r["result"].get("ok")]
    # Postings in a language the model cannot read are reported apart from genuine failures.
    # They are not the pipeline going wrong, they are a stated limit of the model, and folding
    # them into the failure count would hide how much of a real corpus falls outside it.
    outOfScope = [r for r in rows if not r["result"].get("ok")
                  and any(phrase in (r["result"].get("error") or "")
                          for phrase in ("does not read that language", "not one of the model's languages"))]
    failures = [r for r in rows if not r["result"].get("ok") and r not in outOfScope]

    per_field = {}
    for field in SCORED_FIELDS:
        if FIELD_TYPES[field] == "list":
            scores = [
                list_f1(r["label"]["fields"].get(field), predicted_value(r["result"]["extraction"], field))
                for r in scored
            ]
            per_field[field] = {
                "metric": "set F1",
                "score": round(statistics.mean(scores), 3) if scores else None,
                "n": len(scores),
            }
            continue
        hits = 0
        for r in scored:
            match = field_matches(field, r["label"]["fields"].get(field),
                                  predicted_value(r["result"]["extraction"], field))
            hits += 1 if match else 0
        per_field[field] = {
            "metric": "exact match",
            "score": round(hits / len(scored), 3) if scored else None,
            "n": len(scored),
        }

    # Required and preferred are scored apart because brief 6 computes the fit tier from the
    # required list alone, so moving one skill across that line changes the tier. Scoring the
    # union as well separates the two ways this can go wrong: missing a skill entirely, versus
    # finding it and filing it on the wrong side.
    def union(row, key):
        label_or_pred = row["label"]["fields"] if key == "label" else row["result"]["extraction"]
        return (label_or_pred.get("requiredSkills") or []) + (label_or_pred.get("preferredSkills") or [])

    union_scores = [list_f1(union(r, "label"), union(r, "pred")) for r in scored]
    per_field["allSkills"] = {
        "metric": "set F1, required and preferred combined",
        "score": round(statistics.mean(union_scores), 3) if union_scores else None,
        "n": len(union_scores),
    }

    def mean_of(values):
        values = [v for v in values if v is not None]
        return (round(statistics.mean(values), 3) if values else None), len(values)

    requirement_text_labels = looks_like_requirement_text(scored)
    if requirement_text_labels:
        extraction = lambda r: r["result"]["extraction"]
        label = lambda r: r["label"]["fields"]
        for key, name in (("requiredSkills", "required"), ("preferredSkills", "preferred")):
            score, n = mean_of(section_precision(label(r).get(key), extraction(r).get(key) or [])
                               for r in scored)
            per_field[f"{name} section precision"] = {
                "metric": f"share of extracted {name} items found in the labeled {name} text",
                "score": score, "n": n}
        score, n = mean_of(section_precision(union(r, "label"), union(r, "pred")) for r in scored)
        per_field["any section precision"] = {
            "metric": "share of extracted items found anywhere in the labeled requirement text",
            "score": score, "n": n}
        score, n = mean_of(bullet_recall(union(r, "label"), union(r, "pred")) for r in scored)
        per_field["bullet recall"] = {
            "metric": "share of labeled requirement bullets that an extracted item came from",
            "score": score, "n": n}

        # p15's points, scored the same way so the two can be read side by side. Absent from
        # runs before p15, where every row below would be None.
        points = lambda r, key: extraction(r).get(key) or []
        if any(points(r, "requiredPoints") or points(r, "preferredPoints") for r in scored):
            for key, lkey, name in (("requiredPoints", "requiredSkills", "required"),
                                    ("preferredPoints", "preferredSkills", "preferred")):
                score, n = mean_of(section_precision(label(r).get(lkey), points(r, key)) for r in scored)
                per_field[f"points: {name} section precision"] = {
                    "metric": f"share of {name} points found in the labeled {name} text",
                    "score": score, "n": n}
            all_points = lambda r: points(r, "requiredPoints") + points(r, "preferredPoints")
            score, n = mean_of(bullet_recall(union(r, "label"), all_points(r)) for r in scored)
            per_field["points: bullet recall"] = {
                "metric": "share of labeled requirement bullets that a point came from",
                "score": score, "n": n}
            score, n = mean_of(bullet_recall(union(r, "label"), all_points(r) + union(r, "pred"))
                               for r in scored)
            per_field["names + points: bullet recall"] = {
                "metric": "share of labeled bullets caught by a name or a point",
                "score": score, "n": n}

    # Eligibility, reported on its own and split by the deceptive cases (brief 7.1, 7.2).
    def eligibility_stats(subset):
        if not subset:
            return {"n": 0, "accuracy": None}
        hits = sum(
            1 for r in subset
            if r["label"]["fields"].get("eligibility") == r["result"]["extraction"]["eligibility"]
        )
        return {"n": len(subset), "accuracy": round(hits / len(subset), 3)}

    deceptive = [r for r in scored if r["label"].get("deceptive")]
    straightforward = [r for r in scored if not r["label"].get("deceptive")]

    # The metric that matters most: never miss a posting that requires foreign work
    # authorization (brief 7.2 asks for recall near 1.0).
    needs_auth = [r for r in scored if r["label"]["fields"].get("eligibility") == "needsWorkAuthorization"]
    caught = sum(1 for r in needs_auth if r["result"]["extraction"]["eligibility"] == "needsWorkAuthorization")

    confusion = {}
    for r in scored:
        key = f"{r['label']['fields'].get('eligibility')} -> {r['result']['extraction']['eligibility']}"
        confusion[key] = confusion.get(key, 0) + 1

    # Calibration: a field marked confirmed must be more often right than one marked unclear
    # (brief 7.2 asks for monotonicity, not a specific number).
    calibration = {}
    for r in scored:
        extraction = r["result"]["extraction"]
        for field in SCORED_FIELDS:
            if FIELD_TYPES[field] == "list":
                continue
            confidence = extraction.get("confidenceByField", {}).get(field)
            if confidence is None:
                continue
            match = field_matches(field, r["label"]["fields"].get(field), predicted_value(extraction, field))
            bucket = calibration.setdefault(confidence, {"n": 0, "correct": 0})
            bucket["n"] += 1
            bucket["correct"] += 1 if match else 0
    for bucket in calibration.values():
        bucket["accuracy"] = round(bucket["correct"] / bucket["n"], 3) if bucket["n"] else None

    downgrades = [r for r in scored if r["result"]["extraction"].get("eligibilityDowngrade")]
    guardrail_failures = [
        r for r in failures
        if "safety system declined" in (r["result"].get("error") or "")
        or "guardrailRefused" in (r["result"].get("error") or "")
    ]
    retries = sum((r["result"].get("timings") or {}).get("guardrailRetries", 0) for r in scored)

    latency = {}
    # pointsMS is p15's fourth call. Left out, the report showed an unchanged total while every
    # posting was taking three seconds longer.
    stages = ["identityMS", "eligibilityMS", "requirementsMS", "pointsMS"]
    for stage in stages:
        values = [(r["result"].get("timings") or {}).get(stage) for r in scored]
        values = [v for v in values if v is not None]
        latency[stage] = {"p50": percentile(values, 50), "p95": percentile(values, 95)}
    # totalMS is a computed property on the Swift side and so is not encoded; sum it here.
    totals = [sum((r["result"].get("timings") or {}).get(s) or 0 for s in stages) for r in scored]
    totals = [t for t in totals if t]
    latency["totalMS"] = {"p50": percentile(totals, 50), "p95": percentile(totals, 95)}
    ocr_values = [r["result"].get("ocrMS") for r in scored if r["result"].get("ocrMS")]
    if ocr_values:
        latency["ocrMS"] = {"p50": percentile(ocr_values, 50), "p95": percentile(ocr_values, 95)}

    return {
        "set": set_name,
        "generatedAt": datetime.now(timezone.utc).isoformat(),
        "promptVersion": next((r["result"].get("promptVersion") for r in scored), None),
        "counts": {
            "labeled": len(rows),
            "scored": len(scored),
            "outOfScopeLanguage": len(outOfScope),
            "failed": len(failures),
            "guardrailRefused": len(guardrail_failures),
            "guardrailRetriesRecovered": retries,
        },
        "extractionPerField": per_field,
        "skillLabelNote": ("Skill labels in this set are requirement text, not skill names, so the three "
                           "set F1 rows cannot be read: no extracted name can equal a sentence fragment. "
                           "The section precision and bullet recall rows read the same labels as text "
                           "and are the ones to use.") if requirement_text_labels else None,
        "unscoredFields": {f["key"]: f.get("note", "") for f in UNSCORED_FIELDS},
        "extractedNotLabeled": {k: v for k, v in SCHEMA.get("extractedNotLabeled", {}).items()
                                if not k.startswith("_")},
        "eligibility": {
            "overall": eligibility_stats(scored),
            "deceptiveCases": eligibility_stats(deceptive),
            "straightforwardCases": eligibility_stats(straightforward),
            "needsWorkAuthorizationRecall": {
                "n": len(needs_auth),
                "recall": round(caught / len(needs_auth), 3) if needs_auth else None,
            },
            "confusion": dict(sorted(confusion.items())),
        },
        "confidenceCalibration": calibration,
        "validatorDowngradeRate": {
            "n": len(scored),
            "downgraded": len(downgrades),
            "rate": round(len(downgrades) / len(scored), 3) if scored else None,
            "examples": [r["result"]["extraction"]["eligibilityDowngrade"] for r in downgrades[:5]],
        },
        "latencyMS": latency,
        "failures": [{"itemID": r["result"].get("itemID"), "error": r["result"].get("error")} for r in failures],
        "outOfScope": [{"itemID": r["result"].get("itemID"), "error": r["result"].get("error")} for r in outOfScope],
    }


def render_markdown(report):
    lines = [
        f"# Eval report - Set {report['set']}",
        "",
        f"- generated: {report['generatedAt']}",
        f"- prompt version: `{report['promptVersion']}`",
        f"- labeled items: {report['counts']['labeled']}, scored: {report['counts']['scored']}, "
        f"out of scope by language: {report['counts']['outOfScopeLanguage']}, "
        f"failed: {report['counts']['failed']}",
        f"- guardrail refusals: {report['counts']['guardrailRefused']}, "
        f"retries that recovered: {report['counts']['guardrailRetriesRecovered']}",
        "",
        "## Eligibility",
        "",
        "| slice | n | accuracy |",
        "|---|---|---|",
    ]
    e = report["eligibility"]
    for name, key in [("overall", "overall"), ("deceptive", "deceptiveCases"),
                      ("straightforward", "straightforwardCases")]:
        lines.append(f"| {name} | {e[key]['n']} | {e[key]['accuracy']} |")
    recall = e["needsWorkAuthorizationRecall"]
    lines += [
        f"| needsWorkAuthorization recall | {recall['n']} | {recall['recall']} |",
        "",
        "Confusion (label -> predicted):",
        "",
    ]
    lines += [f"- `{k}`: {v}" for k, v in e["confusion"].items()] or ["- none"]

    lines += ["", "## Extraction accuracy per field", "", "| field | metric | score | n |", "|---|---|---|---|"]
    for field, stats in report["extractionPerField"].items():
        lines.append(f"| {field} | {stats['metric']} | {stats['score']} | {stats['n']} |")
    if report.get("skillLabelNote"):
        lines += ["", report["skillLabelNote"]]
    for field, note in report.get("unscoredFields", {}).items():
        lines += ["", f"`{field}` is labeled but not scored. {note}"]
    extracted = report.get("extractedNotLabeled", {})
    if extracted:
        lines += ["", "### Extracted but not labeled", "",
                  "These are produced by the model and checked in code rather than against a "
                  "hand label. Listed so their absence from the table above is stated, not silent.", ""]
        lines += [f"- **{k}**: {v}" for k, v in extracted.items()]

    lines += ["", EQUATING_NOTE]
    lines += ["", "If `allSkills` scores well above `requiredSkills`, the model is finding the "
              "right skills but splitting required from preferred wrongly, which changes the fit "
              "tier (brief 6). If both are low, it is missing skills outright.", ""]

    lines += ["", "## Confidence calibration", "",
              "Higher confidence should mean higher accuracy.", "",
              "| confidence | n | accuracy |", "|---|---|---|"]
    for name in ["confirmed", "likely", "unclear", "notFound"]:
        bucket = report["confidenceCalibration"].get(name)
        if bucket:
            lines.append(f"| {name} | {bucket['n']} | {bucket['accuracy']} |")

    d = report["validatorDowngradeRate"]
    lines += ["", "## Validator downgrades", "",
              f"{d['downgraded']} of {d['n']} claims failed their evidence check (rate {d['rate']})."]
    lines += [f"- `{x}`" for x in d["examples"]]

    lines += ["", "## Latency (ms)", "", "| stage | p50 | p95 |", "|---|---|---|"]
    for stage, value in report["latencyMS"].items():
        lines.append(f"| {stage} | {value['p50']} | {value['p95']} |")

    if report.get("outOfScope"):
        lines += ["", "## Outside the model's languages", "",
                  "Labeled, but the on-device model does not read the language they are written "
                  "in, so it refuses them outright. Not counted as failures and not scored above. "
                  "They stay in the set: they are evidence of how much of a real corpus falls "
                  "outside v1, and they become usable if the supported languages ever widen.", ""]
        lines += [f"- `{f['itemID']}`" for f in report["outOfScope"]]

    if report["failures"]:
        lines += ["", "## Failures", ""]
        lines += [f"- `{f['itemID']}`: {f['error']}" for f in report["failures"]]

    return "\n".join(lines) + "\n"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--set", choices=["A", "D", "F", "FS", "both"], default="both",
        help="F and FS are the checked-in fixture sets: the same six postings as pasted text "
             "and as screenshots. They self-test this harness, guard against regressions when "
             "a prompt changes, and isolate how much accuracy the OCR path costs.",
    )
    parser.add_argument("--limit", type=int, help="score only the first N labeled items")
    parser.add_argument(
        "--rescore", metavar="ITEMS_JSONL",
        help="score a saved *-items.jsonl against the current labels without running the model")
    args = parser.parse_args()

    if not BINARY.exists():
        sys.exit(f"{BINARY} not found. Build it first:\n"
                 f"  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build")

    corpus = {r["id"]: r for r in read_jsonl(ROOT / "datasets" / "setD" / "corpus.jsonl")}
    sets = ["A", "D"] if args.set == "both" else [args.set]
    label_paths = {
        "A": ROOT / "datasets" / "setA" / "labels.jsonl",
        "D": ROOT / "datasets" / "setD" / "labels.jsonl",
        "F": ROOT / "Fixtures" / "labels.jsonl",
        "FS": ROOT / "Fixtures" / "labels-screenshots.jsonl",
    }
    REPORTS.mkdir(exist_ok=True)
    stamp = datetime.now().strftime("%Y-%m-%d-%H%M")

    for set_name in sets:
        labels = read_jsonl(label_paths[set_name])
        if args.limit:
            labels = labels[: args.limit]
        if not labels:
            print(f"Set {set_name}: nothing labeled yet, skipping.")
            continue

        # Each item's raw output is written as it completes. The report alone keeps only
        # aggregates, so a 15-minute run on 50 postings used to leave nothing to diagnose a
        # strange score with, and a crash part-way lost everything before it. With this file a
        # run can also be rescored after a metric changes, without calling the model again.
        items_path = REPORTS / f"eval-{stamp}-set{set_name}-items.jsonl"
        rows = []
        if args.rescore:
            rows = read_jsonl(Path(args.rescore))
            wanted = {label["item_id"] for label in labels}
            by_id = {label["item_id"]: label for label in labels}
            # The label comes from the current labels file, so corrected labels are picked up.
            rows = [{"label": by_id[r["label"]["item_id"]], "result": r["result"]}
                    for r in rows if r["label"]["item_id"] in wanted]
        else:
            with items_path.open("w", encoding="utf-8") as sink:
                for i, label in enumerate(labels, 1):
                    print(f"Set {set_name} [{i}/{len(labels)}] {label['item_id']}", flush=True)
                    row = {"label": label, "result": run_item(label, corpus)}
                    rows.append(row)
                    sink.write(json.dumps(row, ensure_ascii=False) + "\n")
                    sink.flush()

        report = build_report(rows, set_name)
        version = report["promptVersion"] or "unknown"
        base = REPORTS / f"eval-{stamp}-set{set_name}-{version}"
        base.with_suffix(".json").write_text(json.dumps(report, indent=2) + "\n")
        base.with_suffix(".md").write_text(render_markdown(report))
        print(f"\nwrote {base.with_suffix('.md').relative_to(ROOT)}\n")
        print(render_markdown(report))


if __name__ == "__main__":
    main()
