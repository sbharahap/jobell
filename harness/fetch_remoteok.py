#!/usr/bin/env python3
"""Pull raw postings from the public RemoteOK JSON feed into datasets/setD/corpus.jsonl.

Attribution obligation (brief 11): using this feed legally binds us to credit RemoteOK and
link back to the original posting URL directly, with no redirect. `apply_url` is stored
verbatim and the labeler and app must display the attribution.

This tool does no classification. It only fetches raw text for a human to label (brief 15).
"""
import html
import json
import re
import sys
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

FEED = "https://remoteok.com/api"
TAGS = ["", "python", "machine-learning", "data", "engineer", "backend", "ai", "junior"]
OUT = Path(__file__).resolve().parent.parent / "datasets" / "setD" / "corpus.jsonl"
TAG_RE = re.compile(r"<[^>]+>")


MOJIBAKE_RUN = re.compile(r"[\u00c2\u00c3][\u0080-\u00bf]+")


def fix_mojibake(text):
    """RemoteOK sometimes serves UTF-8 that was already decoded as latin-1.
    Repairs each damaged run on its own so a single emoji elsewhere in the string
    cannot abort the fix for the whole field."""
    if not text:
        return text

    def repair(match):
        try:
            return match.group(0).encode("latin-1").decode("utf-8")
        except (UnicodeEncodeError, UnicodeDecodeError):
            return match.group(0)

    # Some entries are doubly encoded ("ÃÂ£"), so repair until the text stops changing.
    for _ in range(3):
        fixed = MOJIBAKE_RUN.sub(repair, text)
        if fixed == text:
            break
        text = fixed
    return text


def strip_html(raw):
    text = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", raw or "", flags=re.S | re.I)
    text = re.sub(r"<(br|/p|/div|/li)[^>]*>", "\n", text, flags=re.I)
    text = TAG_RE.sub(" ", text)
    text = html.unescape(text)
    text = re.sub(r"[ \t]+", " ", text)
    return fix_mojibake(re.sub(r"\n\s*\n\s*\n+", "\n\n", text).strip())


def main(limit=400):
    legal, rows, seen = None, [], set()
    for tag in TAGS:
        url = f"{FEED}?tag={tag}" if tag else FEED
        req = urllib.request.Request(url, headers={"User-Agent": "jobell-eval-corpus/0.1"})
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                payload = json.load(r)
        except Exception as exc:
            print(f"skip tag={tag or '(all)'}: {exc}", file=sys.stderr)
            continue
        if payload and isinstance(payload[0], dict) and payload[0].get("legal"):
            legal = payload[0]["legal"]
        for j in payload:
            if isinstance(j, dict) and j.get("id") and j["id"] not in seen:
                seen.add(j["id"])
                rows.append(j)

    OUT.parent.mkdir(parents=True, exist_ok=True)
    written = 0
    with OUT.open("w", encoding="utf-8") as f:
        for job in rows[:limit]:
            body = strip_html(job.get("description", ""))
            if len(body) < 200:
                continue  # too short to carry a real eligibility signal
            position = fix_mojibake(job.get("position") or "")
            company = fix_mojibake(job.get("company") or "")
            location = fix_mojibake(job.get("location") or "")
            record = {
                "id": f"remoteok-{job['id']}",
                "source": "remoteok",
                "attribution": "Job data from RemoteOK (remoteok.com)",
                "apply_url": job.get("url") or job.get("apply_url"),
                "captured_at": datetime.now(timezone.utc).isoformat(),
                "position": position,
                "company": company,
                "location": location,
                "tags": job.get("tags", []),
                "text": "\n".join(
                    filter(None, [
                        position,
                        company,
                        f"Location: {location}" if location else None,
                        "",
                        body,
                    ])
                ),
            }
            f.write(json.dumps(record, ensure_ascii=False) + "\n")
            written += 1

    print(f"wrote {written} postings to {OUT}")
    if legal:
        print(f"RemoteOK legal notice: {legal}")


if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 400)
