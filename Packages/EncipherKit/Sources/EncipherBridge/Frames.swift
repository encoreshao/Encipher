import Foundation

/// Native messaging framing, used unchanged on the app's socket so the helper can pipe raw bytes.
public enum Frame {
    public static let maxLength = 1 << 20

    public static func encode(_ payload: Data) -> Data {
        var length = UInt32(payload.count).littleEndian
        return Data(bytes: &length, count: 4) + payload
    }
}

public struct FrameReader: Sendable {
    public enum Error: Swift.Error, Equatable {
        case tooLarge(Int)
    }

    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var frames: [Data] = []
        while buffer.count >= 4 {
            let start = buffer.startIndex
            let length = Int(UInt32(littleEndian: buffer[start..<start + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }))
            guard length <= Frame.maxLength else { throw Error.tooLarge(length) }
            guard buffer.count >= 4 + length else { break }
            frames.append(buffer.subdata(in: start + 4..<start + 4 + length))
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return frames
    }
}
