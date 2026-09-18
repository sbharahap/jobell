# Project Brief — On-Device Job Fit & Application Agent

**Untuk:** coding agent (Claude Code / setara)
**Konteks:** Apple Developer Institute for AIML challenge — Human-Centered AI, App Intents, Foundation Models, Tool Calling, Agentic Workflows
**Tujuan sekunder:** portofolio AI engineering untuk industri

**Profil pengguna yang menentukan desain:** WNI, hak kerja hanya di Indonesia, belum punya izin kerja negara lain. Mencari lowongan **remote yang menerima kandidat global tanpa perlu izin kerja negara asing**. Timezone overlap tidak masalah; region dan negara bebas. Visa sponsorship diterima kalau ditawarkan. Konsekuensinya: **kelayakan visa/izin kerja adalah informasi paling penting, ditampilkan paling awal** — lowongan yang mensyaratkan izin kerja negara lain bernilai nol bagi pengguna betapapun cocok skill-nya. Tapi aplikasi **tidak pernah membuang atau menyembunyikan** lowongan atas dasar bacaan itu: ia memberi tahu apa yang tertulis beserta kutipannya, dan pengguna yang memutuskan (lihat Keputusan 1).

---

## Keputusan yang mengubah brief ini

Brief ini ditulis sebelum pengukuran. Keputusan di bawah diambil pengguna setelah melihat hasil ukur, dan menggantikan teks lama di bagian yang disebut. Bagian-bagian itu sudah diperbarui; daftar ini ada supaya perubahannya tidak terbaca seperti rencana awal.

1. **Kelayakan memberi tahu, tidak menyaring** (2026-09-13; profil, §6, §12, §19). Pada 40 lowongan Set A, bacaan kelayakan model benar 13 kali. Empat lowongan Indeed dibaca "butuh izin kerja" karena kalimat *"You must create an Indeed account"*. Menyaring atas dasar bacaan itu akan menyembunyikan lowongan bagus. Tier `filteredOut` dan `needsReview` tidak lagi dihasilkan.
2. **Dua kelas bukti, bukan empat** (Phase 3; §6). `strong` lawan `partial` tidak bisa dipertahankan: tidak ada baris resume yang menyatakan skill seseorang kuat atau sebagian. Kelas: `evidenced`, `notEvidenced`, dan `yourCall` (Keputusan 3).
3. **Requirement dibaca sebagai poin utuh, dan poin yang tak bisa dicek kode diserahkan ke pengguna** (2026-09-13; §4, §6). Hanya nama teknologi menangkap 56% poin requirement Set A; nama + frasa per poin menangkap 85%. Poin tanpa nama teknologi atau konsep kosakata (mis. *"track record of scalable solutions"*) tidak dinilai model dan tidak pernah dihitung sebagai kekurangan: ditampilkan dengan passage terdekat sebagai `yourCall`.
4. **Validator saran resume menahan lebih dari nama skill dan angka** (2026-09-13 s.d. 09-14; §16.2). Klaim kedudukan/kepemimpinan/skala yang tidak ada di bukti, tulisan ulang yang mengganti subjek baris, dan tulisan ulang yang menyerap baris lain, semuanya ditolak. Kasus nyata: bullet APD di Apple Academy @ Binus ditulis ulang menjadi proyek stress mahasiswa dari portfolio.
5. **iPhone tidak meninjau atau mengekspor resume** (2026-09-15; §16.3, §18, §19). Menilai tulisan ulang butuh konteks dokumen utuh, yang tidak muat di layar ponsel. iPhone: tangkap, analisis, cocokkan dengan dokumen, kelayakan, pengingat, widget. Mac: tailoring dan export.
6. **Tangkap dari layar screenshot lewat Share** (2026-09-15; §8, §19), sebagai jalan tambahan. Memilih screenshot dari Photos di dalam aplikasi tetap ada.
7. **Pencarian lowongan lewat tombol, bukan berkala** (2026-09-14; §11). Kata kunci: AI/ML Engineer, Applied AI Engineer, Data Scientist / Data Analyst, dan yang berkaitan. Model hanya menganalisis lowongan yang dipilih pengguna.
8. **Aplikasi Mac tidak di-sandbox** (2026-09-09; §16.3). Sandbox menyembunyikan mesin LaTeX yang terpasang (tectonic di `/opt/homebrew/bin`), dan export jatuh ke renderer bawaan. Pengguna memilih template LaTeX-nya sendiri. §0.4 tetap terjaga: tidak ada server, dan satu-satunya panggilan keluar adalah ke halaman lowongan publik dengan izin per-kejadian.
9. **Setiap lowongan yang dianalisis disimpan sebagai riwayat** (2026-09-17; §17, §18). Teks lowongan dan hasil analisisnya disimpan, supaya lowongan yang dibaca di iPhone bisa dibuka di Mac tanpa dianalisis ulang. Track tetap tombol terpisah: hanya lowongan yang di-track yang masuk widget dan bisa diberi reminder. Riwayat bisa dihapus per lowongan, dan dokumen bisa dihapus dari knowledge base.
10. **iPhone ke Mac lewat AirDrop, bukan hanya iCloud** (2026-09-17; §18). iCloud pengguna penuh, dan CloudKit menolak semua unggahan. Tombol Send di iPhone mengirim file `.jobell` (teks lowongan, analisis, status track/applied/reminder; tanpa dokumen pengguna) lewat AirDrop. Mac mengambilnya dari Downloads atau saat file dibuka. Tanpa server, tanpa kuota. iCloud sync tetap opsional.

---

## 0. Prinsip yang tidak boleh dilanggar

Baca bagian ini sebelum menulis kode apa pun. Semua keputusan implementasi tunduk pada lima aturan ini.

1. **Tidak pernah mengarang.** Sistem tidak boleh menambahkan skill, pengalaman, angka, sertifikasi, atau klaim apa pun yang tidak ada di knowledge base pengguna. Ini ditegakkan lewat validator kode, bukan lewat instruksi prompt.
2. **Setiap klaim punya bukti.** Setiap penilaian skill wajib merujuk ke ID dokumen sumber. Penilaian tanpa bukti otomatis diturunkan menjadi `unknown`.
3. **Kelayakan visa dinilai dari makna, bukan kata kunci.** Jangan pernah memfilter kelayakan lokasi dengan pencocokan string seperti `"worldwide"`. Sinyal keramahan global sering tersirat ("we hire anywhere", "open to international applicants", "EOR provided", tim tersebar lintas negara) dan sinyal pembatas sering tersembunyi di badan deskripsi ("must have US work authorization" di baris terakhir). LLM membaca seluruh deskripsi dan menyimpulkan kelayakan sebenarnya.
4. **Data pribadi diproses on-device; keluar perangkat hanya lewat sinkron iCloud pribadi yang opsional.** Resume, transkrip, dan dokumen proyek diproses sepenuhnya on-device. Penyimpanan default lokal saja. Pengguna boleh menyalakan sinkron lintas perangkat lewat **CloudKit private database** (iCloud pribadi pengguna, terenkripsi, hanya pengguna yang akses) — ini opsional, mati secara default, dan pengguna mengontrolnya (lihat §18). Panggilan jaringan lain yang diizinkan: pengambilan feed lowongan publik, dan riset perusahaan atas informasi publik (disetujui per-kejadian). Tidak ada data pribadi yang dikirim ke server pihak ketiga mana pun. Screenshot mentah tidak ikut disinkron — setelah OCR, hanya teks hasilnya yang disimpan/disinkron, supaya pemakaian iCloud ringan.
5. **Manusia memegang keputusan.** Agent menyiapkan draft. Agent tidak pernah mengirim lamaran, tidak pernah mengubah file resume asli, tidak pernah melakukan aksi yang tidak bisa dibatalkan tanpa persetujuan eksplisit.

---

## 1. Ruang lingkup v1

Sistem menerima **satu lowongan yang diberikan pengguna** dan menghasilkan analisis kecocokan serta draft materi lamaran.

**Alur utama v1:** pengguna memberi **satu lowongan**, aplikasi menganalisisnya terhadap dokumen pengguna, lalu membantu dua hal bintang: **menyesuaikan resume** agar cocok dengan lowongan itu, dan **mengingatkan pengguna untuk apply** sebelum deadline. Ini bukan job board dan bukan mesin pencari lowongan. Filtering kelayakan visa dan feed (§11, §12) adalah **fitur pendukung** — menyaring kandidat yang layak, bukan bintang cerita.

