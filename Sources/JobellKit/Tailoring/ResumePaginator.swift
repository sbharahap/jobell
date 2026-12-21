import Foundation

/// Paginates a `ResumeDocument` into discrete printable/displayable pages.
///
/// Ensures each page reads as a discrete sheet of paper (matching A4 proportions),
/// with clear boundaries between pages, while preserving all sections, entries,
/// and interactive bullets without dropping any content.
public enum ResumePaginator {
    /// A single page ready for display in the document pane.
    public struct DisplayPage: Identifiable, Sendable {
        public let id: Int
        public let pageNumber: Int
        public let totalPages: Int
        public let isFirstPage: Bool
        public let sections: [DisplaySection]

        public init(
            id: Int,
            pageNumber: Int,
            totalPages: Int,
            isFirstPage: Bool,
            sections: [DisplaySection]
        ) {
            self.id = id
            self.pageNumber = pageNumber
            self.totalPages = totalPages
            self.isFirstPage = isFirstPage
            self.sections = sections
        }
    }

    /// A section (or section slice) that belongs to a specific page.
    public struct DisplaySection: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let isContinuation: Bool
        public let blocks: [ResumeDocument.Block]

        public init(
            id: String,
            title: String,
            isContinuation: Bool,
            blocks: [ResumeDocument.Block]
        ) {
            self.id = id
            self.title = title
            self.isContinuation = isContinuation
            self.blocks = blocks
        }
    }

    // Standard A4 layout points in SwiftUI (at ~720-780pt width)
    public static let firstPageContentCapacity: CGFloat = 1150
    public static let subsequentPageContentCapacity: CGFloat = 1150
    public static let sectionSpacing: CGFloat = 14

    /// Estimates the vertical point height of a single block.
    public static func estimatedHeight(for block: ResumeDocument.Block) -> CGFloat {
        switch block {
        case .paragraph(let text):
            let lines = max(1, Int(ceil(Double(text.count) / 105.0)))
            return CGFloat(lines * 18 + 6)

        case .labelled(let label, let value):
            let total = label.count + value.count + 2
            let lines = max(1, Int(ceil(Double(total) / 100.0)))
            return CGFloat(lines * 18 + 4)

        case .entry(let entry):
            var h: CGFloat = 0
            if !entry.heading.trimmingCharacters(in: .whitespaces).isEmpty || entry.dates != nil {
                h += 22
            }
            if entry.subheading != nil { h += 16 }
            for bullet in entry.bullets {
                let lines = max(1, Int(ceil(Double(bullet.text.count) / 105.0)))
                h += CGFloat(lines * 18 + 8)
            }
            return h
        }
    }

    /// Estimates the vertical point height of a section heading plus all its blocks.
    public static func estimatedHeight(for section: ResumeDocument.Section) -> CGFloat {
        var h: CGFloat = 34 // Section title + rule + padding
        for block in section.blocks {
            h += estimatedHeight(for: block)
        }
        return h
    }

    /// Splits a `ResumeDocument` into structured pages.
    public static func paginate(_ document: ResumeDocument) -> [DisplayPage] {
        guard !document.sections.isEmpty else {
            return [DisplayPage(id: 1, pageNumber: 1, totalPages: 1, isFirstPage: true, sections: [])]
        }

        struct DraftPage {
            var sections: [DisplaySection]
        }

        var draftPages: [DraftPage] = []
        var currentSections: [DisplaySection] = []
        var currentHeight: CGFloat = 0
        var isFirstPage = true

        var capacity: CGFloat {
            isFirstPage ? firstPageContentCapacity : subsequentPageContentCapacity
        }

        func pushPage() {
            draftPages.append(DraftPage(sections: currentSections))
            currentSections = []
            currentHeight = 0
            isFirstPage = false
        }

        for (sectionIndex, section) in document.sections.enumerated() {
            let sectionH = estimatedHeight(for: section)

            // If the whole section fits on the current page, add it directly.
            if currentHeight + sectionH <= capacity {
                currentSections.append(DisplaySection(
                    id: "sec-\(sectionIndex)",
                    title: section.title,
                    isContinuation: false,
                    blocks: section.blocks
                ))
                currentHeight += sectionH + sectionSpacing
                continue
            }

            // Section does not fit. If we already have content on this page, start a fresh page first.
            if !currentSections.isEmpty {
                pushPage()
            }

            // Check if the section fits on the fresh page.
            if sectionH <= capacity {
                currentSections.append(DisplaySection(
                    id: "sec-\(sectionIndex)",
                    title: section.title,
                    isContinuation: false,
                    blocks: section.blocks
                ))
                currentHeight += sectionH + sectionSpacing
                continue
            }

            // The section alone is larger than a full page; split its blocks.
            var remainingBlocks = decomposeOversizedBlocks(section.blocks, maxBlockHeight: capacity - 60)
            var sliceIndex = 0
            var continuation = false

            while !remainingBlocks.isEmpty {
                var sliceBlocks: [ResumeDocument.Block] = []
                var sliceH: CGFloat = 38 // title header
                var blockIdx = 0

                while blockIdx < remainingBlocks.count {
                    let b = remainingBlocks[blockIdx]
                    let bH = estimatedHeight(for: b)
                    if sliceBlocks.isEmpty || (sliceH + bH <= capacity) {
                        sliceBlocks.append(b)
                        sliceH += bH
                        blockIdx += 1
                    } else {
                        break
                    }
                }

                currentSections.append(DisplaySection(
                    id: "sec-\(sectionIndex)-slice-\(sliceIndex)",
                    title: section.title,
                    isContinuation: continuation,
                    blocks: sliceBlocks
                ))
                sliceIndex += 1
                continuation = true
                currentHeight += sliceH + sectionSpacing
                remainingBlocks.removeFirst(sliceBlocks.count)

                if !remainingBlocks.isEmpty {
                    pushPage()
                }
            }
        }

        if !currentSections.isEmpty || draftPages.isEmpty {
            pushPage()
        }

        let total = draftPages.count
        return draftPages.enumerated().map { index, draft in
            DisplayPage(
                id: index + 1,
                pageNumber: index + 1,
                totalPages: total,
                isFirstPage: index == 0,
                sections: draft.sections
            )
        }
    }

    private static func decomposeOversizedBlocks(
        _ blocks: [ResumeDocument.Block],
        maxBlockHeight: CGFloat
    ) -> [ResumeDocument.Block] {
        var result: [ResumeDocument.Block] = []
        for block in blocks {
            switch block {
            case .entry(let entry) where estimatedHeight(for: block) > maxBlockHeight && entry.bullets.count > 1:
                var currentBullets: [ResumeDocument.Bullet] = []
                var isCont = false
                for bullet in entry.bullets {
                    currentBullets.append(bullet)
                    let subEntry = ResumeDocument.Entry(
                        heading: isCont ? "\(entry.heading) (cont.)" : entry.heading,
                        headingLinks: isCont ? [] : entry.headingLinks,
                        subheading: isCont ? nil : entry.subheading,
                        dates: isCont ? nil : entry.dates,
                        bullets: currentBullets
                    )
                    if estimatedHeight(for: .entry(subEntry)) > maxBlockHeight * 0.7 {
                        result.append(.entry(subEntry))
                        currentBullets = []
                        isCont = true
                    }
                }
                if !currentBullets.isEmpty {
                    result.append(.entry(ResumeDocument.Entry(
                        heading: isCont ? "\(entry.heading) (cont.)" : entry.heading,
                        headingLinks: isCont ? [] : entry.headingLinks,
                        subheading: isCont ? nil : entry.subheading,
                        dates: isCont ? nil : entry.dates,
                        bullets: currentBullets
                    )))
                }
            default:
                result.append(block)
            }
        }
        return result
    }
}

