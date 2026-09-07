#!/usr/bin/env python3
"""Local labeling tool for Set A (screenshots) and Set D (full text).

Deliberately dumb (brief 15): it never pre-fills a field from OCR or an LLM. Every label
comes from the user's eyes. An empty field is a valid label meaning "not stated in the
posting", which the harness reads as Confidence.notFound.

Runs on localhost only. Nothing is uploaded anywhere.

    python3 labeler/server.py        # then open http://127.0.0.1:8765
"""
import json
import mimetypes
import re
import shutil
import tempfile
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote, urlparse

ROOT = Path(__file__).resolve().parent.parent
SCHEMA = ROOT / "schema" / "fields.json"
HERE = Path(__file__).resolve().parent
IMAGE_EXT = {".png", ".jpg", ".jpeg", ".heic", ".webp"}

SETB = {
    "candidates": ROOT / "datasets" / "setB" / "candidate-skills.json",
    "labels": ROOT / "datasets" / "setB" / "labels.jsonl",
}

RETRIEVAL = {
    "chunks": ROOT / "datasets" / "retrieval" / "chunks.json",
    "labels": ROOT / "datasets" / "retrieval" / "labels.jsonl",
}

SETS = {
    "A": {
        "kind": "image",
        "screenshots": ROOT / "datasets" / "setA" / "screenshots",
        "labels": ROOT / "datasets" / "setA" / "labels.jsonl",
    },
    "D": {
        "kind": "text",
        "corpus": ROOT / "datasets" / "setD" / "corpus.jsonl",
        "labels": ROOT / "datasets" / "setD" / "labels.jsonl",
    },
}


def read_jsonl(path):
    if not path.exists():
        return []
    out = []
    # split on "\n" only: str.splitlines() also breaks on U+2028/U+2029, which are legal
    # unescaped inside JSON strings and appear in scraped posting text.
    for line in path.read_text(encoding="utf-8").split("\n"):
        line = line.strip()
        if line:
            out.append(json.loads(line))
    return out


