import AVFoundation
import Combine
import Observation

/// 播放房主的音檔（依 `PlaybackState`）或直播聲音（依每段的時間戳）。主機和成員共用。
@MainActor
@Observable
final class SyncPlayer {
    private(set) var track: TrackInfo?
    private(set) var duration: Double = 0
    private(set) var state: PlaybackState?
    private(set) var routeName = ""
    private(set) var errorText: String?
    private(set) var isStreaming = false
    private(set) var isStreamSilent = false

    /// 目前這個喇叭的手動延遲補償（毫秒），依喇叭名稱分別記住。
    var trimMilliseconds: Double = 0 {
        didSet { UserDefaults.standard.set(trimMilliseconds, forKey: trimKey) }
    }

    /// 主機時鐘減本機時鐘。成員在完成對時前是 nil。
    var clockOffset: Double? {
        didSet {
            guard let new = clockOffset, state?.isPlaying == true || isStreaming else { return }
            // 小抖動不重排，避免聲音斷續。
            if scheduledOffset.map({ abs($0 - new) > 0.03 }) ?? true { reschedule() }
        }
    }

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let node = AVAudioPlayerNode()
    @ObservationIgnored private var file: AVAudioFile?
    @ObservationIgnored private var scheduledOffset: Double?
    @ObservationIgnored private var scheduler = StreamScheduler()
    @ObservationIgnored private var streamFormat: AVAudioFormat?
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
        isStreaming = false
        streamFormat = nil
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
        isStreaming = false
        isStreamSilent = false
        streamFormat = nil
        scheduler.reset()
    }

    /// 停掉目前的排程，依最新的狀態、時鐘、喇叭延遲重新排。
    func reschedule() {
        node.stop()
        scheduledOffset = nil
        scheduler.reset()   // 直播模式會在下一段聲音到達時重新開始
        guard !isStreaming, let file, let track, let state, let clockOffset, state.trackID == track.id else { return }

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

    /// 直播模式：把收到的一段聲音排進播放器。
    func receive(_ chunk: AudioChunk) {
        guard let clockOffset,
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(chunk.sampleRate),
                                         channels: AVAudioChannelCount(chunk.channels)),
              let buffer = makeBuffer(chunk, format: format) else { return }

        if streamFormat != format {
            node.stop()
            engine.connect(node, to: engine.mainMixerNode, format: format)
            streamFormat = format
            isStreaming = true
            scheduler.reset()
        }
        let silent = !chunk.pcm.contains { $0 != 0 }
        if silent != isStreamSilent { isStreamSilent = silent }

        do {
            if !engine.isRunning {
                node.stop()
                scheduler.reset()
                try engine.start()
            }
        } catch {
            errorText = "無法啟動音訊：\(error.localizedDescription)"
            return
        }

        let latency = AVAudioSession.sharedInstance().outputLatency + trimMilliseconds / 1_000
        switch scheduler.handle(playAt: chunk.playAt, frames: chunk.frameCount, sampleRate: chunk.sampleRate,
                                clockOffset: clockOffset, outputLatency: latency, now: LocalClock.now()) {
        case .restart(let startTime):
            node.stop()
            node.scheduleBuffer(buffer)
            node.play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: startTime)))
            scheduledOffset = clockOffset
        case .append(let silenceFrames):
            if silenceFrames > 0,
               let gap = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(silenceFrames)),
               let channels = gap.floatChannelData {
                gap.frameLength = gap.frameCapacity
                for channel in 0..<Int(format.channelCount) {
                    channels[channel].update(repeating: 0, count: silenceFrames)
                }
                node.scheduleBuffer(gap)
            }
            node.scheduleBuffer(buffer)
        case .drop:
            node.stop()
        }
    }

    private func makeBuffer(_ chunk: AudioChunk, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard chunk.frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk.frameCount)),
              let output = buffer.floatChannelData else { return nil }
        buffer.frameLength = buffer.frameCapacity
        chunk.pcm.withUnsafeBytes { raw in
            for frame in 0..<chunk.frameCount {
                for channel in 0..<chunk.channels {
                    let sample = raw.loadUnaligned(fromByteOffset: (frame * chunk.channels + channel) * 2,
                                                   as: Int16.self)
                    output[channel][frame] = Float(Int16(littleEndian: sample)) / 32_768
                }
            }
        }
        return buffer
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
