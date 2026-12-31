import AVFoundation
import Combine
import Observation

enum LocalClock {
    /// 與 AVAudioTime 的 hostTime 同一個時基。
    static func now() -> Double {
        AVAudioTime.seconds(forHostTime: mach_absolute_time())
    }
}

/// 依照主機宣告的 `PlaybackState` 在指定時間點播放。主機和成員共用。
@MainActor
@Observable
final class SyncPlayer {
    private(set) var track: TrackInfo?
    private(set) var duration: Double = 0
    private(set) var state: PlaybackState?
    private(set) var routeName = ""
    private(set) var errorText: String?

    /// 目前這個喇叭的手動延遲補償（毫秒），依喇叭名稱分別記住。
    var trimMilliseconds: Double = 0 {
        didSet { UserDefaults.standard.set(trimMilliseconds, forKey: trimKey) }
    }

    /// 主機時鐘減本機時鐘。成員在完成對時前是 nil。
    var clockOffset: Double? {
        didSet {
            guard let new = clockOffset, state?.isPlaying == true else { return }
            // 小抖動不重排，避免聲音斷續。
            if scheduledOffset.map({ abs($0 - new) > 0.03 }) ?? true { reschedule() }
        }
    }

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var scheduledOffset: Double?
    @ObservationIgnored private var observers: Set<AnyCancellable> = []

    private var trimKey: String { "trim." + routeName }

    var currentPosition: Double {
        guard let state, let clockOffset else { return 0 }
        return min(duration, state.position(atHostTime: LocalClock.now() + clockOffset))
    }

    init() {
        engine.attach(node)
        activateSession()
        updateRoute()

        let names: [Notification.Name] = [
            AVAudioSession.routeChangeNotification,
            AVAudioSession.interruptionNotification,
            .AVAudioEngineConfigurationChange,
        ]
        for name in names {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    MainActor.assumeIsolated { self?.audioEnvironmentChanged(note) }
                }
                .store(in: &observers)
        }
    }

    /// 換喇叭、電話插播、音訊硬體重設之後要重新排程。
    private func audioEnvironmentChanged(_ note: Notification) {
        let interruption = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
            .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
        if interruption == .began { return }
        if interruption == .ended { activateSession() }
        updateRoute()
        reschedule()
    }

    func load(url: URL, info: TrackInfo) throws {
        let file = try AVAudioFile(forReading: url)   // 先確定打得開，再停掉舊的
        node.stop()
        engine.connect(node, to: engine.mainMixerNode, format: file.processingFormat)
        self.file = file
        track = info
        duration = Double(file.length) / file.processingFormat.sampleRate
        errorText = nil
        reschedule()
    }

    func apply(_ newState: PlaybackState) {
        state = newState
        reschedule()
    }

    func shutdown() {
        node.stop()
        engine.stop()
        state = nil
        track = nil
        file = nil
        duration = 0
        clockOffset = nil
    }

    /// 停掉目前的排程，依最新的狀態、時鐘、喇叭延遲重新排。
    func reschedule() {
        node.stop()
        scheduledOffset = nil
        guard let file, let track, let state, let clockOffset, state.trackID == track.id else { return }

        let latency = AVAudioSession.sharedInstance().outputLatency + trimMilliseconds / 1_000
        guard state.isPlaying else { return }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            errorText = "無法啟動音訊：\(error.localizedDescription)"
            return
        }
        // 啟動引擎要花時間，所以引擎跑起來之後才取現在時間。
        guard let plan = PlaybackSchedule.make(state: state, duration: duration,
                                               clockOffset: clockOffset, outputLatency: latency,
                                               now: LocalClock.now()) else { return }

        let sampleRate = file.processingFormat.sampleRate
        let startFrame = AVAudioFramePosition(plan.position * sampleRate)
        guard startFrame < file.length else { return }
        node.scheduleSegment(file, startingFrame: startFrame,
                             frameCount: AVAudioFrameCount(file.length - startFrame), at: nil)
        node.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: plan.startTime)))
        scheduledOffset = clockOffset
        errorText = nil
    }

    private func activateSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
        } catch {
            errorText = "無法啟用音訊：\(error.localizedDescription)"
        }
    }

    private func updateRoute() {
        let name = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "未知"
        guard name != routeName else { return }
        routeName = name
        trimMilliseconds = UserDefaults.standard.double(forKey: trimKey)
    }
}
