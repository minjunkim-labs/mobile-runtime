/// A command that was not started, because it can run code of a folder that the person has not allowed yet. Nothing failed:
/// what the command would have read is unknown.
public struct WithheldCommand: Error, CustomStringConvertible {
    public init() {}
    public var description: String { "This check can run code of this folder, which is not allowed yet." }
}
