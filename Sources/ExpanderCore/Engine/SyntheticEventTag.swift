import Foundation

/// Magic tag written into `eventSourceUserData` on every synthetic CGEvent.
/// The numeric value is the spec constant, ASCII "EXPANDER" (`0x455850414E444552`).
public enum SyntheticEventTag {
    public static let value: Int64 = 0x455850414E444552
}
