/// A labelled parameter or property of a type in a symbol graph: `label: Type`.
package struct TypeParam: Equatable, Sendable {
    package var label: String?
    package var type: String

    package init(label: String?, type: String) {
        self.label = label
        self.type = type
    }
}
