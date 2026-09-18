import Foundation
import Testing
@testable import JobellKit

/// Reported by the user: an English UNDP posting shared from Instagram was refused as Indonesian
/// at 99%. Reproduced: the detector is swayed by what comes first, and the same text read English
/// 0.99 with Instagram's Indonesian interface after the posting and Indonesian 1.00 with it before.
/// On set A's own screenshots, four postings that are 87-100% English - LOKER 3, 4, 9 and 10 - had
/// been excluded as out of the model's languages the same way.
@Suite("Language share")
struct LanguageShareTests {
    let posting = """
    The United Nations Development Programme is opening a remote internship for students.
    This opportunity allows participants to contribute to global development work while gaining experience.
    The duration of the Internship is 3 months. Interns will receive a stipend between $200 to $500.
    Summary
    • Country: Remote
    • Host: United Nations Development Program
    • Undergraduate students in their final year or recent graduates are welcome to apply
    • Proficiency in written and spoken English is required for this position
    """
    let instagram = """
    undp.internship Disukai oleh temanmu dan 3.676 lainnya
    Lihat semua 169 komentar dari pengikut akun ini
    Ikuti untuk info beasiswa dan magang terbaru setiap hari
    2 hari yang lalu
    169
    """

    @Test("an English posting under Indonesian interface text is readable")
    func englishUnderIndonesianChromeIsReadable() {
        let assessment = LanguageGate.assess(instagram + "\n" + posting)
        #expect(assessment.isReadable)
        #expect(assessment.supportedShare > 0.5)
    }

    /// Only confidently Indonesian lines of some length are candidates to set aside, and only if the
    /// model refuses the whole text.
    @Test("the Indonesian interface lines are the ones set aside if the model refuses")
    func candidatesAreTheChrome() {
        let assessment = LanguageGate.assess(instagram + "\n" + posting)
        #expect(assessment.unsupportedLines.contains { $0.contains("Ikuti untuk info beasiswa") })
        #expect(!assessment.unsupportedLines.contains { $0.contains("United Nations") })
        let reduced = LanguageGate.removing(assessment.unsupportedLines, from: instagram + "\n" + posting)
        #expect(!reduced.contains("Ikuti untuk info beasiswa"))
        #expect(reduced.contains("Interns will receive a stipend"))
        // Short lines are never judged, so a count or a single word stays.
        #expect(reduced.contains("169"))
    }

    @Test("a posting written in Indonesian is still refused")
    func indonesianPostingIsRefused() {
        let indonesian = """
        Kami sedang mencari kandidat untuk posisi AI Engineer yang akan bekerja di kantor Surabaya.
        Persyaratan: pendidikan minimal S1 Teknik Informatika atau jurusan yang berhubungan.
        Memiliki pengalaman minimal dua tahun dalam membangun model pembelajaran mesin.
        Mampu bekerja sama dalam tim dan berkomunikasi dengan baik kepada rekan kerja.
        Kirimkan lamaran dan portofolio Anda paling lambat akhir bulan ini melalui email.
        """
        let assessment = LanguageGate.assess(indonesian)
        #expect(!assessment.isReadable)
        #expect(assessment.mainUnsupportedLanguage == "Indonesian")
    }

    /// Short or unidentifiable text falls back to judging the whole, as before.
    @Test("text with nothing long enough to judge by line falls back to the whole")
    func shortTextFallsBack() {
        #expect(LanguageGate.assess("Python\nSQL\nRemote").isReadable)
    }
}
