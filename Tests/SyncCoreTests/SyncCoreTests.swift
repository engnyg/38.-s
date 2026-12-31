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
        let frames: [Frame] = [.control(Data("hello".utf8)), .blob(Data()), .blob(Data(0...255))]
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
}
