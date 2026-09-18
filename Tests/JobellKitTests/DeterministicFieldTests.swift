import Testing
@testable import JobellKit

@Suite("Salary extraction")
struct SalaryTests {
    @Test("reads a plain range")
    func plainRange() {
        let (min, max, currency) = DeterministicExtractor.salaryRange(in: "$120,000 - $160,000 USD")
        #expect(min == 120_000)
        #expect(max == 160_000)
        #expect(currency == "USD")
    }

    @Test("expands the k suffix")
    func kSuffix() {
        let (min, max, _) = DeterministicExtractor.salaryRange(in: "We pay 120k-160k depending on level")
        #expect(min == 120_000)
        #expect(max == 160_000)
    }

    @Test("reads Indonesian rupiah written with dot separators")
    func rupiah() {
        let (min, max, currency) = DeterministicExtractor.salaryRange(in: "Gaji Rp 15.000.000 - 20.000.000 per bulan")
        #expect(min == 15_000_000)
        #expect(max == 20_000_000)
        #expect(currency == "IDR")
    }

    /// Brief 4: a missing salary is a valid answer. Inventing one would be worse than nothing.
    @Test("a posting with no salary yields nothing")
    func absent() {
        let (min, max, _) = DeterministicExtractor.salaryRange(in: "Competitive compensation and equity.")
        #expect(min == nil)
        #expect(max == nil)
    }

    @Test("year and experience ranges are not salaries", arguments: [
        "Founded 2019 - 2023 we grew tenfold",
        "3 - 5 years of experience required",
    ])
    func notASalary(_ text: String) {
        let (min, max, _) = DeterministicExtractor.salaryRange(in: text)
        #expect(min == nil)
        #expect(max == nil)
    }
}

@Suite("Deadline extraction")
struct DeadlineTests {
    @Test("reads a date tied to applying", arguments: [
        "Applications close on 2026-03-14.",
        "Apply by 14 March 2026.",
        "Application deadline: March 14, 2026",
    ])
    func present(_ text: String) {
        #expect(DeterministicExtractor.deadline(in: text) == "2026-03-14")
    }

    /// Brief 13: most remote postings roll. A date lying around in the text is not a deadline,
    /// and guessing one would breach brief 0.1.
    @Test("an unrelated date is not treated as a deadline", arguments: [
        "This role is open until filled.",
        "Our Series B closed on 2025-01-09.",
        "Start date is flexible.",
    ])
    func absent(_ text: String) {
        #expect(DeterministicExtractor.deadline(in: text) == nil)
    }
}

@Suite("Source grounding")
struct SourceGroundingTests {
    let posting = "Senior Backend Engineer at Northwind Labs. We work in Python and PostgreSQL."

    @Test("a value copied from the posting is confirmed")
    func confirmed() {
        #expect(SourceGrounding.forQuotedValue("Senior Backend Engineer", in: posting) == .confirmed)
    }

    @Test("punctuation and case differences still count as confirmed")
    func normalised() {
        #expect(SourceGrounding.forQuotedValue("northwind labs", in: posting) == .confirmed)
    }

    /// OCR mangles a character or two. That should read as a slightly weaker match, not as
    /// a fabrication.
    @Test("a near miss from OCR degrades to likely rather than unclear")
    func ocrNearMiss() {
        #expect(SourceGrounding.forQuotedValue("Senior Backend Engineer at Northwnd", in: posting) == .likely)
    }

    @Test("a value that is not in the posting is unclear")
    func invented() {
        #expect(SourceGrounding.forQuotedValue("Staff Machine Learning Scientist", in: posting) == .unclear)
    }

    @Test("an empty value is notFound, which is a valid answer")
    func empty() {
        #expect(SourceGrounding.forQuotedValue(nil, in: posting) == .notFound)
        #expect(SourceGrounding.forQuotedValue("   ", in: posting) == .notFound)
    }

