import Foundation
import SFSIL

/// The build of the other configuration, verified again where its code differs.
struct SecondBuild {
    var module: CompiledModule
    var configuration: BuildConfiguration
    /// The build defines other conditions, so `#if` code may differ.
    var differentConditions: Bool
}

/// The module compiled in the configurations a scan verifies it in.
struct ScanBuilds {
    let configurations: [BuildConfiguration]
    /// The options of the first build.
    let first: CompileOptions
    let compiled: CompiledModule
    let selected: SelectedFunctions?
    private let other: Background<CompiledModule>?

    /// Compiles the first configuration and starts the second on its own thread, so it compiles while the first is
    /// verified.
    init(_ compile: CompileOptions, _ options: VerifyOptions, dependencies: Dependencies) throws {
        let configurations = compile.optimization == .none ? Self.configurations(options) : [.release]
        var first = compile
        first.configuration = configurations[0]
        let compileSecond = { Self.inBackground(compile, configuration: configurations[1], dependencies: dependencies) }
        var other = configurations.count > 1 && (options.selector?.mayMatch(files: compile.files) ?? true) ? compileSecond() : nil
        do {
            let module = try ModuleCompiler.compile(first, linking: dependencies.options)
            compiled = module
            selected = try options.selector.map { selector in
                try SelectedFunctions(selector, in: module, module: compile.moduleName, files: compile.files, options: options)
            }
        } catch {
            _ = try? other?.value()  // miss: the first build's error is the one reported; only wait for the second
            throw error
        }
        // `mayMatch` only starts the second build early: a function that is verified at all is verified in both.
        if other == nil, configurations.count > 1, selected.map({ !$0.symbols.isEmpty }) ?? true { other = compileSecond() }
        (self.configurations, self.first, self.other) = (configurations, first, other)
    }

    /// Waits for the second build, if there is one. A build with other conditions than the first may not compile:
    /// then says why instead of failing the scan.
    func second() throws -> (build: SecondBuild?, failure: String?) {
        guard let other else { return (nil, nil) }
        var configured = first
        configured.configuration = configurations[1]
        let differs = BuildConditions.arguments(configured) != BuildConditions.arguments(first)
        do {
            return (SecondBuild(module: try other.value(), configuration: configurations[1], differentConditions: differs), nil)
        } catch  where differs {
            // The debug flags without `DEBUG` may not be what the release build compiles: say so, not fail.
            return (nil, "\(error)")
        }
    }

    func timing(with second: SecondBuild?, verifySeconds: Double) -> ScanReport.Timing {
        .init(
            compileSeconds: compiled.compileSeconds + (second?.module.compileSeconds ?? 0),
            parseSeconds: compiled.parseSeconds + (second?.module.parseSeconds ?? 0), verifySeconds: verifySeconds,
            silBytes: compiled.silBytes)
    }

    private static func inBackground(
        _ compile: CompileOptions, configuration: BuildConfiguration, dependencies: Dependencies
    ) -> Background<CompiledModule> {
        Background {
            var options = compile
            options.configuration = configuration
            return try ModuleCompiler.compile(options, linking: dependencies.options)
        }
    }

    private static func configurations(_ options: VerifyOptions) -> [BuildConfiguration] {
        let wanted = BuildConfiguration.allCases.filter { options.configurations.contains($0) }
        return wanted.isEmpty ? [.debug] : wanted
    }
}
