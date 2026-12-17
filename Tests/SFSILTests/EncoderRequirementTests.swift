import SFSIL
import Testing

/// The Scan proof cache keys a claim with the witnesses of every requirement the encoder looks up by type alone. Their
/// text is part of every cache key, so it is pinned: a changed spelling would silently stop old keys from matching,
/// and a requirement looked up outside `EncoderRequirement` cannot compile.
@Suite struct EncoderRequirementTests {
    @Test func theCacheKeysTheSameRequirementTextAsBefore() {
        #expect(
            SILModule.encoderWitnessRequirements.sorted() == [
                "#CustomDebugStringConvertible.debugDescription!getter", "#CustomReflectable.customMirror!getter",
                "#CustomStringConvertible.description!getter", #"#Equatable."==""#, "#Hashable._rawHashValue",
                "#Hashable.hash", "#RawRepresentable.rawValue!getter", "#TextOutputStreamable.write",
            ])
    }

    @Test func printingRequirementsAreEncoderRequirements() {
        #expect(EncoderRequirement.printing.map(\.rawValue).allSatisfy(SILModule.encoderWitnessRequirements.contains))
    }
}
