import FoundationModels

/// Whether the on-device model can be used right now, in words a person can act on.
///
/// Reported from the user's iPhone 17 with Apple Intelligence switched on: "The on-device model is
/// unavailable: modelNotReady". The reason was right and the sentence was useless - it named an
/// enum case and said nothing about what to do, and the user reasonably concluded the setting
/// they had just checked was broken.
public enum ModelReadiness {
    /// Nil when the model is available.
    public static func explanation() -> String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let reason): return explanation(for: reason)
        @unknown default:
            return "The on-device model is not available right now, for a reason this version of Jobell does not recognise. Nothing was analysed."
        }
    }

    public static func explanation(for reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .modelNotReady:
            return "Apple Intelligence is on, but its on-device model is not ready yet - usually it is still downloading or being prepared. Keep this device on Wi-Fi and charging, check Settings > Apple Intelligence & Siri, and try again once it has finished. Your documents and tracked postings still work in the meantime."
        case .appleIntelligenceNotEnabled:
            return "Apple Intelligence is turned off. Turn it on in Settings > Apple Intelligence & Siri; analysing postings and tailoring need it. Your documents and tracked postings still work."
        case .deviceNotEligible:
            return "This device does not support Apple Intelligence, so postings cannot be analysed here. Your documents and tracked postings still work."
        @unknown default:
            return "The on-device model is not available right now. Nothing was analysed."
        }
    }
}
