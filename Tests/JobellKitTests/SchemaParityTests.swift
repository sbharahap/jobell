import Foundation
import Testing
@testable import JobellKit

/// schema/fields.json is read directly by the labeling tool and the eval harness, so a Swift enum
/// that drifts from it would silently break accuracy scoring: every label for the changed case
/// would count as a mismatch (brief 15).
@Suite("Schema parity")
struct SchemaParityTests {
    /// Tests run from the package root.
    static func cases(_ name: String) -> [String] {
        let data = try! Data(contentsOf: URL(fileURLWithPath: "schema/fields.json"))
        let root = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (root["enums"] as! [String: [String]])[name]!
    }

    @Test("every enum matches schema/fields.json exactly")
    func enumsMatchSchema() {
        #expect(Confidence.allCases.map(\.rawValue) == Self.cases("Confidence"))
        #expect(WorkplaceType.allCases.map(\.rawValue) == Self.cases("WorkplaceType"))
        #expect(RemoteScope.allCases.map(\.rawValue) == Self.cases("RemoteScope"))
        #expect(EmploymentType.allCases.map(\.rawValue) == Self.cases("EmploymentType"))
        #expect(Seniority.allCases.map(\.rawValue) == Self.cases("Seniority"))
        #expect(WorkEligibility.allCases.map(\.rawValue) == Self.cases("WorkEligibility"))
        #expect(FitTier.allCases.map(\.rawValue) == Self.cases("FitTier"))
        #expect(SkillClassification.allCases.map(\.rawValue) == Self.cases("SkillClassification"))
    }

    /// The @Generable mirrors feed the model its allowed answers. If one drifts from the domain
    /// enum, `WorkEligibility(rawValue:)` in JobExtractor silently falls back to `.unclear`.
    @Test("generable mirrors match the domain enums")
    func generableMirrorsMatch() {
        #expect(GenWorkEligibility.allCases.map(\.rawValue) == WorkEligibility.allCases.map(\.rawValue))
        #expect(GenWorkplaceType.allCases.map(\.rawValue) == WorkplaceType.allCases.map(\.rawValue))
        #expect(GenRemoteScope.allCases.map(\.rawValue) == RemoteScope.allCases.map(\.rawValue))
        #expect(GenEmploymentType.allCases.map(\.rawValue) == EmploymentType.allCases.map(\.rawValue))
        #expect(GenSeniority.allCases.map(\.rawValue) == Seniority.allCases.map(\.rawValue))
    }
}