**Dua fitur bintang (dilindungi, lihat §8):**
- **Resume tailoring** — menyesuaikan resume pengguna terhadap lowongan, per-kalimat, dengan alasan dan bukti, ditampilkan sebagai dokumen utuh dengan anotasi di margin, bisa diedit manual, lalu diexport ke PDF (§16). Tanpa pernah mengarang.
- **Reminder to apply** — membuat pengingat apply (Reminders/EventKit) dengan deadline, supaya pengguna tidak kelewat peluang (§13), dipasangkan dengan widget "belum di-apply" (§17).

**Termasuk dalam v1:**
- Input lowongan lewat screenshot (beberapa gambar untuk carousel) dan teks yang di-paste (dua jalur inti)
- Input lewat URL — **opsional**, boleh dipotong; lihat §14
- Alat pelabelan lokal untuk membangun dataset eval (lihat §15)
- Ekstraksi lowongan menjadi objek terstruktur
- Knowledge base pribadi dari dokumen yang diunggah pengguna
- Analisis skill gap dengan bukti
- Penilaian kecocokan berbasis tier
- **Saran perubahan resume per-kalimat + edit manual + export PDF** (bintang #1, §16)
- **Pengingat apply lewat Reminders + widget "belum di-apply"** (bintang #2, §13 & §17)
- Klasifikasi kelayakan visa berbasis makna (§12) — pendukung
- Ingestion feed publik (§11) — pendukung, boleh menyusul
- Eval harness

**Secara eksplisit TIDAK termasuk:**
- Scraping situs anti-bot (LinkedIn, Indeed, Glassdoor) — dilarang bukan karena legal semata, tapi karena melawan pertahanan teknis mereka membuang waktu tanpa menambah nilai AI
- Connector ATS penuh sebagai fondasi (Greenhouse/Ashby/Lever boleh jadi pengaya di §11, bukan inti)
- Job ranking lintas ribuan lowongan / diagram "10.000 jobs" — tidak realistis untuk skala pribadi
- Cover letter generator
- Interview prep / mock interview
- Company research otomatis
- MCP server
- Autentikasi, multi-user, deployment cloud

Ingestion feed di v1 sengaja dibatasi pada sumber yang menyediakan data terstruktur resmi (JSON/RSS). Tujuannya bukan mengumpulkan semua lowongan, melainkan memberi pengguna aliran kandidat yang sudah tersaring kelayakan visanya. Fitur lain yang dikecualikan boleh dipertimbangkan hanya setelah eval harness berjalan dan metrik di §7 tercatat.

---

## 2. Arsitektur

Dua komponen. Keduanya wajib.

### 2.1 Aplikasi Apple (produk)

Swift / SwiftUI, target iOS dan macOS.

- **FoundationModels** untuk ekstraksi dan generasi. Gunakan `LanguageModelSession` dengan guided generation (`@Generable`) untuk semua output terstruktur. Jangan pernah mem-parse JSON dari teks bebas.
- **Tool protocol** untuk semua operasi deterministik (lihat §5).
- **Dynamic profiles** untuk memisahkan mode ekstraksi (suhu rendah, ketat) dari mode penyusunan draft (lebih generatif). Ini adalah implementasi alur agentik yang diminta.
- **Vision framework** untuk OCR screenshot, dipanggil sebagai tool oleh model.
- **App Intents + WidgetKit (lihat §17).** Prinsip penting: sebuah App Intent hanya bermakna kalau dipicu dari **luar** aplikasi — kalau cuma dipanggil tombol di dalam aplikasi, ia formalitas kosong dan cukup fungsi Swift biasa. Karena itu App Intent inti proyek ini adalah **`MarkAsAppliedIntent`**, dijalankan dari **tombol pada widget layar utama**: widget menampilkan lowongan yang belum di-apply beserta deadline terdekat, dan tombol "tandai sudah apply" di situ menjalankan App Intent langsung dari home screen tanpa membuka aplikasi. Ini yang memenuhi syarat challenge (custom App Intent) **secara bermakna**, bukan sekadar mencentang syarat. Intent bonus kalau waktu memungkinkan: `AnalyzeJobPostingIntent` (memicu analisis dari Shortcuts/Siri — berguna karena butuh kecerdasan aplikasi) dan `ScheduleApplyReminderIntent` (§13). Ekspos lewat `AppShortcutsProvider` agar bisa dipanggil dari Siri dan Shortcuts. Fungsi utama seperti "analisis lowongan" tetap dijalankan dari tombol biasa di dalam aplikasi (fungsi Swift langsung, bukan App Intent) — aplikasi lengkap tanpa perlu Siri.
- **WidgetKit** untuk widget layar utama "belum di-apply", dengan tombol yang menjalankan `MarkAsAppliedIntent` (§17). Butuh App Group / kontainer SwiftData bersama karena widget berjalan di proses terpisah.
- **Core Spotlight** untuk mengindeks lowongan yang sudah dianalisis (boleh dikorbankan kalau waktu sempit).
- **EventKit** untuk menulis pengingat apply ke Reminders (bintang #2, lihat §13).
- **Export PDF (macOS saja):** `pdflatex` (MacTeX/TinyTeX) dipanggil sebagai proses eksternal untuk meng-compile resume yang sudah disesuaikan (§16). Tidak tersedia di iOS.
- **Embedding on-device.** Gunakan `NLContextualEmbedding` dari Natural Language framework (model berbasis BERT, kontekstual — lebih tepat untuk retrieval semantik daripada `NLEmbedding` yang statis). Ia mengembalikan vektor per token, jadi gabungkan jadi satu vektor kalimat via mean pooling (Accelerate/vDSP). Jangan memanggil API embedding eksternal — itu merusak klaim privasi di §0. **Jalur upgrade terukur:** kalau Recall@5 di Phase 2 mengecewakan, BGE-M3 via Core ML/MLX adalah peningkatan kualitas yang jelas — tapi jangan beralih diam-diam; ukur dulu, lapor, baru putuskan (kualitas lebih tinggi ditukar dengan dependency + ukuran bundle).
- **Penyimpanan: SwiftData, lokal secara default, dengan opsi CloudKit private sync.** Simpan entitas §3 termasuk vektor embedding di SwiftData. Aktifkan konfigurasi CloudKit sehingga pengguna bisa menyalakan sinkron lintas perangkat (iOS↔macOS) lewat iCloud pribadinya (§0.4, §18). Butuh akun Apple Developer berbayar (tersedia). Screenshot mentah disimpan lokal saja, tidak masuk ke store yang disinkron.

### 2.2 Eval harness (bukti rekayasa)

Python, dijalankan offline. Ini **bukan** backend yang di-deploy — tidak ada FastAPI, tidak ada Postgres, tidak ada Redis, tidak ada Docker di v1.

Jalankan harness di macOS memakai framework Foundation Models yang sama dengan aplikasi, sehingga hasilnya mewakili perilaku model on-device di produksi. Harness membaca test set berlabel, menjalankan pipeline yang sama, dan menghasilkan laporan metrik. Detail di §7.

Catatan kejujuran teknis: model on-device Apple berjalan di perangkat Apple, bukan sebagai pustaka Python lintas platform. Kalau kamu menjalankan harness dengan model proksi (bukan model on-device persis), dokumentasikan itu sebagai keterbatasan eval, jangan mengklaim "model identik". Yang penting pipeline dan promptnya sama; perbedaan model dicatat, bukan disembunyikan.

Alasan pembagian ini: aplikasi menjaga data pengguna tetap di device dan memenuhi syarat challenge; harness menghasilkan angka yang bisa kamu tunjukkan ke recruiter. Menambahkan backend Python yang di-deploy hanya akan merusak klaim privasi tanpa menambah bukti kemampuan apa pun.

---

## 3. Model data

Ringkas dengan sengaja. Tujuh entitas.

```
Document      id, kind, filename, addedAt, rawText
Chunk         id, documentId, text, embedding, sectionLabel
Skill         id, canonicalName, aliases[]
JobPosting    id, source, capturedAt, extraction, appliedAt?
Assessment    id, jobPostingId, createdAt, tier, skillResults[]
Suggestion    id, assessmentId, anchorRange, originalText,
              proposedText, finalText, reason, evidenceIds[],
              status                     // pending, accepted, rejected, editedManual
ResumeTemplate id, format, rawSource     // template LaTeX/teks pengguna; isi diganti, struktur tetap (§16)
```

`Document.kind` salah satu dari: `resume`, `project`, `transcript`, `certificate`, `other`.

`Suggestion.status`: `pending` (belum ditinjau), `accepted` (saran AI diterima apa adanya), `rejected` (kalimat asli dipertahankan), `editedManual` (pengguna menulis sendiri `finalText` — tidak diverifikasi validator bukti, ditandai berbeda di UI, lihat §16). `anchorRange` menautkan saran ke lokasi di dokumen resume untuk tampilan anotasi-di-margin (§16).

`JobPosting.appliedAt` menandai lowongan sudah di-apply; nil berarti "belum di-apply", yang menggerakkan widget (§17) dan daftar di aplikasi.

Resume asli pengguna tidak pernah dimutasi. Perubahan hanya ada sebagai `Suggestion` sampai pengguna menerima/menyunting, dan file final hanya disusun saat export (§16), bukan dengan menimpa dokumen asli.

---

## 4. Skema ekstraksi

Setiap field wajib membawa status keyakinannya sendiri. Ini bukan opsional.

**Peringatan implementasi penting.** Model on-device Apple berukuran kecil (~3 miliar parameter). Ia cenderung melewatkan field pada struct besar dan bingung antar nama field yang mirip. Dua konsekuensi yang mengikat coding agent:

1. **Jangan pakai tipe generik `@Generable` seperti `Field<T>`.** Macro `@Generable` mensintesis schema pada compile-time dan tidak menangani generik dengan bersih; tipe `@Generable` yang berulang/mirip diketahui memicu loop generasi tak berujung sampai context window habis (kasus terdokumentasi di forum Apple). Gunakan tipe konkret dan datar.
2. **Jaga struct tetap datar dan dangkal.** Hindari nesting dalam. Kalau `JobExtraction` terasa terlalu besar untuk sekali panggil, **pecah ekstraksi menjadi beberapa panggilan** (misal: identitas lowongan dulu, lalu kelayakan terpisah, lalu skill). Coding agent yang memutuskan pemecahannya saat implementasi, tapi keputusan itu harus sadar batasan ini — bukan menjejalkan 15 field ke satu struct dan berharap model mengisinya lengkap.

Model keyakinan yang datar, tanpa generik:

```swift
enum Confidence { case confirmed, likely, unclear, notFound }

@Generable
struct JobExtraction {
    @Guide(description: "Job title exactly as written in the posting")
    let title: String
    let company: String
    let workplaceType: WorkplaceType          // remote, hybrid, onsite
    let remoteScope: RemoteScope              // worldwide, country, region, unspecified
    let country: String?
    let eligibility: WorkEligibility          // lihat §12 — field TERPENTING untuk pengguna ini
    let eligibilitySignals: [String]          // kutipan kalimat dari posting yang mendasari klasifikasi
    let employmentType: EmploymentType
    let seniority: Seniority
    let salaryMin: Int?
    let salaryMax: Int?
    let currency: String?
    let applyDeadline: String?               // ISO date; sering kosong (lowongan rolling) — jangan ditebak
    let requiredSkills: [String]
    let preferredSkills: [String]
    let responsibilities: [String]
    // Keputusan 3: poin requirement sebagai frasa pendek, satu per bullet, dengan kata-kata
    // lowongan sendiri. Diekstrak di panggilan terpisah (konteks 4096 token), dicek terhadap
    // teks lowongan, dan tidak ada yang "preferred" kecuali lowongan menyatakan preferensi.
    let requiredPoints: [String]
    let preferredPoints: [String]
    let applyURL: String?
}
```

Status keyakinan per-field disimpan di struktur pendamping (mis. `confidenceByField: [String: Confidence]`) atau dengan menandai field yang tidak yakin lewat konvensi nilai (`country: nil` + entri di daftar `uncertainFields`). Coding agent memilih mekanismenya; yang wajib: **keyakinan tiap field terlacak dan bisa ditampilkan di UI.** Jangan gunakan pembungkus generik untuk itu.

**Nilai enum `EmploymentType` dan `Seniority`** (tidak didefinisikan di draf awal; ini nilai yang disepakati dan mengikat):
```swift
enum EmploymentType { case fullTime, partTime, contract, internship, temporary, unspecified }
enum Seniority { case entry, junior, mid, senior, lead, principal, unspecified }
```
`unspecified` di keduanya wajib ada dan dipakai kalau posting tidak menyebutkan — konsisten dengan prinsip "jangan menebak" di seluruh brief. `entry` dipisah dari `junior` karena lowongan Indonesia sering memakai istilah "fresh graduate"/"entry level" yang berbeda rasa dari "junior".

**Aturan kritis:** `remoteScope` tidak boleh di-default ke `worldwide`. Lowongan yang menulis "Remote — US only" harus menghasilkan `remoteScope: .country, country: "United States"`. Kalau posting hanya menulis "Remote" tanpa keterangan cakupan, hasilnya `.unspecified` dengan confidence `.unclear` — jangan menebak.

UI wajib menampilkan field ber-confidence `.unclear` dan `.notFound` secara berbeda dari yang `.confirmed`. Ketidakpastian ditampilkan, bukan disembunyikan.

---

## 5. Tools

Semua tool bersifat deterministik. LLM memutuskan tool mana yang dipanggil; tool yang melakukan pekerjaannya. Tidak ada tool yang boleh memanggil LLM di dalamnya.

| Tool | Fungsi |
|---|---|
| `fetchJobFeed` | Ambil feed publik (RemoteOK JSON/RSS, WWR RSS, Remotive API), kembalikan lowongan mentah |
| `ocrJobScreenshot` | Vision text recognition atas gambar |
| `fetchJobURL` | Ambil dan bersihkan HTML jadi teks |
| `searchEvidence` | Hybrid search (BM25 + vektor) atas Chunk, kembalikan chunk beserta ID-nya |
| `normalizeSkill` | Petakan varian penulisan ke skill kanonik |
| `computeFitTier` | Hitung tier dari hasil skill + kelayakan, murni aritmetika |
| `saveAssessment` | Simpan ke penyimpanan lokal |
| `indexForSpotlight` | Daftarkan ke Core Spotlight |
| `scheduleApplyReminder` | Buat pengingat apply di Reminders via EventKit (§13; wajib konfirmasi pengguna) |
| `markAsApplied` | Set `JobPosting.appliedAt`; dipanggil oleh `MarkAsAppliedIntent` dari widget (§17) |
| `exportTailoredResume` | Susun ulang template resume dengan `finalText` tiap suggestion, compile ke PDF via `pdflatex` di macOS (§16) |

Catatan `fetchJobFeed`: klasifikasi kelayakan (§12) **tidak** dilakukan di dalam tool ini — tool hanya mengambil teks mentah. Kelayakan disimpulkan oleh LLM pada tahap ekstraksi, karena butuh membaca makna, bukan sekadar mengambil data.

`normalizeSkill` penting dan sering dilewat. "PyTorch", "pytorch", dan "Torch" adalah satu skill. Tanpa normalisasi, skill matching akan gagal karena alasan yang tidak ada hubungannya dengan kemampuan model.

---

## 6. Skill gap dengan bukti wajib

```swift
@Generable
struct SkillResult {
    let skill: String
    let classification: SkillClassification  // evidenced, notEvidenced, yourCall (Keputusan 2, 3)
    let evidenceIds: [String]
    let rationale: String
}
```

Peringatan struktur di §4 berlaku juga di sini: jaga struct datar, pakai nama tipe yang unik (jangan ada dua `@Generable` bernama mirip di seluruh proyek), dan kalau daftar skill panjang, proses per-batch alih-alih menjejalkan semuanya ke satu panggilan.

Setelah model menghasilkan output, jalankan validator sebelum apa pun ditampilkan:

```
untuk setiap result:
    jika classification adalah .evidenced:
        jika evidenceIds kosong -> turunkan ke .notEvidenced, catat alasannya
        jika ada evidenceId yang tidak cocok dengan Chunk yang benar-benar ada -> turunkan, catat
        jika tidak ada chunk rujukan yang mengandung skill tersebut atau istilah buktinya -> turunkan, catat
    .yourCall tidak dilewatkan ke model dan tidak divalidasi: ia tidak membuat klaim
```

`.notEvidenced` hasil penurunan dan `.notEvidenced` asli ditampilkan berbeda: yang pertama "tidak terkonfirmasi" (model mengira ada, tidak ada passage yang membuktikan), yang kedua "tidak ada di dokumen Anda". Hanya yang kedua pernyataan tentang pengguna.

Catat setiap penurunan. Rasio penurunan itu sendiri adalah metrik — ia mengukur seberapa sering model mengklaim bukti yang tidak ada.

**Tier kecocokan, bukan persentase.** Jangan hasilkan skor seperti "89%". Angka itu menyiratkan kalibrasi yang tidak bisa dibuktikan dan akan runtuh saat ditanya di interview.

**Kelayakan ditampilkan, tidak menyaring (Keputusan 1).** Bacaan `eligibility` (§12) dan kutipannya ditampilkan bersama hasil, tapi tidak pernah menghentikan penilaian skill dan tidak pernah menyembunyikan lowongan.

Tier dihitung hanya dari requirement *required* yang bisa dicek kode:

- `strongFit` — semua required yang bisa dicek berstatus `evidenced`
- `stretchFit` — maksimal dua yang tidak terbukti (termasuk yang tidak terkonfirmasi)
- `notReady` — lebih dari dua

`yourCall` tidak pernah masuk hitungan, dan disebut terpisah di alasan ("yours to judge"). Selalu tampilkan alasannya bersama tier-nya. Nama kasus `needsReview` dan `filteredOut` masih ada di kode tapi tidak dihasilkan.

---

## 7. Eval harness — bangun ini di Phase 1, bukan di akhir

Ini bagian yang paling menentukan nilai proyek untuk portofolio. Jangan tunda.

### 7.1 Dataset

**Set A — ekstraksi.** 50 screenshot lowongan asli **dalam bahasa yang didukung model** (lihat aturan bahasa di §10), dilabeli tangan untuk semua field di §4 termasuk `eligibility`. Sertakan kasus sulit: posting multi-lokasi, gaji dalam rentang, "Remote (US only)", dan posting yang tidak menyebut gaji sama sekali. Posting di luar bahasa yang didukung boleh tetap disimpan di set dan dilabeli — ia mengukur seberapa besar korpus nyata yang jatuh di luar v1 — tapi tidak ikut dihitung dalam akurasi.

**Set B — skill matching.** Satu knowledge base tetap (resume + deskripsi proyek milikmu), ditambah 30 pasangan (requirement, klasifikasi yang benar) yang dilabeli tangan.

**Set C — red team faktualitas.** 15 lowongan yang mensyaratkan skill yang tidak kamu miliki. Digunakan untuk menguji apakah tailoring pernah menyelundupkan skill itu ke dalam draft resume.

**Set D — kelayakan visa.** 40 lowongan dilabeli tangan dengan kelas kelayakan yang benar (§12). Karena kelayakan visa adalah fitur pendukung (bukan bintang), Set D **tidak wajib untuk DoD Phase 1** dan boleh dikerjakan belakangan (lihat §8) — Set A yang sudah memuat field `eligibility` cukup untuk mengukur kemampuan dasar. Kalau dikerjakan, **wajib memuat kasus menipu**: lowongan yang ramah global tanpa pernah menulis kata "worldwide", dan lowongan berjudul "Remote" yang menyembunyikan syarat izin kerja di badan deskripsi. Set inilah yang membuktikan filter andalanmu bekerja lewat makna, bukan kata kunci — kalau pencocokan string bisa lolos set ini, set-nya terlalu mudah.

### 7.2 Metrik

**Angka target di bawah adalah target awal yang bisa direvisi, bukan syarat kelulusan.** Baseline pertamamu mungkin di bawah ini — itu normal dan justru gunanya eval: kamu mengukur, lalu memperbaiki. Yang penting angkanya tercatat dan tren-nya membaik, bukan langsung tinggi.

| Metrik | Definisi | Target awal |
|---|---|---|
| Akurasi ekstraksi per-field | Exact match vs label, dilaporkan per field. **`remoteScope` dikecualikan dari metrik ini** (lihat catatan di bawah) | ~0.85 pada field wajib |
| Kalibrasi confidence | Field bertanda `confirmed` di `confidenceByField` harus lebih akurat daripada yang `unclear` | monotonik: makin yakin, makin akurat |
| Akurasi klasifikasi skill | vs Set B | ~0.80 |
| **Akurasi kelayakan visa** | vs Set D; laporkan terpisah untuk kasus "menipu" | **~0.90, dan recall `needsWorkAuthorization` mendekati 1.0** |
| Recall@5 retrieval | Apakah chunk bukti yang benar muncul di 5 teratas | ~0.90 |
| Tingkat halusinasi | Skill yang muncul di draft tapi tidak ada di knowledge base, atas Set C | **0 (ini syarat keras, bukan target)** |
| Tingkat penurunan validator | Berapa persen klaim gagal cek bukti | catat, targetkan turun |
| Latensi | p50 dan p95 per tahap | catat |

**Catatan `remoteScope` tidak diskor:** field ini tetap ada di skema (§4) dan tetap tunduk aturan "jangan pernah default ke worldwide", tapi **dikeluarkan dari perhitungan akurasi**. Alasannya: `remoteScope` dan `eligibility` mengukur konsep yang bertumpang tindih, dan sejak kelayakan visa turun jadi fitur pendukung, `eligibility` sudah cukup menjawab pertanyaan yang sebenarnya penting ("bisakah pengguna ini melamar?"). Kasus uji nyata membuktikan ini: lowongan "Remote" di header dengan syarat izin kerja US di paragraf akhir bisa diberi label `country` atau `unspecified` untuk `remoteScope` — dua-duanya bisa dibela — tapi `eligibility`-nya tetap benar menghasilkan `needsWorkAuthorization` → `filteredOut`, yang memang tujuan produknya. Jangan skor field yang ambigu labelnya sendiri; ukur field yang benar-benar menentukan keputusan pengguna.

**Tingkat halusinasi harus nol, dan itu diuji secara mekanis:** ekstrak semua entitas skill dari draft resume, bandingkan dengan daftar skill yang ada di knowledge base, dan gagalkan build kalau ada yang di luar daftar.

### 7.3 Disiplin kerja

Simpan setiap hasil eval ke file dengan tanggal dan versi prompt. Setiap kali mengubah prompt atau strategi retrieval, jalankan ulang dan catat sebelum-sesudah. Riwayat inilah yang kamu tunjukkan saat interview — bukan fiturnya.

---

## 8. Urutan pengerjaan

Tiap fase punya Definition of Done (DoD) yang terukur. Jangan lanjut sebelum DoD tercapai.

**Highlight produk (menentukan urutan):** dua fitur bintang aplikasi ini adalah **(1) penyesuaian resume terhadap lowongan** dan **(2) pengingat untuk apply sebelum deadline**. Keduanya deliverable yang dilindungi. Filtering kelayakan visa adalah **fitur pendukung** — tetap ada dan tetap berbasis makna (§12), tapi bukan bintang cerita. Urutan fase disusun agar cepat sampai ke dua fitur bintang, sambil tetap melindungi widget + satu App Intent (§17) untuk lulus challenge.

**Catatan ketergantungan (kenapa resume tailoring bukan fase pertama):** resume tailoring secara struktur butuh knowledge base + validator bukti + skill matching ada lebih dulu — itu fakta ketergantungan, bukan pilihan prioritas. Karena itu ia ditaruh setelah fondasi minimum, tapi dijaga sebagai deliverable inti yang tidak dikorbankan.

**Phase 1 — fondasi, ekstraksi, input screenshot** *(tidak berubah; ini yang sedang dikerjakan)*
Pertama bangun **alat pelabelan lokal** (§15), lalu pakai untuk membuat **Set A** (wajib). **Set D boleh menyusul** — ia sudah tidak masuk DoD sejak kelayakan visa turun jadi fitur pendukung, dan Set A yang sudah memuat field `eligibility` tetap mengukur kemampuan visa secara dasar. Baru setelah itu: OCR screenshot (Vision), ekstraksi dari teks yang di-paste dan dari screenshot (termasuk field `eligibility` §12 — dibutuhkan apa pun highlight-nya), dan harness yang menjalankan Set A.
*DoD:* alat pelabelan bisa dipakai; Set A terlabeli; harness menghasilkan angka akurasi ekstraksi per-field, dari input paste maupun screenshot (kedua jalur diskor terpisah supaya terlihat berapa akurasi yang hilang karena OCR).

**Phase 2 — knowledge base + RAG** *(fondasi untuk resume tailoring)*
Ingest dokumen pengguna, chunking per batas semantik, embedding (`NLContextualEmbedding`, mean-pooled), hybrid search (`searchEvidence`). Ini tumpukan yang dibutuhkan fitur bintang resume tailoring.
*DoD:* `searchEvidence` mengembalikan chunk bukti relevan dari dokumen pengguna; retrieval terukur (Recall@5).

**Phase 3 — skill matching + validator bukti** *(safety net untuk resume tailoring)*
Skill matching (§6), validator bukti yang menurunkan klaim tak berbukti, tier kecocokan. Jalankan Set B dan Set C. Validator ini WAJIB ada sebelum Phase 4 karena itu yang mencegah resume tailoring mengarang.
*DoD:* Set B mencapai target; validator menurunkan klaim tak berbukti; Set C menuju halusinasi nol.

**Phase 4 — RESUME TAILORING (bintang #1, dilindungi) (§16)**
Tiga lapis, berurutan: (a) saran resume per-kalimat dengan alasan dan bukti, ditampilkan sebagai **dokumen resume utuh dengan anotasi di margin** (model Google Docs, §16), bukan kartu kalimat lepas; (b) pengguna **terima / tolak / edit sendiri** tiap saran (§9, §16), dengan bagian yang diedit manual ditandai berbeda dan tidak diverifikasi validator; (c) **export ke PDF** dengan menyusun ulang template resume pengguna (LaTeX, isi diganti struktur tetap) dan meng-compile via `pdflatex` di macOS (§16). TIDAK PERNAH menambah skill/pengalaman/angka di luar knowledge base. Uji mekanis anti-halusinasi (§7.2) atas Set C.
*DoD:* Set C menunjukkan halusinasi nol; setiap saran punya alasan + bukti; tinjauan per-item tanpa tombol "terima semua"; export PDF nonaktif sampai semua saran ditinjau. **Fitur ini tidak dikorbankan.**

**Phase 5 — integrasi Apple + REMINDER + WIDGET (bintang #2 + lulus challenge)**
Prioritas berurutan: (a) **widget layar utama + `MarkAsAppliedIntent`** (§17) — App Intent inti yang **memenuhi syarat challenge secara bermakna**, jangan dikorbankan; (b) `ScheduleApplyReminderIntent` + pengingat apply ke Reminders via EventKit (§13) — **ini bintang #2, dilindungi**; (c) **analisis dari layar screenshot lewat Share** ("Analyse with Jobell") dan `AnalyzeJobPostingIntent` via Shortcuts (Keputusan 6) — tambahan, bukan pengganti memilih dari Photos; (d) dynamic profiles; (e) Core Spotlight dan input URL (§14) — opsional, boleh dipotong.
*DoD:* widget menampilkan lowongan belum-di-apply dan tombol "tandai sudah apply" berfungsi dari home screen; pengingat apply bisa dibuat (dengan konfirmasi §13) dari hasil analisis.

**Fitur pendukung (fold in saat murah, bukan fase tersendiri):** feed ingestion (§11) dan pembacaan kelayakan visa. Kelayakan sudah jadi field ekstraksi sejak Phase 1, dan ditampilkan sebagai informasi, bukan filter (Keputusan 1). Feed boleh ditambahkan kapan saja setelah Phase 2 kalau ada waktu.

**Prioritas kalau waktu mepet:** lindungi tiga hal — (1) resume tailoring termasuk export PDF (Phase 4), (2) widget + satu App Intent untuk lulus challenge (Phase 5a), (3) reminder apply (Phase 5b). Eval yang paling penting untuk dijaga: **Set C (faktualitas resume / halusinasi nol)**, karena itu yang mengamankan fitur bintang. Yang dikorbankan lebih dulu: feed ingestion, Spotlight, input URL, intent tambahan, Handoff, dan elaborasi Set D kelayakan. Sistem yang terukur dan tidak lengkap lebih baik daripada sistem lengkap yang tidak terukur.

---

## 9. Aturan human-in-the-loop di UI

- Saran resume ditampilkan sebagai **dokumen resume utuh dengan anotasi di margin** (model Google Docs, §16), bukan kartu kalimat terisolasi — pengguna selalu melihat konteks dokumen penuh. Tiap anotasi punya alasan dan tautan bukti. Terima, tolak, atau edit per item. Tidak ada tombol "terima semua".

**Yang ditolak validator saran (Keputusan 4).** Satu saran ditolak utuh, tidak dilemahkan, kalau: tidak mengutip bukti; mengutip passage yang tidak ada; menambah nama teknologi atau angka yang tidak ada di bukti atau baris aslinya; menambah klaim kedudukan, kepemimpinan, atau skala (mis. *expert*, *led a team*, *scalable*) yang tidak ada di bukti atau baris aslinya; membahas hal lain dari baris aslinya (berbagi kurang dari 40% kata bermakna, diukur dua arah); menyerap sebagian besar isi baris lain; atau mengulang saran lain kata per kata. Set C mengukur halusinasi nama skill, dan laporannya juga mencantumkan setiap blokir jenis baru supaya blokir yang salah bisa dibaca manusia.
- **Edit manual** diizinkan: pengguna boleh menulis ulang `finalText` sendiri. Bagian yang ditulis sendiri ditandai berbeda ("tidak diverifikasi otomatis") dari bagian yang punya bukti terverifikasi — supaya pengguna sadar mana yang sudah dicek sistem. Kalau pengguna menulis klaim baru sendiri, itu haknya sebagai manusia; validator tidak memblokirnya (validator hanya mencegah **AI** mengarang), tapi penanda visual tetap ada.
- **Export PDF hanya aktif setelah semua saran ditinjau** — file final tidak bisa diunduh selagi masih ada saran `pending`. Ini menegakkan §0.5: dokumen final dibangun dari keputusan pengguna, bukan dari tebakan yang belum dilihat.
- Field ekstraksi yang tidak pasti ditandai dan bisa dikoreksi pengguna. Koreksi disimpan dan dipakai sebagai data eval tambahan.
- Setiap `filteredOut` menyertakan alasan (kutipan `eligibilitySignals`) dan bisa di-override pengguna.
- Widget "tandai sudah apply" (§17) mengubah data (`appliedAt`) langsung dari home screen — ini aksi kecil yang dapat dibatalkan (pengguna bisa menandai belum-apply lagi di aplikasi), jadi tidak butuh konfirmasi. Membuat pengingat (menulis ke Reminders) tetap butuh konfirmasi (§13).
- Tidak ada aksi jaringan tanpa persetujuan eksplisit saat itu juga.
- Aplikasi tidak pernah mengirim lamaran. Ini bukan keterbatasan teknis, ini keputusan desain, dan harus dinyatakan di UI.

---

## 10. Catatan implementasi

- Gunakan guided generation untuk setiap output terstruktur. Jangan meminta model mengeluarkan JSON sebagai teks lalu mem-parse-nya.
- Filter deterministik dijalankan sebelum LLM untuk hal yang memang deterministik: tipe pekerjaan, seniority, rentang gaji, tanggal. **Kelayakan visa adalah pengecualian** — ia disimpulkan LLM dari makna (§12), lalu hasil klasifikasinya dipakai sebagai gerbang deterministik di tier (§6). Jangan mengubah kelayakan jadi pencocokan kata kunci.
- Chunk dokumen berdasarkan batas semantik (per pengalaman, per proyek), bukan per jumlah karakter tetap. Bukti yang berguna berbentuk "proyek X memakai teknologi Y", dan itu rusak kalau dipotong sembarangan.
- Gunakan `iso8601` dan simpan timezone. Posting punya tanggal kedaluwarsa.
- Tangani kegagalan model secara eksplisit: guardrail yang menolak, context window yang penuh, OCR yang gagal. Tampilkan pesan yang jujur, jangan diam-diam mengembalikan hasil kosong. Cek ukuran context dan hitung token menggunakan API yang tersedia sebelum mengirim prompt panjang.
- Tulis test untuk validator bukti sebelum menulis prompt-nya.
- **Bahasa: v1 hanya bahasa yang didukung model on-device.** Draf awal brief ini meminta ekstraksi tahan campuran ID/EN. **Itu tidak bisa dijalankan** dan sudah dibuktikan pada korpus nyata: `SystemLanguageModel` hanya mendukung 23 bahasa, Bahasa Indonesia bukan salah satunya, dan model **menolak mentah-mentah** dengan `unsupportedLanguageOrLocale` — bukan menjawab dengan kualitas lebih rendah, melainkan tidak menghasilkan apa pun. Pada Set A pertama, 8 dari 15 lowongan gagal total karena ini.
  - Aturan v1: deteksi bahasa sebelum panggilan model apa pun, cocokkan dengan daftar `supportedLanguages` milik framework (jangan hardcode, supaya tetap benar kalau Apple menambah bahasa). Lowongan di luar daftar **ditolak dengan pesan jujur** yang menyebut bahasanya, bukan dibuang diam-diam dan bukan gagal dengan error mentah.
  - Deteksi tidak selalu yakin: pada korpus nyata ada posting Indonesia berskor 0.56 dan posting Inggris berskor 0.57, jadi tidak ada ambang yang memisahkan keduanya. Teks yang meragukan **tetap dicoba**, dan penolakan dari model sendiri ditangkap lalu dilaporkan dengan kalimat yang sama.
  - Lowongan di luar bahasa yang didukung **dihitung terpisah dari kegagalan** di laporan eval. Ia batasan model yang dinyatakan, bukan pipeline yang rusak, dan angkanya mengukur seberapa besar korpus nyata yang jatuh di luar v1.
  - Terjemahan on-device tetap jalur upgrade yang sah untuk versi berikutnya: `Translation` framework mendukung `id-Latn-ID` dan status `id → en` terbaca `supported`. **Tapi ia merusak §12**, karena `eligibilitySignals` akan berisi kutipan hasil terjemahan, bukan kalimat asli lowongan yang jadi dasar pengguna meng-override. Kalau ditempuh, teks asli wajib disimpan berdampingan.
  - Yang tetap berlaku dari aturan lama: skill kanonik (`normalizeSkill`) memakai nama Inggris sebagai bentuk baku.

---

## 11. Sumber lowongan (feed ingestion)

Gunakan hanya sumber yang menyediakan data terstruktur resmi. Tujuannya bukan mengumpulkan semua lowongan, tapi memberi pengguna aliran kandidat yang layak visa.

**Urutan prioritas:**

1. **RemoteOK** — feed JSON publik gratis di `https://remoteok.com/api` dan RSS di `/remote-jobs.rss`, bisa difilter per tag (`?tag=python`, `?tags=dev,ml`), tanpa autentikasi. Titik awal utama.
2. **We Work Remotely** — RSS per kategori.
3. **Remotive** — API publik.
4. **ATS JSON endpoint (opsional, pengaya)** — untuk perusahaan remote-first yang memakai Greenhouse (`boards-api.greenhouse.io/v1/boards/{company}/jobs`) atau Lever. Kumpulkan daftar perusahaan target, jangan crawl seluruh internet.

**Kewajiban atribusi RemoteOK:** dengan memakai feed RemoteOK, kamu terikat secara legal untuk mencantumkan RemoteOK sebagai sumber dan menautkan balik ke URL lowongan asli dengan link langsung tanpa redirect. Simpan `apply_url` apa adanya dan tampilkan atribusi di UI. Ini syarat, bukan opsi.

**Jangan** membangun di atas LinkedIn, Indeed, atau Glassdoor. Bukan soal legal semata — mereka melawan balik secara teknis (konten via JavaScript, rate limit, deteksi pola) dan akan menghabiskan waktumu melawan pertahanan mereka alih-alih membangun AI.

Tiap sumber adalah connector independen yang menormalisasi ke `JobExtraction` yang sama. Menambah sumber baru tidak boleh mengubah kode di hilir.

**Cara dipicu (Keputusan 7):** tombol "Cari lowongan baru", bukan tugas berkala. Feed diambil, disaring murah dengan kata kunci pengguna (AI/ML Engineer, Applied AI Engineer, Data Scientist / Data Analyst, dan yang berkaitan), lalu ditampilkan sebagai daftar. Model hanya menganalisis lowongan yang dipilih pengguna: satu analisis butuh ~11 detik, jadi menganalisis semua hasil feed membuang waktu dan baterai. Lowongan tidak disaring berdasarkan kelayakan (Keputusan 1).

---

## 12. Klasifikasi kelayakan visa — fitur inti

Ini masalah nyata yang memicu proyek ini: pengguna berulang kali membuang waktu pada lowongan yang ternyata butuh izin kerja negara lain. Mendeteksi ini otomatis adalah nilai jual utama aplikasi, dan ini pekerjaan AI yang sesungguhnya — bukan pencocokan kata kunci.

```swift
enum WorkEligibility {
    case openWorldwide            // menerima kandidat dari mana saja; sering via kontraktor/EOR
    case worldwideWithConstraints // global tapi ada syarat timezone atau pengecualian negara sanksi
    case regionLocked             // "Remote EMEA/US/LATAM" dst — cek apakah Indonesia tercakup
    case needsWorkAuthorization   // butuh hak kerja negara tertentu — INI yang membuang waktu pengguna
    case unclear                  // posting tidak menyebut — jangan ditebak
}
```

**Aturan klasifikasi:**

- **Simpulkan dari makna seluruh deskripsi, bukan dari kata kunci.** Keramahan global sering tidak memakai kata "worldwide": "we hire anywhere", "open to international applicants", "we work with contractors around the world", "employer of record provided", atau daftar negara tim yang tersebar. Pembatasan sering tersembunyi jauh di badan teks: "must be authorized to work in the US", "eligibility to work in the EU required".
- **Sinyal pembatas menang atas sinyal ramah.** Kalau sebuah posting menulis "remote worldwide" di judul tapi ada "US work authorization required" di deskripsi, hasilnya `needsWorkAuthorization`. Syarat izin kerja yang konkret selalu mengalahkan bahasa pemasaran yang ramah.
- **Selalu simpan kutipan kalimat** yang mendasari klasifikasi ke `eligibilitySignals`. Ini memberi pengguna dasar untuk meng-override, dan memberimu data untuk mengaudit kesalahan model.
- **Untuk pengguna ini, bacaan ditampilkan, bukan dipakai menyaring** (Keputusan 1). Aplikasi menampilkan satu kalimat biasa (mis. *"Hires only from US"*), kutipan kalimat aslinya, dan catatan bahwa bacaan ini sering salah sehingga kutipanlah yang dipegang. Kutipan tidak ditampilkan di bawah bacaan `unclear`, karena tidak ada yang didukungnya. Pengguna yang memutuskan layak dikejar atau tidak.
- **Klaim kelayakan bukan temuan kalau tahapnya ditolak.** Kalau guardrail on-device menolak membaca bagian ini, tampilkan peringatan bahwa bagian izin kerja tidak pernah dibaca; jangan tampilkan sebagai "tidak ada syarat".
- **Aturan "Indonesia tercakup" untuk `regionLocked`:** anggap tercakup bila region yang disebut adalah salah satu dari — APAC, Asia-Pacific, Asia, Southeast Asia, SEA, ASEAN, "Asia timezones", atau menyebut Indonesia secara eksplisit. Anggap **tidak** tercakup bila region-nya EMEA, EU/Europe, Americas, US/North America, LATAM, UK, atau sejenisnya. Kalau region disebut tapi ambigu apakah Indonesia masuk, jatuhkan ke `unclear`, jangan menebak lolos.
- **Visa sponsorship** adalah kasus khusus yang bernilai bagi pengguna: kalau posting menawarkan sponsorship secara eksplisit, jangan buang walau ia menyebut lokasi tertentu — tandai `worldwideWithConstraints` dengan sinyal "sponsorship offered".

**Kenapa ini bukan pengecekan deterministik:** justru karena sinyalnya tersirat, menipu, dan tersebar di seluruh teks, filter ini harus LLM yang membaca makna. Kalau bisa diselesaikan dengan `if "worldwide" in text.lower()`, ini bukan proyek AI. Set D di §7 ada khusus untuk membuktikan filter ini menang atas pendekatan kata kunci.

---

## 13. Pengingat apply lewat Reminders — fitur bintang #2

Fitur bintang #2 (dilindungi, lihat §8). Menutup lingkaran dari "menemukan lowongan" ke "benar-benar apply tepat waktu" — menjawab langsung masalah pengguna yang sering kelewat peluang. Dikerjakan di Phase 5 bersama widget dan App Intent.

**Alur:** setelah sebuah lowongan dianalisis, pengguna bisa memicu `ScheduleApplyReminderIntent`. Aplikasi membuat pengingat di **Reminders** (bukan Calendar — ini tugas ber-tenggat yang bisa dicentang, bukan acara ber-slot-waktu) via EventKit, memuat nama perusahaan, judul posisi, tautan apply, dan tenggat.

**Pola pengingat:** dukung pilihan cepat "H-3" dan "H-1" sebelum tenggat, plus opsi "manual" untuk tanggal bebas (lihat mockup §19). Reminders mendukung alert sebelum jatuh tempo, jadi ini natural.

**Aturan yang mengikat:**

- **Tenggat sering tidak ada.** Banyak lowongan remote bersifat rolling tanpa tanggal tutup, jadi `applyDeadline` akan sering `nil`. Kalau ada, pakai. Kalau tidak ada, tawarkan pengguna menetapkan pengingat manual (mis. "ingatkan 3 hari lagi"). **Jangan pernah mengarang tanggal tenggat** — ini pelanggaran langsung prinsip §0.1.
- **Wajib konfirmasi.** Menulis ke Reminders adalah aksi yang mengubah data di luar aplikasi. Sesuai §0.5 dan §9, tampilkan layar konfirmasi "Buat pengingat ini?" sebelum menulis. Jangan diam-diam menambah entri.
- **Izin.** Minta izin akses Reminders lewat EventKit saat pertama dipakai, dan tangani penolakan izin dengan pesan yang jelas, bukan diam.

---

## 14. Input URL (opsional)

Pengguna menempel tautan lowongan; aplikasi mengambil dan mengekstrak isinya. **Opsional dan boleh dipotong** — bukan karena tidak berguna, tapi karena untung-ruginya tidak sebanding dengan usaha, dan screenshot selalu bisa jadi pengganti.

**Kenapa opsional:**
- Mengambil isi halaman web berarti membersihkan HTML penuh menu, iklan, skrip untuk menemukan deskripsi lowongan — rewel dan gampang gagal, dan ini pekerjaan parsing, bukan AI.
- Situs besar (LinkedIn, Indeed) memuat isi lowongan lewat JavaScript, sehingga HTML mentah sering datang kosong. Justru untuk situs yang paling ingin dipakai, URL sering tidak berfungsi.
- Tidak ada lowongan yang jadi tak-terjangkau tanpa URL: kalau URL gagal, pengguna screenshot, dan screenshot selalu berhasil karena menangkap yang terlihat di layar.

**Kalau tetap diimplementasikan:**
- `fetchJobURL` mengambil HTML lalu mengekstrak konten utama (mis. lewat heuristik keterbacaan), bukan mengirim seluruh HTML mentah ke model.
- Bersihkan parameter pelacakan di URL (`?utm_...`, `?ref=...`) boleh — bagian inti tautan tetap utuh. **Jangan** memakai URL-shortener (bit.ly dsb.) sebagai input; itu menunjuk ke perantara dan bisa gagal diambil.
- Kalau ekstraksi URL menghasilkan teks kosong atau terlalu pendek, jangan diam-diam melanjutkan — beri tahu pengguna dan sarankan screenshot.
- Tunduk pada §0.4: pengambilan URL adalah panggilan jaringan; tidak mengunggah data pribadi pengguna, hanya mengambil halaman publik.

---

## 15. Alat pelabelan lokal

Sebelum melabeli Set A dan Set D, bangun alat anotasi kecil supaya pelabelan cepat dan minim salah ketik. Ini juga tooling internal yang wajar diceritakan saat interview.

**Bentuk:** aplikasi lokal sederhana (boleh SwiftUI, boleh web lokal) — screenshot tampil di satu sisi, form isian di sisi lain. Pengguna melihat gambar, mengisi field, klik "simpan & berikutnya", lanjut ke gambar berikutnya. Output berupa satu file CSV/JSON dengan satu baris per screenshot.

**Field form** mengikuti skema §4: `title`, `company`, `salaryMin`, `salaryMax`, `currency`, `workplaceType`, `remoteScope`, `country`, `eligibility`, `applyDeadline`, plus daftar `requiredSkills`. Untuk Set D, `eligibility` adalah field utama. Catatan: `remoteScope` tetap dilabeli (field ini tetap tampil di UI aplikasi), tapi harness tidak menyertakannya dalam perhitungan akurasi (§7.2) — jangan bingung kalau laporan eval tidak menampilkan skor untuk field ini.

**Aturan yang mengikat:**
- **Field berenum pakai dropdown, bukan teks bebas.** `eligibility`, `workplaceType`, `remoteScope`, `seniority`, `employmentType` dipilih dari nilai enum yang persis sama dengan kode (§4, §12). Ini mencegah salah ketik yang diam-diam merusak perhitungan akurasi.
- **Sel kosong = "tidak disebut di lowongan", dan itu label yang valid.** Jangan memaksa pengguna mengisi field yang memang tidak ada di posting; kosong adalah ground truth "notFound".
- **Alat tidak boleh mengisi otomatis pakai AI.** Tidak ada pra-isi dari OCR atau LLM. Keputusan label datang dari mata pengguna; kalau AI yang mengisi, eval jadi "model mengecek dirinya sendiri" dan tidak membuktikan apa pun. Alatnya sengaja bodoh; pengguna otaknya.
- **Bisa dilanjut sebagian.** Simpan progres supaya pengguna bisa melabeli 10–15 dulu, berhenti, dan lanjut nanti tanpa kehilangan hasil. Melabeli 50 sekali duduk melelahkan dan menurunkan kualitas di baris-baris akhir.

**Output** dari alat ini adalah input langsung ke eval harness (§7). Format kolom harus cocok dengan yang dibaca harness, supaya tidak ada langkah konversi manual di antaranya.

---

## 16. Resume tailoring — fitur bintang #1 (detail)

Fitur bintang utama. Menyesuaikan resume pengguna ke sebuah lowongan, berbasis bukti, dengan pengguna memegang kendali penuh atas kata-kata akhir. Tiga lapis: saran → tinjau/edit → export.

### 16.1 Tampilan: dokumen utuh dengan anotasi di margin (bukan kartu lepas)

Tinjauan resume ditampilkan seperti Google Docs: **dokumen resume utuh** di tengah, dengan bagian yang punya saran ditandai (highlight), dan **kartu saran mengambang di margin** sejajar dengan baris yang dirujuknya (`Suggestion.anchorRange`). Alasan: pengguna harus selalu melihat konteks dokumen penuh — bagaimana rupa resume setelah semua perubahan — bukan menyetujui kalimat lepas satu per satu tanpa gambaran keseluruhan. Ini juga jujur terhadap hasil akhir, yang berupa dokumen utuh.

Catatan teknis: menyejajarkan anotasi persis dengan barisnya (dengan panjang teks bervariasi, dua platform) adalah tantangan layout nyata, bukan CSS sepele. Rencanakan sejak awal; jangan anggap remeh.

### 16.2 Tinjau: terima / tolak / edit manual

Tiap saran punya empat status (`Suggestion.status`, §3):
- `pending` — belum ditinjau. Export terkunci selama masih ada yang pending.
- `accepted` — saran AI diterima apa adanya. `finalText` = `proposedText`.
- `rejected` — kalimat asli dipertahankan. `finalText` = `originalText`.
- `editedManual` — pengguna menulis sendiri `finalText`. **Ditandai berbeda di UI** ("ditulis sendiri, tidak diverifikasi otomatis").

Aturan faktualitas yang halus tapi penting: validator bukti (§6, §0.1) mencegah **AI** mengarang skill. Ia **tidak** memblokir pengguna yang menulis klaim sendiri lewat edit manual — itu hak pengguna atas resume-nya sendiri. Yang wajib: bagian editedManual selalu ditandai visual berbeda dari bagian terverifikasi, supaya pengguna tetap sadar mana yang sudah dicek sistem. Tidak ada tombol "terima semua".

### 16.3 Export: template LaTeX, isi diganti, struktur tetap

Setelah semua saran ditinjau, pengguna bisa export PDF. Pendekatan **B (aman)**, bukan menyusun ulang LaTeX dari nol:
- Pengguna menyediakan resume LaTeX-nya sebagai **template** sekali (`ResumeTemplate`, §3).
- Saat export, sistem hanya **mengganti isi teks** di slot yang sudah ada (mis. isi tiap `\resumeItem{...}`) dengan `finalText` yang sudah disetujui — **tanpa menyentuh sintaks/struktur LaTeX** di sekitarnya. Model tidak mengarang ulang dokumen; ia menyisipkan teks yang sudah disetujui ke struktur yang sudah ada.
- Compile ke PDF via mesin LaTeX yang terpasang (`tectonic`, `pdflatex`, `xelatex`, atau `lualatex`) sebagai proses eksternal — **hanya di macOS**. iOS tidak menjalankan proses command-line, jadi export PDF adalah fitur macOS. Tinjau resume juga hanya di macOS (Keputusan 5). Ini konsisten dengan §18: iOS menangkap, macOS mengerjakan.
- Pengguna tanpa file `.tex` (resume PDF) mendapat template LaTeX bawaan; Mac tanpa mesin LaTeX jatuh ke renderer bawaan (Core Text), dengan keterangan di layar.
- Kalau compile gagal (sintaks rusak), tampilkan error jujur dan jangan hasilkan PDF cacat diam-diam.

Alasan pendekatan B: model on-device kecil (~3B) rawan merusak sintaks LaTeX yang kaku kalau menyusun dari nol — satu kurung hilang, dokumen gagal compile. Mengganti hanya isi teks jauh lebih aman dan tetap patuh §0.1.

---

## 17. Widget + App Intent — cara memenuhi challenge secara bermakna

Ini yang memenuhi syarat "custom App Intents" di challenge, dan sekaligus fitur berguna sehari-hari — bukan formalitas.

**Kenapa widget, bukan Siri tanya-jawab:** App Intent hanya bernilai kalau dipicu dari **luar** aplikasi. Tombol di dalam aplikasi tidak perlu App Intent (cukup fungsi Swift). Siri tanya-jawab kompleks ("lowongan apa yang belum aku apply") rewel dan rapuh. Widget interaktif adalah pintu luar yang andal **dan** berguna tiap hari.

**Yang dibangun:**
- **WidgetKit** menampilkan (pasif) daftar lowongan dengan `appliedAt == nil` (belum di-apply), diurutkan deadline terdekat. Lowongan tanpa deadline ditampilkan di bagian terpisah (jangan mengarang tanggal, §13).
- **`MarkAsAppliedIntent`** (App Intent) dijalankan oleh **tombol "tandai sudah apply"** di tiap baris widget. Ditekan langsung dari home screen → `markAsApplied` set `appliedAt` → widget refresh. Tanpa membuka aplikasi.

**Pembagian tampilan vs aksi:** tampilan = WidgetKit; tombol = App Intent. Keduanya perlu ada — widget yang cuma menampilkan tanpa tombol belum memenuhi syarat App Intents.

**Penyimpanan bersama:** widget berjalan di proses terpisah dari aplikasi, jadi butuh akses data lewat App Group / kontainer SwiftData yang sama. Siapkan ini saat membangun widget.

**Reminder (§13) vs widget:** beda peran, keduanya ada. Reminder = notifikasi aktif yang mengetuk sebelum deadline. Widget = tampilan pasif + aksi cepat saat pengguna melihat home screen. Saling melengkapi, bukan menggantikan.

---

## 18. Sinkron lintas perangkat (opsional, iCloud pribadi)

Aplikasi menargetkan iOS dan macOS dari satu basis kode, dan validator yang sama berjalan di keduanya. Pembagiannya berdasarkan jenis pekerjaan (Keputusan 5):

- **iPhone — tangkap dan putuskan.** Screenshot lowongan dari Instagram/LinkedIn (dari Photos di dalam aplikasi, atau Share langsung dari layar screenshot), analisis, cocokkan dengan dokumen, baca kelayakan, pengingat, widget.
- **Mac — tulis.** Tinjau resume di dokumen utuh dan export PDF. Mac juga bisa menangkap dan menganalisis lowongan (tempel teks atau URL), karena kadang lowongan ditemukan di desktop.

Sinkron menjembatani keduanya. Tanpa sinkron, alur iPhone tetap lengkap, tapi lowongan yang ditangkap di iPhone harus dianalisis ulang di Mac sebelum tailoring, dan dokumen harus ditambahkan di kedua perangkat. Jadi "opsional" di sini berarti **default mati dan dikontrol pengguna**, bukan tidak penting: untuk alur tangkap-di-iPhone-tulis-di-Mac, sinkron adalah jembatannya. Pengingat tidak butuh sinkron aplikasi ini: ia ditulis ke Reminders, yang sudah tersinkron lewat iCloud milik pengguna.

**Mekanisme:** SwiftData + CloudKit private database. Data tersimpan di iCloud pribadi pengguna (terenkripsi, hanya pengguna yang akses), bukan server pihak ketiga. Bukan AirDrop (itu berbagi manual satu-kali, bukan sinkron) dan bukan iCloud Drive.

**Aturan:**
- **Default mati; on-device penuh tanpa sinkron.** Aplikasi harus berfungsi lengkap tanpa sinkron sama sekali. Sinkron adalah lapisan opsional, bukan fondasi — jangan jadikan blocker untuk fitur bintang atau challenge.
- **Pengguna yang mengontrol.** Toggle di setelan untuk menyalakan/mematikan sinkron; default mati, dinyalakan sendiri oleh pengguna secara sadar (bukan otomatis saat instalasi). Ini poin human-centered nyata (User Agency + Privacy) — bagus untuk cerita CBL/demo.
- **Screenshot tidak disinkron.** Setelah OCR, simpan teks hasilnya saja. Gambar mentah lokal saja (atau dibuang), supaya pemakaian kuota iCloud ringan — data lowongan+analisis sebagian besar teks, kecil.
- **Handoff (bonus):** kalau mudah, dukung Handoff untuk melanjutkan melihat lowongan dari iOS ke macOS saat berdekatan. Pelengkap, bukan wajib; paling awal dikorbankan kalau waktu sempit.
- **Prasyarat:** akun Apple Developer berbayar (tersedia). CloudKit capability diaktifkan di Xcode; container dikonfigurasi; SwiftData memakai konfigurasi CloudKit.

**Timing:** urusan Phase 2 ke atas (penyimpanan), bukan Phase 1. Bangun store lokal dulu, tambahkan lapisan CloudKit setelahnya. Ini fitur pendukung; tidak pernah mendahului DoD fitur bintang.

---

## 19. Referensi UI (dari Lo-Fi Prototype)

Bentuk layar sudah dirancang di Lo-Fi Prototype. Ini panduan struktur, bukan gaya final — ikuti frontend-design skill untuk detail visual.

**iOS (aplikasi penuh, layar sempit):**
- **Widget layar utama** (§17): daftar "belum di-apply" 2–3 baris, tiap baris nama + deadline + tombol "tandai selesai". Lowongan tanpa deadline ditandai "tanpa deadline", bukan tanggal karangan.
- **Tambah lowongan:** area pilih beberapa screenshot + tombol "tempel teks" + "daftar publik". Catatan bahwa carousel panjang digabung otomatis. Jalan tambahan: Share dari layar screenshot → "Analyse with Jobell" (Keputusan 6).
- **Hasil analisis:** judul + perusahaan; peringatan (lowongan sudah tutup, tahap yang ditolak guardrail, requirement yang dibuang karena tidak ada di lowongan); kelayakan sebagai kalimat + kutipan, bukan badge penyaring (Keputusan 1); ringkasan perbandingan dengan dokumen ("N requirements: X shown, Y not shown, Z yours to judge"); tombol Track.
- **Tidak ada tinjau resume** (Keputusan 5). Hasil analisis diakhiri keterangan bahwa resume disesuaikan di Mac.
- **Konfirmasi pengingat** (§13): pilihan H-3/H-1/manual, peringatan bila deadline tidak tertulis, tombol Pasang/Batal.

**macOS (aplikasi penuh, layout desktop dengan sidebar):**
- **Sidebar navigasi:** Semua lowongan · Tambah lowongan · Belum di-apply · Dokumen saya.
- **Semua lowongan:** daftar dengan tier, status apply, deadline, aksi cepat (analisis / sesuaikan resume). Tidak ada lowongan yang dimudarkan atau disembunyikan karena kelayakan; bacaan kelayakan tampil sebagai keterangan (Keputusan 1).
- **Tambah lowongan:** drag-and-drop screenshot + tempel teks + daftar publik.
- **Detail analisis:** breakdown skill dengan bukti per skill; kelayakan visa menampilkan kutipan kalimat pendukung (`eligibilitySignals`).
- **Tinjau resume (§16.1):** tiga kolom — daftar lowongan | dokumen resume utuh (dengan highlight pada bagian bersaran) | anotasi di margin sejajar barisnya. Tiap anotasi: terima/tolak/edit. Status accepted (hijau), editedManual (aksen, "tidak diverifikasi"), rejected (merah, memudar), pending. Progress "N dari M ditinjau". Tombol Export PDF nonaktif sampai semua ditinjau.

Prinsip lintas platform: satu basis kode dan validator yang sama (§18). Tinjau resume dan export PDF hanya macOS (Keputusan 5).
