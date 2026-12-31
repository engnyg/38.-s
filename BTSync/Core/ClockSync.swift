/// 類似 NTP 的時鐘對齊：用多次 ping/pong 估計「主機時鐘 - 本機時鐘」。
public struct ClockSync {
    private struct Sample {
        let offset: Double
        let roundTrip: Double
    }

    private var samples: [Sample] = []
    private let window: Int

    public init(window: Int = 8) {
        self.window = window
    }

    public var sampleCount: Int { samples.count }

    /// 取最近幾次裡來回時間最短的那次，網路抖動造成的誤差最小。
    public var offset: Double? {
        samples.min { $0.roundTrip < $1.roundTrip }?.offset
    }

    public var roundTrip: Double? {
        samples.map(\.roundTrip).min()
    }

    public mutating func add(sentAt: Double, hostTime: Double, receivedAt: Double) {
        let roundTrip = receivedAt - sentAt
        guard roundTrip >= 0 else { return }
        samples.append(Sample(offset: hostTime - (sentAt + receivedAt) / 2, roundTrip: roundTrip))
        if samples.count > window { samples.removeFirst() }
    }
}
