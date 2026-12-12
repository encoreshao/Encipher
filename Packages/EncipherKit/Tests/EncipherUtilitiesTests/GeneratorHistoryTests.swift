import Foundation
import Testing
@testable import EncipherUtilities

@Suite struct GeneratorHistoryTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func newestFirstAndARepeatMovesToTheTop() {
        var history = GeneratorHistory()
        history.record("a", at: t0)
        history.record("b", at: t0 + 1)
        history.record("a", at: t0 + 2)
        #expect(history.entries.map(\.value) == ["a", "b"])
        #expect(history.entries.first?.createdAt == t0 + 2)
    }

    @Test func keepsTheLatestFifty() {
        var history = GeneratorHistory()
        for index in 0..<60 {
            history.record("pw\(index)", at: t0 + Double(index))
        }
        #expect(history.entries.count == GeneratorHistory.limit)
        #expect(history.entries.first?.value == "pw59")
        #expect(history.entries.last?.value == "pw10")
    }

    @Test func emptyValuesAreIgnored() {
        var history = GeneratorHistory()
        history.record("", at: t0)
        #expect(history.entries.isEmpty)
    }

    @Test func roundTripsThroughJSON() throws {
        var history = GeneratorHistory()
        history.record("x7#kP", at: t0)
        let decoded = try JSONDecoder().decode(GeneratorHistory.self, from: JSONEncoder().encode(history))
        #expect(decoded == history)
    }
}
