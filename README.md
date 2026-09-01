# Job Fit Agent

On-device job fit and application agent for iOS and macOS, built on Foundation Models.
Analyses one job posting at a time: extracts it, judges work eligibility, and (in later phases)
matches skills against your own documents with evidence.

Personal documents never leave the device. The only network calls are to public job feeds.

## Requirements

- macOS 26+, Xcode 26+, Apple Intelligence enabled (the on-device model must be downloaded)
- Python 3.11+ (standard library only, no pip installs)

Xcode is not the active developer directory on this machine, so every Swift command below is
prefixed with `DEVELOPER_DIR`. Set it once per shell if you prefer:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

## Layout

| path | what it is |
|---|---|
| `Sources/JobFitKit` | the library: extraction, eligibility, OCR, validators |
| `Sources/jobfit-eval` | CLI that calls the real on-device model; the harness runs through it |
| `Tests/JobFitKitTests` | unit tests for the deterministic parts |
| `schema/fields.json` | the enum vocabulary, shared by Swift, the labeler, and the harness |
| `labeler/` | local labeling tool |
| `harness/` | corpus fetcher and eval harness |
| `datasets/` | your labeled data |
| `tests/fixtures/` | six hand-labeled postings used as a harness self-test |
| `reports/` | dated eval reports, one per run |

## Build and test

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./.build/debug/jobfit-eval --check
```

`--check` prints `available` when the on-device model is ready.

## Label data

```sh
python3 harness/fetch_remoteok.py     # pulls raw postings into datasets/setD/corpus.jsonl
python3 labeler/server.py             # then open http://127.0.0.1:8765
```

- **Set A** is screenshots. Drop them into `datasets/setA/screenshots/` and they appear in the tool.
- **Set D** is full posting text, read from the fetched corpus.

Progress saves on every "Save & next", so you can label ten and come back later. An empty field
is a valid label meaning the posting does not state it. The tool never pre-fills anything from
OCR or a model: the labels have to be independent of the system being measured.

Tick **Deceptive case** when eligibility cannot be read off keywords, either globally open
without ever saying "worldwide", or titled "Remote" while burying a work-authorization
requirement. Those are scored separately.

## Run the eval

```sh
python3 harness/run_eval.py --set F           # fixture self-test, ~20 seconds
python3 harness/run_eval.py --set D --limit 15
python3 harness/run_eval.py --set both
```

Reports land in `reports/` as dated JSON and Markdown, stamped with the prompt version that
produced them. Re-run after any prompt change and keep both files: the trend is the point.

## Single posting

```sh
./.build/debug/jobfit-eval --text posting.txt
./.build/debug/jobfit-eval --image screenshot.png
./.build/debug/jobfit-eval --ocr screenshot.png          # OCR only
```

## Attribution

Job data from [Remote OK](https://remoteok.com). Their API terms require crediting Remote OK
and linking back to the original posting URL directly, with no redirect and no `nofollow`.
`apply_url` is stored verbatim and displayed by the labeler; any UI that shows a posting must
do the same.
