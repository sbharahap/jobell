import SwiftUI

/// Jobell's colours, in one place so the apps, the share sheet and the widget match.
///
/// Light only, by the user's choice: the dark system backgrounds made the resume preview and the
/// suggestion cards hard to read. One accent, used sparingly, as the Human Interface Guidelines
/// recommend for a tint - on primary actions, section headings and the widget's header.
enum Theme {
    /// Jobell blue. Strong enough to carry white text in the widget header.
    static let brand = Color(red: 0.00, green: 0.42, blue: 0.96)
    /// The page behind cards and the resume sheet: light grey, so white surfaces read as surfaces.
    static let canvas = Color(red: 0.95, green: 0.96, blue: 0.97)
    static let surface = Color.white
    /// Text on white surfaces, fixed rather than `.primary`: the widget follows the system
    /// appearance, and in dark mode `.primary` turned its rows white on its white background.
    static let ink = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let inkSecondary = Color(red: 0.42, green: 0.42, blue: 0.45)
    /// A highlighter yellow for the reason behind a suggestion, so it is read, not skimmed.
    static let highlight = Color(red: 1.00, green: 0.92, blue: 0.45)
    static let highlightInk = Color(red: 0.23, green: 0.18, blue: 0.00)
}
