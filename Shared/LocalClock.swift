import AVFoundation

enum LocalClock {
    /// 與 AVAudioTime 的 hostTime 同一個時基。
    static func now() -> Double {
        AVAudioTime.seconds(forHostTime: mach_absolute_time())
    }
}
