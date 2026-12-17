/// A labelled parameter or property of a type in a symbol graph: `label: Type`.
public struct TypeParam: Equatable, Sendable {
    public var label: String?
    public var type: String

    public init(label: String?, type: String) {
        self.label = label
        self.type = type
    }
}