def write_jsonl_atomic(path, rows):
    """Rewrite the whole file through a temp file so an interrupted save cannot
    truncate work already done (brief 15: partial progress must survive)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=str(path.parent), suffix=".tmp")
    try:
        with open(fd, "w", encoding="utf-8") as f:
            for row in rows:
                f.write(json.dumps(row, ensure_ascii=False) + "\n")
        shutil.move(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


def natural_key(name):
    """Sorts page2 before page10. Carousel screenshots are named by page order, and plain
    lexicographic sorting would feed the posting to the model out of order."""
    return [int(part) if part.isdigit() else part.lower()
            for part in re.split(r"(\d+)", name)]


def screenshot_groups():
    """One posting can span several screenshots (brief 1, 19).

    A subdirectory is one posting, its images read in natural filename order. A loose image
    file is a posting of one screenshot, so the simple case stays simple."""
    folder = SETS["A"]["screenshots"]
    folder.mkdir(parents=True, exist_ok=True)
    groups = {}
    for entry in sorted(folder.iterdir(), key=lambda p: natural_key(p.name)):
        if entry.is_dir():
            pages = [f for f in sorted(entry.iterdir(), key=lambda p: natural_key(p.name))
                     if f.suffix.lower() in IMAGE_EXT]
            if pages:
                groups[entry.name] = pages
        elif entry.suffix.lower() in IMAGE_EXT:
            groups[entry.name] = [entry]
    return groups


def list_items(set_name):
    cfg = SETS[set_name]
    labeled = {r["item_id"] for r in read_jsonl(cfg["labels"])}
    items = []
    if cfg["kind"] == "image":
        for item_id, pages in screenshot_groups().items():
            items.append({"item_id": item_id, "labeled": item_id in labeled,
                          "pages": len(pages)})
    else:
        for row in read_jsonl(cfg["corpus"]):
            items.append({"item_id": row["id"], "labeled": row["id"] in labeled})
    return items


def load_item(set_name, item_id):
    cfg = SETS[set_name]
    if cfg["kind"] == "image":
        pages = screenshot_groups().get(item_id)
        if not pages:
            return None
        return {
            "item_id": item_id,
            "kind": "image",
            "image_urls": [f"/asset/A/{p.relative_to(cfg['screenshots'])}" for p in pages],
            "source": "screenshot",
            "assets": [str(p.relative_to(ROOT)) for p in pages],
        }
    for row in read_jsonl(cfg["corpus"]):
        if row["id"] == item_id:
            return {
                "item_id": item_id,
                "kind": "text",
                "text": row.get("text", ""),
                "source": row.get("source"),
                "apply_url": row.get("apply_url"),
                "attribution": row.get("attribution"),
                "asset": str(cfg["corpus"].relative_to(ROOT)),
            }
    return None


def save_label(payload):
    set_name = payload["set"]
    cfg = SETS[set_name]
    rows = [r for r in read_jsonl(cfg["labels"]) if r["item_id"] != payload["item_id"]]
    rows.append(
        {
            "item_id": payload["item_id"],
            "set": set_name,
            "source": payload.get("source"),
            "assets": payload.get("assets"),
            "apply_url": payload.get("apply_url"),
            "deceptive": bool(payload.get("deceptive")),
            "notes": payload.get("notes", ""),
            "labeled_at": datetime.now(timezone.utc).isoformat(),
            "fields": payload["fields"],
        }
    )
    rows.sort(key=lambda r: r["item_id"])
    write_jsonl_atomic(cfg["labels"], rows)
    return len(rows)


def load_label(set_name, item_id):
    for row in read_jsonl(SETS[set_name]["labels"]):
        if row["item_id"] == item_id:
            return row
    return None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _send(self, code, body, ctype="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = unquote(urlparse(self.path).path)
        if path == "/api/retrieval/chunks":
            if not RETRIEVAL["chunks"].exists():
                return self._send(200, {"chunks": [], "error": "run jobfit-eval --export-chunks first"})
            return self._send(200, {"chunks": json.loads(RETRIEVAL["chunks"].read_text(encoding="utf-8"))})
        if path == "/api/retrieval/labels":
            return self._send(200, {"labels": read_jsonl(RETRIEVAL["labels"])})
        if path == "/api/setb/candidates":
            if not SETB["candidates"].exists():
                return self._send(200, {"candidates": [], "error": "run harness/extract_skills.py first"})
            return self._send(200, {
                "candidates": json.loads(SETB["candidates"].read_text(encoding="utf-8")),
                "labels": read_jsonl(SETB["labels"]),
                "fromRetrieval": [
                    {"skill": r["query"], "group": "From your retrieval queries"}
                    for r in read_jsonl(RETRIEVAL["labels"])
                ],
            })
        if path in ("/", "/index.html"):
            return self._send(200, (HERE / "index.html").read_bytes(), "text/html; charset=utf-8")
        if path in ("/retrieval", "/retrieval.html"):
            return self._send(200, (HERE / "retrieval.html").read_bytes(), "text/html; charset=utf-8")
        if path in ("/skills", "/skills.html"):
            return self._send(200, (HERE / "skills.html").read_bytes(), "text/html; charset=utf-8")
        if path == "/api/schema":
            return self._send(200, json.loads(SCHEMA.read_text(encoding="utf-8")))

        m = re.fullmatch(r"/api/items/([AD])", path)
        if m:
            return self._send(200, {"items": list_items(m.group(1))})

        m = re.fullmatch(r"/api/item/([AD])/(.+)", path)
        if m:
            item = load_item(m.group(1), m.group(2))
            if not item:
                return self._send(404, {"error": "not found"})
            item["existing"] = load_label(m.group(1), m.group(2))
            return self._send(200, item)

        m = re.fullmatch(r"/asset/A/(.+)", path)
        if m:
            root = SETS["A"]["screenshots"].resolve()
            f = (root / m.group(1)).resolve()
            # Serve only what lives under the screenshots folder, whatever the request asks for.
            if not f.is_file() or root not in f.parents:
                return self._send(404, {"error": "not found"})
            ctype = mimetypes.guess_type(f.name)[0] or "application/octet-stream"
            return self._send(200, f.read_bytes(), ctype)

        self._send(404, {"error": "not found"})

    def do_POST(self):
        route = urlparse(self.path).path
        length = int(self.headers.get("Content-Length", 0))
        payload = json.loads(self.rfile.read(length) or b"{}")

        if route == "/api/label":
            return self._send(200, {"saved": True, "total": save_label(payload)})

        if route == "/api/retrieval/label":
            # One row per query: which chunks should come back for it. The queries are the
            # user's own words and the relevant chunks are chosen by reading, never suggested
            # by the search being measured (brief 15).
            query = payload.get("query", "").strip()
            if not query:
                return self._send(400, {"error": "query is required"})
            rows = [r for r in read_jsonl(RETRIEVAL["labels"]) if r["query"] != query]
            if payload.get("relevantChunkIds"):
                rows.append({
                    "query": query,
                    "relevantChunkIds": payload["relevantChunkIds"],
                    "notes": payload.get("notes", ""),
                    "labeled_at": datetime.now(timezone.utc).isoformat(),
                })
            rows.sort(key=lambda r: r["query"])
            write_jsonl_atomic(RETRIEVAL["labels"], rows)
            return self._send(200, {"saved": True, "total": len(rows)})

        if route == "/api/setb/label":
            # One row per requirement: what the user's own documents actually show. This is the
            # answer key for skill matching, never read by the app itself (brief 7).
            skill = payload.get("skill", "").strip()
            if not skill:
                return self._send(400, {"error": "skill is required"})
            rows = [r for r in read_jsonl(SETB["labels"]) if r["skill"] != skill]
            if payload.get("classification"):
                rows.append({
                    "skill": skill,
                    "classification": payload["classification"],
                    "source": payload.get("source", "catalogue"),
                    "notes": payload.get("notes", ""),
                    "labeled_at": datetime.now(timezone.utc).isoformat(),
                })
            rows.sort(key=lambda r: r["skill"])
            write_jsonl_atomic(SETB["labels"], rows)
            return self._send(200, {"saved": True, "total": len(rows)})

        if route == "/api/retrieval/delete":
            rows = [r for r in read_jsonl(RETRIEVAL["labels"]) if r["query"] != payload.get("query")]
            write_jsonl_atomic(RETRIEVAL["labels"], rows)
            return self._send(200, {"saved": True, "total": len(rows)})

        return self._send(404, {"error": "not found"})


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", 8765), Handler)
    print("labeler running at http://127.0.0.1:8765  (ctrl-c to stop)")
    server.serve_forever()
