import Foundation

/// 直播模式的一小段聲音：交錯排列的 16-bit little-endian PCM。
public struct AudioChunk: Equatable, Sendable {
    /// 主機時鐘上，這段聲音的第一個取樣應該被聽到的時間。
    public var playAt: Double
    public var sampleRate: Int
    public var channels: Int
    public var pcm: Data

    public init(playAt: Double, sampleRate: Int, channels: Int, pcm: Data) {
        self.playAt = playAt
        self.sampleRate = sampleRate
        self.channels = channels
        self.pcm = pcm
    }

    public var frameCount: Int { pcm.count / (2 * channels) }

    private static let headerSize = 13

    public func encoded() -> Data {
        var data = Data(capacity: Self.headerSize + pcm.count)
        withUnsafeBytes(of: playAt.bitPattern.bigEndian) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(sampleRate).bigEndian) { data.append(contentsOf: $0) }
        data.append(UInt8(channels))
        data.append(pcm)
        return data
    }

    /// 內容來自網路，格式不對就回傳 nil。
    public init?(decoding data: Data) {
        guard data.count > Self.headerSize else { return nil }
        let bytes = [UInt8](data.prefix(Self.headerSize))
        let playAt = Double(bitPattern: bytes[0..<8].reduce(0) { $0 << 8 | UInt64($1) })
        let sampleRate = bytes[8..<12].reduce(0) { $0 << 8 | Int($1) }
        let channels = Int(bytes[12])
        let pcm = Data(data.dropFirst(Self.headerSize))
        guard playAt.isFinite, (8_000...192_000).contains(sampleRate), (1...2).contains(channels),
              pcm.count % (2 * channels) == 0 else { return nil }
        self.init(playAt: playAt, sampleRate: sampleRate, channels: channels, pcm: pcm)
    }
}
