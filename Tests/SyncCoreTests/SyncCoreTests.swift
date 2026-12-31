import XCTest
@testable import SyncCore

final class SyncCoreTests: XCTestCase {
    private let track = UUID()

    private func playing(position: Double = 0, anchor: Double = 100) -> PlaybackState {
        PlaybackState(trackID: track, isPlaying: true, position: position, anchorTime: anchor)
    }

    // MARK: ClockSync

    func testOffsetFromSymmetricDelay() {
        var sync = ClockSync()
        // 主機比本機快 50 秒，單程 10ms
        sync.add(sentAt: 1.0, hostTime: 51.01, receivedAt: 1.02)
        XCTAssertEqual(sync.offset!, 50, accuracy: 1e-9)
        XCTAssertEqual(sync.roundTrip!, 0.02, accuracy: 1e-9)
    }

    func testPrefersShortestRoundTripAndExpiresOldSamples() {
        var sync = ClockSync(window: 2)
        sync.add(sentAt: 0, hostTime: 10.005, receivedAt: 0.01)
        sync.add(sentAt: 1, hostTime: 11.4, receivedAt: 1.5)
        XCTAssertEqual(sync.offset!, 10, accuracy: 1e-9)
        sync.add(sentAt: 2, hostTime: 22.01, receivedAt: 2.02)
        XCTAssertEqual(sync.sampleCount, 2)
        XCTAssertEqual(sync.offset!, 20, accuracy: 1e-9)
    }

    // MARK: PlaybackSchedule

    func testStartsEarlierByOutputLatency() {
        let plan = PlaybackSchedule.make(state: playing(), duration: 60,
                                         clockOffset: 40, outputLatency: 0.2, now: 58)
        XCTAssertEqual(plan!.startTime, 59.8, accuracy: 1e-9)
        XCTAssertEqual(plan!.position, 0, accuracy: 1e-9)
    }

    func testLateJoinerSkipsAhead() {
        let plan = PlaybackSchedule.make(state: playing(position: 5), duration: 60,
                                         clockOffset: 0, outputLatency: 0.2, now: 110, minimumLead: 0.1)
        XCTAssertEqual(plan!.startTime, 110.1, accuracy: 1e-9)
        // 喇叭在 110.3 出聲，那時主機應該播到 5 + 10.3
        XCTAssertEqual(plan!.position, 15.3, accuracy: 1e-9)
    }

    func testTwoDevicesAreAudibleAtTheSamePosition() {
        let state = playing(position: 3, anchor: 500)
        func positionHeard(at hostTime: Double, offset: Double, latency: Double, localNow: Double) -> Double {
            let plan = PlaybackSchedule.make(state: state, duration: 600, clockOffset: offset,
                                             outputLatency: latency, now: localNow)!
            return plan.position + (hostTime - offset) - (plan.startTime + latency)
        }
        let a = positionHeard(at: 520, offset: 0, latency: 0.05, localNow: 499)
        let b = positionHeard(at: 520, offset: -123.4, latency: 0.31, localNow: 633)
        XCTAssertEqual(a, b, accuracy: 1e-9)
        XCTAssertEqual(a, 23, accuracy: 1e-9)
    }

    func testNothingToPlayWhenPausedOrFinished() {
        var paused = playing()
        paused.isPlaying = false
        XCTAssertNil(PlaybackSchedule.make(state: paused, duration: 60,
                                           clockOffset: 0, outputLatency: 0, now: 0))
        XCTAssertNil(PlaybackSchedule.make(state: playing(), duration: 60,
                                           clockOffset: 0, outputLatency: 0, now: 500))
    }

    func testPositionAtHostTime() {
        XCTAssertEqual(playing(position: 2).position(atHostTime: 99), 2)
        XCTAssertEqual(playing(position: 2).position(atHostTime: 103), 5)
    }

    // MARK: Wire format

    func testFramesSurviveArbitraryChunking() throws {
        let frames: [Frame] = [.control(Data("hello".utf8)), .blob(Data()), .blob(Data(0...255)), .audio(Data([1, 2]))]
        let stream = frames.reduce(into: Data()) { $0.append($1.encoded()) }
        for chunk in [1, 3, 7, stream.count] {
            var decoder = FrameDecoder(maxPayload: 1_000)
            var decoded: [Frame] = []
            var index = 0
            while index < stream.count {
                let end = min(index + chunk, stream.count)
                decoded += try decoder.append(stream.subdata(in: index..<end))
                index = end
            }
            XCTAssertEqual(decoded, frames, "chunk size \(chunk)")
        }
    }

    func testRejectsOversizedAndUnknownFrames() {
        var small = FrameDecoder(maxPayload: 4)
        XCTAssertThrowsError(try small.append(Frame.control(Data(count: 5)).encoded()))
        var unknown = FrameDecoder(maxPayload: 4)
        XCTAssertThrowsError(try unknown.append(Data([0, 0, 0, 0, 9])))
    }

    func testMessageRoundTrip() throws {
        let messages: [Message] = [
            .ping(sentAt: 1.5), .pong(sentAt: 1.5, hostTime: 9), .join(name: "小明"),
            .loaded(trackID: track), .track(TrackInfo(name: "歌", fileExtension: "mp3")),
            .state(playing()),
        ]
        for message in messages {
            let data = try JSONEncoder().encode(message)
            XCTAssertEqual(try JSONDecoder().decode(Message.self, from: data), message)
        }
    }

