/// 房主端：替擷取到的聲音標上播放時間。
public struct StreamTimeline {
    /// 擷取後多久才播出，吸收網路抖動與藍牙延遲。
    public let delay: Double
    private var next: Double?

    public init(delay: Double = 1.0) {
        self.delay = delay
    }

    /// 連續的聲音給連續的時間；中斷或偏差太大時重新定位。
    public mutating func stamp(frames: Int, sampleRate: Int, now: Double) -> Double {
        let target = now + delay
        var playAt = next ?? target
        if abs(playAt - target) > 0.25 { playAt = target }
        next = playAt + Double(frames) / Double(sampleRate)
        return playAt
    }
}

/// 喇叭端：決定收到的每一段聲音要怎麼排進播放器。
public struct StreamScheduler {
    public enum Action: Equatable {
        /// 重新啟動播放器，在本機時間 `startTime` 開始播這一段。
        case restart(startTime: Double)
        /// 接在佇列後面，前面先補這麼多個靜音取樣。
        case append(silenceFrames: Int)
        /// 來不及播了，丟掉。
        case drop
    }

    /// 佇列播完時，對應的主機時間。
    private var queuedEnd: Double?

    public init() {}

    public mutating func reset() {
        queuedEnd = nil
    }

    public mutating func handle(playAt: Double, frames: Int, sampleRate: Int,
                                clockOffset: Double, outputLatency: Double, now: Double,
                                minimumLead: Double = 0.05) -> Action {
        let rate = Double(sampleRate)
        let duration = Double(frames) / rate

        if let end = queuedEnd {
            let gap = playAt - end
            let ranDry = end - clockOffset - outputLatency < now
            if !ranDry, gap > -0.02, gap < 2 {
                let silence = gap > 0.002 ? Int((gap * rate).rounded()) : 0
                queuedEnd = end + Double(silence) / rate + duration
                return .append(silenceFrames: silence)
            }
        }

        let start = playAt - clockOffset - outputLatency
        guard start >= now + minimumLead else {
            queuedEnd = nil
            return .drop
        }
        queuedEnd = playAt + duration
        return .restart(startTime: start)
    }
}
