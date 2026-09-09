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
        for section in resume.sections {
            out += sectionBody(section)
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
    \\usepackage[hidelinks]{hyperref}
    \\usepackage{helvet}
    \\renewcommand{\\familydefault}{\\sfdefault}

    \\pagestyle{empty}
    \\raggedbottom
    \\tolerance=2000
    \\emergencystretch=1em
    \\setlength{\\parindent}{0pt}
    \\setlength{\\parskip}{2pt}

    % Section headings: letterspaced small caps with a rule, matching the on-screen preview.
    \\titleformat{\\section}{\\normalsize\\bfseries}{}{0em}{\\MakeUppercase}[\\titlerule]
    \\titlespacing{\\section}{0pt}{8pt}{4pt}

    \\setlist[itemize]{leftmargin=1.1em,itemsep=1pt,parsep=0pt,topsep=2pt,label=\\textbullet}

    % A heading with its dates pushed to the right margin.
    \\newcommand{\\entry}[2]{\\textbf{#1}\\hfill{\\small #2}\\par}
    \\newcommand{\\entryplain}[1]{\\textbf{#1}\\par}
    """

    static func header(_ resume: ResumeDocument) -> String {
        var out = "{\\LARGE\\bfseries \(escape(resume.name))}\\par\n"
        if !resume.contactLines.isEmpty {
            // Thin spaces around the separator: without them the phone number ran straight
            // into the dot.
            let joined = resume.contactLines.map(escape).joined(separator: "~~$\\cdot$~~")
            out += "\\vspace{2pt}\n{\\small \(joined)}\\par\n"
        }
        return out
    }

    static func sectionBody(_ section: ResumeDocument.Section) -> String {
        var out = "\n\\section*{\(escape(section.title))}\n"
        for block in section.blocks {
            switch block {
            case .paragraph(let text):
                out += escape(text) + "\\par\n"

            case .labelled(let label, let value):
                // A hanging indent so a wrapped value lines up under the first one.
                out += "\\hangindent=5.2em\\hangafter=1\n"
                out += "\\textbf{\(escape(label)):} \(escape(value))\\par\n"

            case .entry(let entry):
                let heading = withLinks(entry.heading, entry.headingLinks)
                if let dates = entry.dates {
                    out += "\\vspace{3pt}\\entry{\(heading)}{\(escape(dates))}\n"
                } else {
                    out += "\\vspace{3pt}\\entryplain{\(heading)}\n"
                }
                if let subheading = entry.subheading {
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

    /// Escapes the line, then turns each link label back into an `\href`. Done in this order so
    /// a url containing a percent or an underscore is not mangled by the text escaper, and so
    /// the label is matched against text that has already been escaped the same way.
    static func withLinks(_ text: String, _ links: [ResumeDocument.Link]) -> String {
        var out = escape(text)
        for link in links {
            let escapedLabel = escape(link.label)
            guard let range = out.range(of: escapedLabel) else { continue }
            out.replaceSubrange(range, with: "\\href{\(escapeURL(link.url))}{\(escapedLabel)}")
        }
        return out
    }

    /// Characters that mean something to LaTeX and must not, coming from user text.
    static func escape(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "\\": out += "\\textbackslash{}"
            case "&", "%", "$", "#", "_", "{", "}": out += "\\" + String(character)
            case "~": out += "\\textasciitilde{}"
            case "^": out += "\\textasciicircum{}"
            default: out.append(character)
            }
        }
        return out
    }

    /// Inside `\href` the rules differ: a percent still comments, but a tilde and an ampersand
    /// are legitimate url characters and must survive.
    static func escapeURL(_ url: String) -> String {
        url.replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "#", with: "\\#")
    }
}
