import Foundation

/// Writes a complete LaTeX document from a parsed resume, so a PDF or plain text resume can be
/// exported with the same quality a LaTeX one gets.
///
/// Most people have no `.tex` file, and telling them their resume will look worse for it is not
/// much of an answer. The layout problems the native renderer kept producing, justification with
/// no hyphenation, dates that had to be positioned by hand, hyperlinks whose rects had to be
/// computed, are all solved in LaTeX already.
///
/// This is not brief 16.3's "approach A". The model never sees this file and never writes LaTeX:
/// the document is emitted deterministically from `ResumeDocument`, and every piece of user text
/// is escaped before it goes in. The risk approach A warns about is a small model mangling rigid
/// syntax, and there is no model here.
///
/// The preamble is self-contained and uses only standard packages, so it compiles anywhere the
/// engine can fetch from CTAN, with no class file to supply.
public enum BuiltInLaTeXTemplate {
    public static func document(from resume: ResumeDocument) -> String {
        var out = preamble
        out += "\n\\begin{document}\n"
        out += header(resume)
        let pages = ResumePaginator.paginate(resume)
        for (pageIndex, page) in pages.enumerated() {
            if pageIndex > 0 {
                out += "\n\\newpage\n"
            }
            for section in page.sections {
                out += sectionBody(title: section.title, isContinuation: section.isContinuation, blocks: section.blocks)
            }
        }
        out += "\n\\end{document}\n"
        return out
    }

    /// `\raggedbottom` and generous `\tolerance` keep the two-page target reachable without the
    /// engine stretching vertical space to fill a page.
    static let preamble = """
    \\documentclass[10pt,a4paper]{article}
    \\usepackage[T1]{fontenc}
    \\usepackage[utf8]{inputenc}
    \\usepackage[left=0.55in,right=0.55in,top=0.5in,bottom=0.5in]{geometry}
    \\usepackage{enumitem}
    \\usepackage{titlesec}
    \\usepackage{xcolor}
    \\definecolor{brandblue}{RGB}{0, 107, 245}
    \\definecolor{ruleblue}{RGB}{153, 196, 251}
    \\usepackage[colorlinks=true,urlcolor=brandblue,linkcolor=brandblue]{hyperref}
    \\usepackage{helvet}
    \\renewcommand{\\familydefault}{\\sfdefault}

    \\pagestyle{empty}
    \\raggedbottom
    \\tolerance=2000
    \\emergencystretch=1em
    \\setlength{\\parindent}{0pt}
    \\setlength{\\parskip}{2pt}

    % Section headings: brand blue uppercase with a soft blue rule, matching the on-screen preview.
    \\titleformat{\\section}{\\normalsize\\bfseries\\color{brandblue}}{}{0em}{\\MakeUppercase}[\\color{ruleblue}\\titlerule]
    \\titlespacing{\\section}{0pt}{8pt}{4pt}

    \\setlist[itemize]{leftmargin=1.1em,itemsep=1pt,parsep=0pt,topsep=2pt,label=\\textbullet}

    % A heading with its dates pushed to the right margin.
    \\newcommand{\\entry}[2]{\\textbf{#1}\\hfill{\\small #2}\\par}
    \\newcommand{\\entryplain}[1]{\\textbf{#1}\\par}
    """

    static func header(_ resume: ResumeDocument) -> String {
        var out = "{\\LARGE\\bfseries \(escape(resume.name))}\\par\n"
        if !resume.contactLines.isEmpty {
            let partitions = ResumePDFRenderer.contactLinesPartitioned(resume.contactLines)
            for (index, part) in partitions.enumerated() {
                let joined = part.map(contactItemWithLink).joined(separator: "~~$\\cdot$~~")
                let vspace = index == 0 ? "2pt" : "1.5pt"
                out += "\\vspace{\(vspace)}\n{\\small \(joined)}\\par\n"
            }
        }
        return out
    }

    static func contactItemWithLink(_ item: String) -> String {
        let trimmed = item.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("@") && !trimmed.contains("://") {
            return "\\href{mailto:\(trimmed)}{\\underline{\(escape(trimmed))}}"
        } else if trimmed.hasPrefix("linkedin.com") || trimmed.contains("linkedin.com") {
            let url = trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"
            return "\\href{\(url)}{\\underline{\(escape(trimmed))}}"
        } else if trimmed.hasPrefix("github.com") || trimmed.contains("github.com") {
            let url = trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"
            return "\\href{\(url)}{\\underline{\(escape(trimmed))}}"
        } else if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return "\\href{\(trimmed)}{\\underline{\(escape(trimmed))}}"
        }
        return escape(trimmed)
    }

    static func sectionBody(title: String, isContinuation: Bool = false, blocks: [ResumeDocument.Block]) -> String {
        let titleText = isContinuation ? "\(title) (CONTINUED)" : title
        var out = "\n\\section*{\(escape(titleText))}\n"
        for block in blocks {
            switch block {
            case .paragraph(let text):
                out += escape(text) + "\\par\n"

            case .labelled(let label, let value):
                // A hanging indent so a wrapped value lines up under the first one.
                out += "\\hangindent=5.2em\\hangafter=1\n"
                out += "\\textbf{\(escape(label)):} \(escape(value))\\par\n"

            case .entry(let entry):
                let hasHeading = !entry.heading.trimmingCharacters(in: .whitespaces).isEmpty || entry.dates != nil
                if hasHeading {
                    let heading = withLinks(entry.heading, entry.headingLinks)
                    if let dates = entry.dates {
                        out += "\\vspace{3pt}\\entry{\(heading)}{\(escape(dates))}\n"
                    } else {
                        out += "\\vspace{3pt}\\entryplain{\(heading)}\n"
                    }
                }
                if let subheading = entry.subheading, !subheading.isEmpty {
                    out += "{\\small \(escape(subheading))}\\par\n"
                }
                if !entry.bullets.isEmpty {
                    out += "\\begin{itemize}\n"
                    for bullet in entry.bullets {
                        out += "  \\item \(withLinks(bullet.text, bullet.links))\n"
                    }
                    out += "\\end{itemize}\n"
                }
            }
        }
        return out
    }

    /// Escapes the line, then turns each link label back into an `\href` with `\underline`.
    static func withLinks(_ text: String, _ links: [ResumeDocument.Link]) -> String {
        var out = escape(text)
        var appliedLabels: Set<String> = []
        for link in links {
            let escapedLabel = escape(link.label)
            if appliedLabels.contains(escapedLabel) { continue }
            guard let range = out.range(of: escapedLabel) else { continue }
            out.replaceSubrange(range, with: "\\href{\(escapeURL(link.url))}{\\underline{\(escapedLabel)}}")
            appliedLabels.insert(escapedLabel)
        }
        return out
    }

    /// The escaping substituted lines get, so a line reads the same whichever route built it.
    static func escape(_ text: String) -> String {
        PDFExporter.escapeForLaTeX(text)
    }

    /// Inside `\href` the rules differ: a percent still comments, but a tilde and an ampersand
    /// are legitimate url characters and must survive.
    static func escapeURL(_ url: String) -> String {
        url.replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "#", with: "\\#")
    }
}
