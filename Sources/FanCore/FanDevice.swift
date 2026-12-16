public struct FanReading: Equatable, Sendable {
    public let rpm, minimum, maximum, mode: Int

    public init(rpm: Int, minimum: Int, maximum: Int, mode: Int) {
        self.rpm = rpm
        self.minimum = minimum
        self.maximum = maximum
        self.mode = mode
    }
}

/// Reads are unprivileged. Only the independent fan worker invokes apply/restore.
public protocol FanDevice: AnyObject {
    func read() throws -> [FanReading]
    func apply(left: Int, right: Int) throws
    func restore() throws
    var ownsFans: Bool { get }
}
