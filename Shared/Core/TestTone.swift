import Foundation

/// 產生節拍音 WAV，用來對準各個喇叭：聽到回音代表還沒對齊。
public enum TestTone {
    public static func wav(seconds: Int = 60, sampleRate: Int = 44_100) -> Data {
        let frameCount = seconds * sampleRate
        let dataSize = frameCount * 2
        var wav = Data(capacity: 44 + dataSize)

        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
        }

        wav.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + dataSize))
        wav.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))               // fmt chunk 大小
        append(UInt16(1))                // PCM
        append(UInt16(1))                // 單聲道
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))   // bytes/秒
        append(UInt16(2))                // block align
        append(UInt16(16))               // bits
        wav.append(contentsOf: Array("data".utf8))
        append(UInt32(dataSize))

        let beatLength = sampleRate / 2  // 120 BPM
        let clickLength = sampleRate / 40
        for frame in 0..<frameCount {
            let inBeat = frame % beatLength
            var value = 0.0
            if inBeat < clickLength {
                let accent = (frame / beatLength) % 4 == 0
                let frequency = accent ? 1_600.0 : 1_000.0
                let fade = 1 - Double(inBeat) / Double(clickLength)
                value = sin(2 * .pi * frequency * Double(inBeat) / Double(sampleRate)) * fade * 0.8
            }
            append(Int16(value * Double(Int16.max)))
        }
        return wav
    }
}
