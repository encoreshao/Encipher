import Foundation
import Testing
@testable import EncipherBridge

@Suite struct FramesTests {
    @Test func roundTripsAFrame() throws {
        var reader = FrameReader()
        let frames = try reader.append(Frame.encode(Data("{\"a\":1}".utf8)))
        #expect(frames == [Data("{\"a\":1}".utf8)])
    }

    @Test func lengthIsLittleEndian() {
        #expect(Array(Frame.encode(Data([9, 9, 9])).prefix(4)) == [3, 0, 0, 0])
    }

    @Test func reassemblesAFrameSplitAcrossChunks() throws {
        var reader = FrameReader()
        let encoded = Frame.encode(Data("hello".utf8))
        #expect(try reader.append(encoded.prefix(3)).isEmpty)
        #expect(try reader.append(encoded.dropFirst(3)) == [Data("hello".utf8)])
    }

    @Test func splitsTwoFramesInOneChunk() throws {
        var reader = FrameReader()
        let frames = try reader.append(Frame.encode(Data("one".utf8)) + Frame.encode(Data("two".utf8)))
        #expect(frames == [Data("one".utf8), Data("two".utf8)])
    }

    @Test func rejectsOversizedFrames() {
        var reader = FrameReader()
        var length = UInt32(Frame.maxLength + 1).littleEndian
        #expect(throws: FrameReader.Error.tooLarge(Frame.maxLength + 1)) {
            try reader.append(Data(bytes: &length, count: 4))
        }
    }

    @Test func tellsControlMessagesFromEnvelopes() throws {
        let control = try JSONEncoder().encode(ControlMessage(type: "pair", browser: "Chrome", publicKey: Data([1, 2])))
        let envelope = try JSONEncoder().encode(Envelope(v: 1, pairID: "p", seq: 3, nonce: Data([1]), ciphertext: Data([2])))
        guard case .control(let message) = BridgeIncoming(control) else { Issue.record("not control"); return }
        #expect(message.type == "pair" && message.browser == "Chrome")
        guard case .envelope(let decoded) = BridgeIncoming(envelope) else { Issue.record("not envelope"); return }
        #expect(decoded.seq == 3)
        #expect(BridgeIncoming(Data("nonsense".utf8)) == .invalid)
    }

    @Test func responseOmitsUnsetFields() throws {
        let json = String(decoding: try JSONEncoder().encode(BridgeResponse.failure(4, .locked)), as: UTF8.self)
        #expect(json.contains("\"error\":\"locked\"") && !json.contains("items"))
    }
}
