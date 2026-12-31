import Foundation

/// TCP 上的封包格式：4 bytes 內容長度（big-endian）+ 1 byte 類型 + 內容。
public enum Frame: Equatable, Sendable {
    case control(Data)
    case blob(Data)
    case audio(Data)    // 內容是 AudioChunk

    public func encoded() -> Data {
        let kind: UInt8
        let payload: Data
        switch self {
        case .control(let data): (kind, payload) = (0, data)
        case .blob(let data): (kind, payload) = (1, data)
        case .audio(let data): (kind, payload) = (2, data)
        }
        var length = UInt32(payload.count).bigEndian
        var result = Data(bytes: &length, count: 4)
        result.append(kind)
        result.append(payload)
        return result
    }
}

public struct FrameDecoder {
    public struct InvalidFrame: Error {}

    private var buffer = Data()
    private let maxPayload: Int

    public init(maxPayload: Int) {
        self.maxPayload = maxPayload
    }

    public mutating func append(_ data: Data) throws -> [Frame] {
        buffer.append(data)
        var frames: [Frame] = []
        while buffer.count >= 5 {
            let start = buffer.startIndex
            let length = buffer[start..<start + 4].reduce(0) { $0 << 8 | Int($1) }
            let kind = buffer[start + 4]
            guard length <= maxPayload, kind <= 2 else { throw InvalidFrame() }
            guard buffer.count >= 5 + length else { break }
            let payload = Data(buffer[start + 5..<start + 5 + length])
            switch kind {
            case 0: frames.append(.control(payload))
            case 1: frames.append(.blob(payload))
            default: frames.append(.audio(payload))
            }
            buffer = Data(buffer.dropFirst(5 + length))
        }
        return frames
    }
}