    @Test("invented signals are dropped before the user ever sees them")
    func signalsFiltered() {
        let kept = SourceGrounding.keepGroundedSignals(
            ["We work in Python and PostgreSQL.", "We sponsor visas for everyone."],
            in: posting
        )
        #expect(kept == ["We work in Python and PostgreSQL."])
    }
}

@Suite("Salary period")
struct SalaryPeriodTests {
    @Test("reads the period the posting writes", arguments: [
        ("$141K/yr - $184K/yr", SalaryPeriod.yearly),
        ("120,000 - 160,000 USD per year", SalaryPeriod.yearly),
        ("Salary: 90,000 - 110,000 annually", SalaryPeriod.yearly),
        ("Rp 15.000.000 - 20.000.000 per bulan", SalaryPeriod.monthly),
        ("Gaji 8.000.000 - 12.000.000 / bulan", SalaryPeriod.monthly),
        ("$45 - $60 per hour", SalaryPeriod.hourly),
        ("$50-$70/hr", SalaryPeriod.hourly),
    ])
    func period(_ text: String, _ expected: SalaryPeriod) {
        #expect(DeterministicExtractor.salaryPeriod(in: text) == expected)
    }

    /// A figure with no stated period stays unspecified. Assuming yearly would silently
    /// turn an Indonesian monthly salary into an impossible number.
    @Test("a period that is not written is not guessed")
    func unstated() {
        #expect(DeterministicExtractor.salaryPeriod(in: "Salary range 120,000 - 160,000") == .unspecified)
    }

    @Test("no salary means no period")
    func noSalary() {
        let fields = DeterministicExtractor.extract(from: "Competitive pay, reviewed annually.")
        #expect(fields.salaryMin == nil)
        #expect(fields.salaryPeriod == .unspecified)
    }
}

/// Currency is regex-extracted, so it is the one field no validator second-guesses. Set A, 40
/// scored postings, put it at 0.275: in 20 postings it reported a currency where no salary was
/// stated at all, and in others it reported EUR for a dollar salary. Both came from here.
@Suite("Currency extraction")
struct CurrencyExtractionTests {
    /// A currency on its own describes no salary. Returning one made "EUR" appear on postings
    /// that state no pay whatsoever (brief 0.1).
    @Test("no salary figure means no currency")
    func noSalaryNoCurrency() {
        let (min, _, currency) = DeterministicExtractor.salaryRange(
            in: "We are a European team paying competitive salaries in USD.")
        #expect(min == nil)
        #expect(currency == nil)
    }

    /// The measured EUR fault: "neural" contains the letters E-U-R, and codes were searched as
    /// substrings of the whole page before symbols were checked at all.
    @Test("a currency code inside another word is not a currency")
    func codeInsideAWordIsIgnored() {
        let (_, _, currency) = DeterministicExtractor.salaryRange(
            in: "Build neural ranking models for an academic decade. Pay: $150,000 - $190,000.")
        #expect(currency == "USD")
    }

    /// The currency that counts is the one written next to the figure, not one mentioned
    /// somewhere else on a page that lists offices in several countries.
    @Test("the currency beside the figure wins over one elsewhere on the page")
    func nearestCurrencyWins() {
        let (_, _, currency) = DeterministicExtractor.salaryRange(
            in: "Offices in London (GBP payroll) and Berlin. Salary range: $140,000 - $180,000 per year.")
        #expect(currency == "USD")
    }

    @Test("a code written after the figure is found")
    func trailingCodeIsFound() {
        let (_, _, currency) = DeterministicExtractor.salaryRange(in: "Salary 120k - 160k CAD per year")
        #expect(currency == "CAD")
    }

    /// A figure with no currency written near it is left without one, not given a default.
    @Test("a figure with no currency beside it is not given one")
    func bareFigureHasNoCurrency() {
        let (min, _, currency) = DeterministicExtractor.salaryRange(
            in: "European Research team. Compensation: 120,000 - 160,000 annually.")
        #expect(min == 120_000)
        #expect(currency == nil)
    }
}
