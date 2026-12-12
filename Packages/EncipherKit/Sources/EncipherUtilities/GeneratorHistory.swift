import Foundation

/// Passwords recently taken from the generator, newest first, so one used on a site but never
/// saved can still be found.
public struct GeneratorHistory: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let value: String
        public let createdAt: Date
    }

    public static let limit = 50

    public private(set) var entries: [Entry] = []

    public init() {}

    public mutating func record(_ value: String, at date: Date) {
        guard !value.isEmpty else { return }
        entries.removeAll { $0.value == value }
        entries.insert(Entry(value: value, createdAt: date), at: 0)
        entries = Array(entries.prefix(Self.limit))
    }
}
