# Jobell

On-device job posting analysis for iPhone and Mac, built on Apple's Foundation Models.
Jobell reads one job posting at a time, checks it against your own documents, and helps with the
two things that decide whether an application happens: **tailoring your resume to the posting**,
per line and always backed by evidence from your own files, and **reminding you to apply** before
the deadline.

Capture a posting from a screenshot, a link or pasted text. It comes back as the role, the
company, the deadline and the requirements, with each requirement checked against your resume and
portfolio and the passage that proves it quoted. What the posting says about work permits and
location is quoted too, never used to hide a job. Track it, get one reminder, mark it applied
from the home screen widget, and tailor the resume on the Mac.

Work-eligibility reading and job feeds are supporting features. They inform; they are not the
point.

Personal documents never leave the device. The only network calls are to public job pages and
boards, each one behind a prompt that names the host. iCloud sync is optional and off by default;
a posting can also travel from the iPhone to the Mac by AirDrop.

Portfolio case study: [Jobell on sbharahap.my.id](https://sbharahap.my.id/#project-jobell) / [Apple & Vision Portfolio](https://sbharahap.my.id/applevision#project-jobell)

## Screenshots

![Jobell macOS workspace for local documents and tracked postings](docs/assets/jobell_mac.jpg)

![Jobell macOS human-centered review screen with source citations and approve/reject controls](docs/assets/jobell_mac_2.jpg)

<p align="center">
  <img src="docs/assets/jobell_analysis.jpg" alt="iPhone posting analysis checking requirements against local files" width="32%">
  <img src="docs/assets/jobell_widget.jpg" alt="Interactive iOS Home Screen widget powered by App Intents" width="32%">
  <img src="docs/assets/jobell_docs.jpg" alt="Offline local document storage on iOS" width="32%">
</p>

## Pipeline overview

```mermaid
flowchart LR
    IN["Screenshot / Link / Text"] --> OCR["Vision OCR & Language Check"]
    OCR --> EXT["Apple Foundation Models Extraction"]
    DOCS["Local Resume & Portfolio Files"] --> IDX["Token-Aware Chunking + BM25 & NLContextualEmbedding"]
    EXT --> RET["Hybrid Retrieval (0.7 Semantic / 0.3 BM25)"]
    IDX --> RET
    RET --> VAL["Deterministic EvidenceValidator"]
    VAL --> REV["Mac Human-in-the-Loop Review"]
    REV --> EXP["LaTeX Slot Substitution or Core Text PDF"]
```

## What is not in this repository

Jobell is built around its author's own resume and portfolio, and those are not here: no
documents, no indexed passages, no report that quotes them. `datasets/documents/` is empty, and
the tailoring reports (`reports/setc-*`) are kept locally. Everything else - the code, the
labeled postings, the harness and the extraction reports - is here, so every number below can be
re-measured with your own documents in place.

## Measured so far

On 50 job postings labeled by hand, read from screenshots, with the same prompts (`p16`) on both
systems:

| what | OS26 model | OS27 model |
|---|---|---|
| title | 0.783 | 0.696 |
| company | 0.674 | 0.696 |
| country | 0.609 | 0.783 |
| requirement bullets caught, names and points together | 0.847 | 0.803 |
| requirement precision, any section | 0.897 | 0.924 |
| skill judgements correct (Set B, 77 labeled) | 1.00 | 0.948 |
| skills claimed that the documents do not show (Set B) | 0 | 0 |
| invented skills in offered resume rewrites (Set C, 15 postings) | 0 | 0 |
| rewrites offered / blocked by the validators (Set C) | 46 / 74 | 19 / 101 |
| median time per posting | 10.7 s | 14.4 s |

The OS27 title drop is the system's OCR, not the language model: on macOS 27 the text recognizer
misreads large headline type ("Data Scientist/Andlyst", "Python Machine Leorning Engineer") while
reading body text correctly, and the model copies what it is given. Given the same screenshots as
images, the OS27 model reads those titles correctly. The first OS27 Set C run also found one
invented skill, "agile development", written in lower case where the validator only looked for
capitals; the validator now reads every vocabulary term in any case, and the table shows the run
after that fix.

## Requirements

- macOS 26 or later and Xcode 26 or later, with Apple Intelligence on and the on-device model downloaded
- An iPhone that supports Apple Intelligence, for the iPhone app, its widget and the share sheet
- Python 3.11+ (standard library only, no pip installs)

Xcode is not the active developer directory on this machine, so every Swift command below is
prefixed with `DEVELOPER_DIR`. Set it once per shell if you prefer:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

## Layout

| path | what it is |
|---|---|
| `Sources/JobellKit` | the library: extraction, eligibility, OCR, validators |
| `Sources/jobell-eval` | CLI that calls the real on-device model; the harness runs through it |
| `Tests/JobellKitTests` | unit tests for the deterministic parts |
| `schema/fields.json` | the enum vocabulary, shared by Swift, the labeler, and the harness |
| `labeler/` | local labeling tool |
| `harness/` | corpus fetcher and eval harness |
| `datasets/` | your labeled data |
| `Fixtures/` | six hand-labeled postings, as text and as screenshots, used as a harness self-test |
| `reports/` | dated eval reports, one per run |

## Build and test

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./.build/debug/jobell-eval --check
```

`--check` prints `available` when the on-device model is ready.

## Label data

```sh
python3 harness/fetch_remoteok.py     # pulls raw postings into datasets/setD/corpus.jsonl
python3 labeler/server.py             # then open http://127.0.0.1:8765
```

- **Set A** is screenshots, and it is the set Phase 1 is measured on. Drop them into
  `datasets/setA/screenshots/`.
  - One screenshot per posting: drop the file in directly.
  - A posting that spans several screenshots: put them in their own subfolder, named so they
    sort in reading order (`page1.png`, `page2.png`). The whole folder is one item with one
    label, and the pages are OCR'd and joined before extraction, so a requirement buried in the
    last screenshot is still seen.
- **Set D** is full posting text from the fetched corpus, used to measure work-eligibility
  classification. Supporting, not required to close Phase 1.

Progress saves on every "Save & next", so you can label ten and come back later. An empty field
is a valid label meaning the posting does not state it. The tool never pre-fills anything from
OCR or a model: the labels have to be independent of the system being measured.

Not every extracted field is labeled. `responsibilities`, `eligibilitySignals` and `regionLabel`
are produced by the model and checked in code instead: each entry must be traceable to the
posting, so an invented one is dropped or downgraded before anyone sees it. They carry no hand
label because matching free-text sentences against typed ones measures paraphrasing and OCR
noise rather than extraction quality. The report names them so their absence from the metrics is
stated rather than silent.

Required and preferred skills are labeled in separate boxes, because the fit tier is computed
from the required list alone: a skill filed on the wrong side changes the tier. When a posting
draws no such line, put everything in required and leave preferred empty. The report scores both
lists plus their union, so a low `requiredSkills` next to a high `allSkills` means the model
found the right skills and split them wrongly, which is a different fix from missing them.

Salary figures are recorded with the period the posting writes, monthly or yearly or hourly, and
never converted. Indonesian postings quote monthly rupiah and international ones quote yearly
dollars; without the period the two numbers cannot be compared, and converting one into the other
means assuming how many months a year the role runs.

Tick **Deceptive case** only when eligibility cannot be read off keywords, so a plain text search
would get it wrong: open to the whole world without ever writing "worldwide", or titled "Remote"
while burying a work-authorization requirement. A posting that states its terms plainly is not
deceptive whatever those terms are. Scored separately, so ticking loosely blunts the measurement.

## Run the eval

```sh
python3 harness/run_eval.py --set F            # fixture self-test, pasted text, ~20 seconds
python3 harness/run_eval.py --set FS           # the same six postings through OCR
python3 harness/run_eval.py --set A            # your labeled screenshots
python3 harness/run_eval.py --set both
```

`F` and `FS` are the same six postings, pasted and screenshotted. Running both isolates what the
OCR path costs. They are synthetic renders, so they exercise the pipeline rather than measure
real-world OCR quality; Set A is what measures that.

Reports land in `reports/` as dated JSON and Markdown, stamped with the prompt version that
produced them. Re-run after any prompt change and keep both files: the trend is the point.

## Single posting

```sh
./.build/debug/jobell-eval --text posting.txt
./.build/debug/jobell-eval --image screenshot.png
./.build/debug/jobell-eval --image page1.png page2.png page3.png   # a carousel
./.build/debug/jobell-eval --ocr screenshot.png                    # OCR only
./.build/debug/jobell-eval --budget page1.png page2.png            # token budget per stage
./.build/debug/jobell-eval --detect page1.png page2.png            # detected language
```

## The app

Two apps from one source tree: the Mac app for capture, analysis and resume tailoring, and the
iPhone app for capture, analysis, reminders and the widget. Resume review stays on the Mac, where
a suggestion can be judged with the whole document around it.

The project file is generated from `project.yml`, so it stays readable in a diff and is never
edited by hand:

```sh
xcodegen generate
./scripts/install.sh              # builds the Mac app and installs the one copy the system knows
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project Jobell.xcodeproj -scheme JobelliOS -destination 'generic/platform=iOS' build
```

The iPhone side also carries a share extension ("Analyse with Jobell" from Photos or Instagram),
a home screen widget whose Done button runs an App Intent without opening the app, and a Send
button that hands a posting to the Mac over AirDrop as a `.jobell` file.

`xcodegen` reads the source tree at generation time, so run it again after adding a file or the
new file is silently left out of the target.

The Mac's review screen follows brief 16.1: the whole document on the left with
suggested lines marked, and the suggestions as cards down the right in document order. Accept,
reject or rewrite each one; there is no accept-all, because every line is a claim about the
person. Export unlocks only when all of them have a decision.

Suggestions the user writes themselves are marked in the interface as unchecked, since the
validator deliberately does not police what someone says about their own experience. Evidence
written in the collective voice is flagged too.

## Knowledge base

```sh
./.build/debug/jobell-eval --ingest datasets/documents   # extract, chunk, embed, store
./.build/debug/jobell-eval --search "experience with PyTorch"
./.build/debug/jobell-eval --chunk <file>                # inspect chunking only
./.build/debug/jobell-eval --tokens <file>               # words vs tokens per chunk
```

Documents go in `datasets/documents/` as PDF, Word, rich text, Markdown or images. The originals
are never modified, and that folder is not tracked by git.

Chunks are cut at meaning boundaries, not at a character count: section headings, then entries
inside a section, then bullets. The unit that matters is "project X used technology Y", and a
fixed-width cut splits exactly that sentence in half.

Chunk size is enforced by measuring tokens, not by counting words. The embedding model truncates
at 256 tokens without a word, and on these documents the words-to-tokens ratio runs from 1.6 to
11.6, so a word budget cannot predict it. The dropped part would be the tail, which is where the
technology names are.

Retrieval combines BM25 with mean-pooled `NLContextualEmbedding` vectors, weighted 0.7 towards
the vectors. That weight was swept against the labeled queries, not argued for: either side
alone is clearly worse (0.561 keywords only, 0.437 vectors only, against 0.673 combined).

Queries are expanded before the keyword pass by `SkillVocabulary`, so a posting asking for
"computer vision" also searches for YOLO, OpenCV and object detection. Expansion widens the
search, never the claim: a chunk still has to contain the skill for the evidence validator to
accept it, so a broader search cannot manufacture a qualification.

```sh
python3 harness/run_retrieval_eval.py --sweep     # recall across semantic weights
python3 harness/run_retrieval_eval.py --weight 0.8
```

## Measuring retrieval

```sh
./.build/debug/jobell-eval --export-chunks
python3 labeler/server.py          # open http://127.0.0.1:8765/retrieval
python3 harness/run_retrieval_eval.py
```

Write queries the way a job posting states a requirement, then tick the chunks that should come
back for each. The filter in that screen is a plain substring match, never the search being
measured: a ranking that suggested its own answers would prove nothing.

## Skill matching

```sh
printf 'Computer Vision\nKubernetes\n' | ./.build/debug/jobell-eval --judge x
```

Each requirement gets its own model call, judged only against the passages retrieved for it. The
answer is `evidenced` or `notEvidenced`, and those describe the documents rather than the person:
`evidenced` means the documents show this requirement, not that the user is good at it. An
earlier version had four classes, and strong against partial could not be defended from a resume
bullet.

Every claim then goes through `EvidenceValidator`, which is the safety net phase 4 rests on. It
rejects a claim with no citation, a citation pointing at a chunk that does not exist, and a
citation to a real chunk that does not mention the skill. It can only ever weaken a claim.

A downgraded claim and a genuine absence both end up `notEvidenced`, so the reason travels with
the result and the UI must show it: "your documents do not show this" and "something was claimed
here and could not be checked" are different things to tell someone.

## Measuring skill matching

```sh
python3 harness/extract_skills.py     # candidate skills from the real posting corpus
python3 labeler/server.py             # open http://127.0.0.1:8765/skills
python3 harness/run_skill_eval.py
```

Say what your documents show for each requirement, not how good you are at it. Skip anything you
are unsure about: a smaller honest answer key beats a bigger guessed one.

Requirements you mark as not shown become set C, the test that guards the star feature. A single
false `evidenced` there is a skill resume tailoring could write into a resume you then have to
defend in an interview, which is why brief 7.2 makes it zero rather than a target.

### A limit no model can fix

A portfolio saying "**we** utilize Rust" does not say who in that "we" wrote the Rust. The
information is not in the text, so no amount of model capability recovers it, and the first real
run produced exactly this case: a skill correctly read off the documents that belonged to a
teammate.

Phase 4 therefore has to treat it structurally. A resume suggestion whose evidence comes from a
sentence written in the collective voice must be flagged and confirmed before it reaches a draft.
That is detectable in the chunk text deterministically, and it closes a gap the model cannot.

## Resume export

Two routes, chosen by what the user's resume is.

**A LaTeX resume goes through their own template.** Approved lines are substituted into the
slots that already exist and the document is compiled; no layout is inferred and nothing about
the file's structure is rewritten. Justified text, right-aligned dates and working hyperlinks all
come from the template rather than being reconstructed, which is why this is the preferred route:
the native renderer had to chase each of those separately and kept finding new cases.

Any `.cls`, `.sty` or `.bst` file beside the template is copied into the build directory, since
LaTeX resolves those relative to the file it compiles.

```sh
brew install tectonic     # no administrator password, single binary
./.build/debug/jobell-eval --latex-pdf datasets/templates/resume.tex out.pdf
./.build/debug/jobell-eval --slot-check datasets/templates/resume.tex
```

`--slot-check` verifies the invariant everything else rests on: the parser that produces the
lines tailoring rewrites and the template that produces the slots export substitutes into must
assign the same ids to the same text. If they drift, an approved line lands in the wrong bullet
and nothing else would notice.

**Anything else is typeset through a built-in LaTeX template.** Most people have no `.tex` file,
and telling them their resume will look worse for it is a poor answer when the typesetting is the
part that was going wrong. The document is written from the parsed resume deterministically and
every piece of user text is escaped, so this is not brief 16.3's rejected "approach A": no model
writes LaTeX, and there is no rigid syntax for one to mangle.

Links are read back out of a source PDF's annotations and re-attached, since they live in
annotations rather than in the text stream and text extraction alone loses every "(More Info)"
a portfolio had.

**Drawing directly is the fallback** when no LaTeX engine is installed. The app says which route
it will take before the user starts reviewing.

## Native export

```sh
./.build/debug/jobell-eval --parse-resume datasets/templates/resume.tex
./.build/debug/jobell-eval --render-pdf   datasets/templates/resume.tex out.pdf
```

The PDF is drawn directly with Core Text. No LaTeX engine, nothing for a user to install, and
it works on iOS as well as macOS. The LaTeX substitution path still exists for anyone who wants
their own template rendered exactly, and needs `pdflatex` on the machine.

Three things govern the layout, in this order. **At most two pages**, which the renderer enforces
by measuring its own output and tightening size and margins in steps until it fits, or saying it
cannot: cutting bullets to fit would silently drop something the user chose to keep.
**Machine readable**, meaning real text in one column drawn in document order, with nothing that
can make the visual order differ from the text stream. **Readable by a person**, which mostly
means restraint.

The single column is not a style preference. This user's own resume put skills in a two-column
`tabular`, and extraction reads that as `Languages ML & Deep Learning LLM Engineering
Infrastructure` with the values detached below, which is what an applicant tracking system sees.
One labelled line per row keeps each label attached to its values:

```
Languages: Python, Swift, C++, SQL, JavaScript
ML & Deep Learning: PyTorch, TensorFlow, Hugging Face, XGBoost, ...
```

## Language

The on-device model reads 23 languages and Indonesian is not one of them. It does not answer
badly on an unsupported language, it refuses outright, so v1 covers English postings (and the
other 22 languages the model does read). Language is detected before any model call and an
unsupported posting is refused with a message saying so.

Detection is not always certain: in the first real corpus an Indonesian posting scored 0.56 and
an English one 0.57, so no threshold separates them. Uncertain text is attempted rather than
blocked, and the model's own refusal is caught and reported in the same words.

`--detect` prints what the detector sees for a given posting.

Postings outside the supported languages are counted apart from failures in the report. They stay
in the labeled set: they measure how much of a real corpus falls outside v1, and they become
usable if the supported languages ever widen.

## Context limits

The on-device context window is 4096 tokens, shared between the prompt and the answer. A long
carousel can approach it, so every stage checks its budget before sending and refuses a posting
that will not fit, naming the numbers. It does not truncate: the closing lines of a posting are
where work-authorization requirements live, so a shortened posting would not merely be
incomplete, it would be wrong in the way that matters most. Use `--budget` to see the numbers for
a specific posting.

## Attribution

Job data from [Remote OK](https://remoteok.com). Their API terms require crediting Remote OK
and linking back to the original posting URL directly, with no redirect and no `nofollow`.
`apply_url` is stored verbatim and displayed by the labeler; any UI that shows a posting must
do the same.
