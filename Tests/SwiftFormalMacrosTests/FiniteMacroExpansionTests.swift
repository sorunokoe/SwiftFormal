import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

@testable import SwiftFormalMacros

private let macros: [String: MacroSpec] = ["Finite": MacroSpec(type: FiniteMacro.self), "Values": MacroSpec(type: ValuesMacro.self)]
private let macroSpecs: [String: MacroSpec] = [
    "Finite": MacroSpec(type: FiniteMacro.self, conformances: ["Finite"]),
    "Values": MacroSpec(type: ValuesMacro.self),
]

@Suite struct FiniteMacroExpansionTests {
    @Test func structBecomesAProductOfItsFields() {
        assertExpansion(
            """
            @Finite struct Order {
                @Values(.int(0 ... 3)) var quantity: Int
                var express: Bool
                let note = "x"
            }
            """,
            expandedSource: """
                struct Order {
                    var quantity: Int
                    var express: Bool
                    let note = "x"
                }

                extension Order: SwiftFormal.Finite {
                    static var domain: SwiftFormal.Domain<Order> {
                        SwiftFormal.Domain.product(.int(0 ... 3), Bool.domain).map {
                            Order(quantity: $0.0, express: $0.1)
                        }
                    }
                }
                """,
            macroSpecs: macroSpecs
        )
    }

    @Test func defaultedVarIsWalkedWithValuesAndOtherwiseMakesASample() {
        assertExpansion(
            """
            @Finite struct Lamp {
                var on: Bool
                @Values(.bool) var dimmed: Bool = false
                var label = "x"
                let kind = 1
            }
            """,
            expandedSource: """
                struct Lamp {
                    var on: Bool
                    var dimmed: Bool = false
                    var label = "x"
                    let kind = 1
                }

                extension Lamp: SwiftFormal.Finite {
                    static var domain: SwiftFormal.Domain<Lamp> {
                        SwiftFormal.Domain.product(Bool.domain, .bool).asSample.map {
                            Lamp(on: $0.0, dimmed: $0.1)
                        }
                    }
                }
                """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Finite leaves out 'label': a var with a default value is walked only with @Values(...), "
                        + "so this domain is a sample and walks over it say bounded. Add @Values(...) or make it a let.",
                    line: 1, column: 16, severity: .warning)
            ],
            macroSpecs: macroSpecs
        )
    }

    @Test func enumCasesBecomeAUnion() {
        assertExpansion(
            """
            @Finite public enum Payment {
                case cash
                case card(Plan)
            }
            """,
            expandedSource: """
                public enum Payment {
                    case cash
                    case card(Plan)
                }

                extension Payment: SwiftFormal.Finite {
                    public static var domain: SwiftFormal.Domain<Payment> {
                        SwiftFormal.Domain<Self>.union([
                                SwiftFormal.Domain<Self>.just(.cash),
                                Plan.domain.map {
                                    .card($0)
                                }
                            ])
                    }
                }
                """,
            macroSpecs: macroSpecs
        )
    }

    @Test func classesAreRejected() {
        assertExpansion(
            "@Finite class Box { var flag: Bool = false }",
            expandedSource: "class Box { var flag: Bool = false \n}",
            diagnostics: [DiagnosticSpec(message: "@Finite applies to structs and enums", line: 1, column: 1)],
            macroSpecs: macros
        )
    }

    @Test func propertyWithoutATypeIsRejected() {
        assertExpansion(
            "@Finite struct Box { var flag }",
            expandedSource: "struct Box { var flag \n}",
            diagnostics: [DiagnosticSpec(message: "@Finite needs a type annotation on 'flag'", line: 1, column: 1)],
            macroSpecs: macros
        )
    }
}
