import Foundation

/// The `xcrun` arguments of a question about the SDK (`--show-sdk-path`, `--show-sdk-version`): about the SDK `SDKROOT`
/// names, else the macOS SDK of the selected developer directory, which is the one SwiftPM builds with.
///
/// Asked without `--sdk`, `xcrun` can answer with the Command Line Tools' SDK while Xcode is selected. The gate then
/// hashed the whole Xcode SDK as an unknown directory and never stamped a target.
package enum SDKQuery {
    /// `question` (an `xcrun --show-sdk-…` flag) with `--sdk macosx` in front when `environment` has no `SDKROOT`.
    package static func arguments(_ question: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        (environment["SDKROOT"] ?? "").isEmpty ? ["--sdk", "macosx", question] : [question]
    }
}
