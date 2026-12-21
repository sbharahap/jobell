import Testing
import Foundation
@testable import JobellKit

@Suite("Resume paginator")
struct ResumePaginatorTests {
    @Test("an empty document produces one empty page")
    func emptyDocument() {
        let doc = ResumeDocument(name: "Test", contactLines: [], sections: [])
        let pages = ResumePaginator.paginate(doc)
        #expect(pages.count == 1)
        #expect(pages[0].pageNumber == 1)
        #expect(pages[0].totalPages == 1)
        #expect(pages[0].isFirstPage)
        #expect(pages[0].sections.isEmpty)
    }

    @Test("a short resume produces a single page")
    func shortResumeSinglePage() {
        let doc = ResumeDocument(
            name: "Satria",
            contactLines: ["test@example.com"],
            sections: [
                .init(title: "SUMMARY", blocks: [.paragraph("Short summary.")]),
                .init(title: "SKILLS", blocks: [.labelled(label: "Languages", value: "Swift, Python")]),
            ]
        )
        let pages = ResumePaginator.paginate(doc)
        #expect(pages.count == 1)
        #expect(pages[0].sections.count == 2)
        #expect(pages[0].totalPages == 1)
    }

    @Test("Satria resume parses into exactly 2 pages with Projects on Page 2")
    func satriaResumeSplits() {
        let texURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("datasets/templates/resume.tex")

        guard let tex = try? String(contentsOf: texURL, encoding: .utf8) else {
            Issue.record("could not read datasets/templates/resume.tex")
            return
        }

        let doc = LaTeXResumeParser().parse(tex)
        let pages = ResumePaginator.paginate(doc)

        #expect(pages.count == 2)
        #expect(pages[0].totalPages == 2)
        #expect(pages[0].pageNumber == 1)
        #expect(pages[0].isFirstPage)
        #expect(pages[1].pageNumber == 2)
        #expect(!pages[1].isFirstPage)

        let page1Titles = pages[0].sections.map(\.title)
        let page2Titles = pages[1].sections.map(\.title)

        // Page 1 should contain SUMMARY, TECHNICAL SKILLS, WORK EXPERIENCE, INTERNATIONAL PUBLICATION, EDUCATION
        #expect(page1Titles.contains("SUMMARY"))
        #expect(page1Titles.contains("TECHNICAL SKILLS"))
        #expect(page1Titles.contains("WORK EXPERIENCE"))
        #expect(page1Titles.contains("INTERNATIONAL PUBLICATION"))
        #expect(page1Titles.contains("EDUCATION"))

        // Page 2 should contain PROJECTS and CERTIFICATIONS
        #expect(page2Titles.contains("PROJECTS"))
        #expect(page2Titles.contains("CERTIFICATIONS"))
        #expect(!page1Titles.contains("PROJECTS"))
    }

    @Test("a massive section splits across pages with continuation flag")
    func massiveSectionSplits() {
        let bullets = (1...40).map {
            ResumeDocument.Bullet(slotID: "item-\($0)", text: "This is a detailed bullet describing major technical achievements and metrics \($0) with extensive elaboration.")
        }
        let section = ResumeDocument.Section(
            title: "MASSIVE EXPERIENCE",
            blocks: [
                .entry(ResumeDocument.Entry(heading: "Engineer", bullets: bullets))
            ]
        )
        let doc = ResumeDocument(name: "Long User", contactLines: [], sections: [section])
        let pages = ResumePaginator.paginate(doc)
        #expect(pages.count > 1)
        #expect(pages[0].sections.first?.isContinuation == false)
        #expect(pages[1].sections.first?.isContinuation == true)
    }

    @Test("Satria PDF resume parses into exactly 2 pages with Projects on Page 2")
    func satriaPDFResumeSplits() throws {
        let pdfURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("datasets/documents/Satria_Baladewa_Harahap_AI_Engineer_Resume.pdf")

        let text = try DocumentIngestor().extractText(from: pdfURL)
        let links = DocumentIngestor.extractLinks(from: pdfURL)
        let doc = PlainTextResumeParser().parse(text, links: links).document
        let pages = ResumePaginator.paginate(doc)
        #expect(pages.count == 2)
        #expect(pages[0].pageNumber == 1)
        #expect(pages[0].sections.map(\.title).contains("SUMMARY"))
        #expect(pages[0].sections.map(\.title).contains("EDUCATION"))
        #expect(pages[1].pageNumber == 2)
        #expect(pages[1].sections.map(\.title).contains("PROJECTS"))
        #expect(pages[1].sections.map(\.title).contains("CERTIFICATIONS"))
    }
}

