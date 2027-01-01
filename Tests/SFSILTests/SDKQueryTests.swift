import SFSIL
import Testing

@Suite struct SDKQueryTests {
    /// Without `--sdk`, `xcrun` can answer with the Command Line Tools' SDK while Xcode is selected; SwiftPM builds with
    /// Xcode's macOS SDK, and the gate must ask for that one unless `SDKROOT` names another.
    @Test func asksForTheMacOSSDKUnlessSDKROOTNamesOne() {
        #expect(SDKQuery.arguments("--show-sdk-path", environment: [:]) == ["--sdk", "macosx", "--show-sdk-path"])
        #expect(SDKQuery.arguments("--show-sdk-path", environment: ["SDKROOT": ""]) == ["--sdk", "macosx", "--show-sdk-path"])
        #expect(SDKQuery.arguments("--show-sdk-version", environment: ["SDKROOT": "/x.sdk"]) == ["--show-sdk-version"])
    }
}
