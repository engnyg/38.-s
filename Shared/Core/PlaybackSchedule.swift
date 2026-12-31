public struct PlaybackSchedule: Equatable, Sendable {
    /// 本機時鐘上要啟動播放器的時間。
    public let startTime: Double
    /// 從音檔的第幾秒開始。
    public let position: Double

    /// - Parameters:
    ///   - clockOffset: 主機時鐘減本機時鐘。
    ///   - outputLatency: 從播放器出聲到喇叭實際發出聲音的秒數（藍牙延遲 + 手動微調）。
    ///   - now: 本機時鐘的現在時間。
    /// - Returns: 不需要播放（暫停中或已超過曲長）時回傳 nil。
    public static func make(state: PlaybackState,
                            duration: Double,
                            clockOffset: Double,
                            outputLatency: Double,
                            now: Double,
                            minimumLead: Double = 0.1) -> PlaybackSchedule? {
        guard state.isPlaying else { return nil }

        var start = state.anchorTime - clockOffset - outputLatency
        var position = state.position
        // 已經來不及（中途加入、切換喇叭）：往後跳，追上其他人的進度。
        let earliest = now + minimumLead
        if start < earliest {
            position += earliest - start
            start = earliest
        }
        guard position < duration else { return nil }
        return PlaybackSchedule(startTime: start, position: max(0, position))
    }
}