    func testFileExtensionIsSanitized() {
        XCTAssertEqual(TrackInfo(name: "a", fileExtension: "mp3").safeFileExtension, "mp3")
        XCTAssertEqual(TrackInfo(name: "a", fileExtension: "../../x").safeFileExtension, "x")
        XCTAssertEqual(TrackInfo(name: "a", fileExtension: "").safeFileExtension, "audio")
    }

    func testToneHasValidWavHeader() {
        let wav = TestTone.wav(seconds: 1, sampleRate: 8_000)
        XCTAssertEqual(wav.count, 44 + 16_000)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertTrue(wav.dropFirst(44).contains { $0 != 0 })
    }

    // MARK: 直播

    func testAudioChunkRoundTripAndValidation() {
        let chunk = AudioChunk(playAt: 1234.5, sampleRate: 44_100, channels: 2, pcm: Data([1, 2, 3, 4]))
        XCTAssertEqual(AudioChunk(decoding: chunk.encoded()), chunk)
        XCTAssertEqual(chunk.frameCount, 1)
        XCTAssertNil(AudioChunk(decoding: Data(count: 13)))
        var odd = chunk
        odd.pcm = Data([1, 2, 3])
        XCTAssertNil(AudioChunk(decoding: odd.encoded()))
        var tooManyChannels = chunk
        tooManyChannels.channels = 3
        XCTAssertNil(AudioChunk(decoding: tooManyChannels.encoded()))
    }

    func testConvertsBigEndianStereo() {
        let layout = PCMLayout(channels: 2, bitsPerSample: 16, isFloat: false,
                               isBigEndian: true, isInterleaved: true)
        let result = layout.toInt16(Data([0x12, 0x34, 0xFF, 0xFE]))!
        XCTAssertEqual(result.channels, 2)
        XCTAssertEqual(result.pcm, Data([0x34, 0x12, 0xFE, 0xFF]))
    }

    func testConvertsPlanarFloatAndClamps() {
        let layout = PCMLayout(channels: 2, bitsPerSample: 32, isFloat: true,
                               isBigEndian: false, isInterleaved: false)
        var input = Data()
        for value: Float in [2, 0, -2, .nan] {   // 左聲道 2 格，接著右聲道 2 格
            withUnsafeBytes(of: value.bitPattern.littleEndian) { input.append(contentsOf: $0) }
        }
        let result = layout.toInt16(input)!
        // 交錯後：L0=max, R0=-max, L1=0, R1=0
        XCTAssertEqual(result.pcm, Data([0xFF, 0x7F, 0x01, 0x80, 0, 0, 0, 0]))
    }

    func testRejectsUnsupportedPCM() {
        let layout = PCMLayout(channels: 2, bitsPerSample: 24, isFloat: false,
                               isBigEndian: false, isInterleaved: true)
        XCTAssertNil(layout.toInt16(Data(count: 6)))
    }

    func testTimelineIsContiguousAndReanchorsAfterGap() {
        var timeline = StreamTimeline(delay: 1)
        XCTAssertEqual(timeline.stamp(frames: 4_410, sampleRate: 44_100, now: 10), 11, accuracy: 1e-9)
        // 抵達時間抖動不影響時間戳
        XCTAssertEqual(timeline.stamp(frames: 4_410, sampleRate: 44_100, now: 10.13), 11.1, accuracy: 1e-9)
        XCTAssertEqual(timeline.stamp(frames: 4_410, sampleRate: 44_100, now: 20), 21, accuracy: 1e-9)
    }

    func testStreamSchedulerStartsAppendsAndPadsGaps() {
        var scheduler = StreamScheduler()
        func handle(_ playAt: Double, now: Double) -> StreamScheduler.Action {
            scheduler.handle(playAt: playAt, frames: 100, sampleRate: 1_000,
                             clockOffset: 5, outputLatency: 0.2, now: now)
        }
        guard case .restart(let start) = handle(100, now: 94) else { return XCTFail("應該啟動") }
        XCTAssertEqual(start, 94.8, accuracy: 1e-9)
        XCTAssertEqual(handle(100.1, now: 94.1), .append(silenceFrames: 0))
        XCTAssertEqual(handle(100.5, now: 94.2), .append(silenceFrames: 300))
    }

    func testStreamSchedulerRestartsOrDrops() {
        var scheduler = StreamScheduler()
        func handle(_ playAt: Double, now: Double) -> StreamScheduler.Action {
            scheduler.handle(playAt: playAt, frames: 100, sampleRate: 1_000,
                             clockOffset: 0, outputLatency: 0, now: now)
        }
        XCTAssertEqual(handle(10, now: 9), .restart(startTime: 10))
        // 佇列早就播完了，不能直接接在後面
        XCTAssertEqual(handle(10.1, now: 12), .drop)
        XCTAssertEqual(handle(13, now: 12), .restart(startTime: 13))
        // 時間倒退
        XCTAssertEqual(handle(12.5, now: 12.1), .restart(startTime: 12.5))
        scheduler.reset()
        XCTAssertEqual(handle(20, now: 19), .restart(startTime: 20))
    }
}
