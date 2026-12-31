import Foundation

/// 系統給的 PCM 長什麼樣子（ReplayKit 的 App 聲音常是 big-endian）。
public struct PCMLayout: Equatable, Sendable {
    public var channels: Int
    public var bitsPerSample: Int
    public var isFloat: Bool
    public var isBigEndian: Bool
    public var isInterleaved: Bool

    public init(channels: Int, bitsPerSample: Int, isFloat: Bool, isBigEndian: Bool, isInterleaved: Bool) {
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        self.isFloat = isFloat
        self.isBigEndian = isBigEndian
        self.isInterleaved = isInterleaved
    }

    /// 轉成交錯 16-bit little-endian，最多保留兩個聲道。不支援的格式回傳 nil。
    public func toInt16(_ data: Data) -> (pcm: Data, channels: Int)? {
        let supported = isFloat ? bitsPerSample == 32 : (bitsPerSample == 16 || bitsPerSample == 32)
        guard channels > 0, supported else { return nil }
        let width = bitsPerSample / 8
        let frames = data.count / (width * channels)
        let outputChannels = min(channels, 2)
        let input = [UInt8](data)
        var output = [UInt8](repeating: 0, count: frames * outputChannels * 2)

        for frame in 0..<frames {
            for channel in 0..<outputChannels {
                let index = isInterleaved ? frame * channels + channel : channel * frames + frame
                let start = index * width
                var raw: UInt32 = 0
                for byte in 0..<width {
                    let position = isBigEndian ? start + byte : start + width - 1 - byte
                    raw = raw << 8 | UInt32(input[position])
                }
                let sample: Int16
                if isFloat {
                    let value = Float(bitPattern: raw)
                    sample = value.isFinite ? Int16(max(-1, min(1, value)) * Float(Int16.max)) : 0
                } else {
                    // 32-bit 整數取高 16 位。
                    sample = Int16(bitPattern: UInt16(truncatingIfNeeded: width == 4 ? raw >> 16 : raw))
                }
                let offset = (frame * outputChannels + channel) * 2
                let bits = UInt16(bitPattern: sample)
                output[offset] = UInt8(truncatingIfNeeded: bits)
                output[offset + 1] = UInt8(truncatingIfNeeded: bits >> 8)
            }
        }
        return (Data(output), outputChannels)
    }
}
