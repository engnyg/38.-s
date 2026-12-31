import Foundation
import Network
import Observation

@MainActor
@Observable
final class GuestController {
    struct Room: Identifiable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    enum Phase: Equatable {
        case browsing, connecting, syncing, joined, disconnected
    }

    let player = SyncPlayer()
    private(set) var rooms: [Room] = []
    private(set) var phase = Phase.browsing
    private(set) var roundTripMilliseconds: Double?
    private(set) var errorText: String?

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var peer: PeerConnection?
    @ObservationIgnored private var clock = ClockSync()
    @ObservationIgnored private var pingTask: Task<Void, Never>?
    @ObservationIgnored private var incomingTrack: TrackInfo?

    private let name = "iPhone-\(Int.random(in: 1000...9999))"

    func startBrowsing() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: SyncService.type, domain: nil),
                                using: SyncService.parameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                self?.rooms = results.compactMap { result in
                    guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                    return Room(name: name, endpoint: result.endpoint)
                }.sorted { $0.name < $1.name }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready: self?.errorText = nil
                case .waiting(let error), .failed(let error):
                    self?.errorText = "無法搜尋房間（請確認已允許「區域網路」權限）：\(error.localizedDescription)"
                default: break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func join(_ room: Room) {
        leave()
        phase = .connecting
        let peer = PeerConnection(NWConnection(to: room.endpoint, using: SyncService.parameters()),
                                  maxPayload: SyncService.maxTrackBytes)
        peer.onReady = { [weak self] in self?.startPinging() }
        peer.onMessage = { [weak self] in self?.handle($0) }
        peer.onBlob = { [weak self] in self?.receiveTrack($0) }
        peer.onClose = { [weak self, weak peer] in
            guard let self, self.peer === peer else { return }
            // 保留播放中的歌：斷線後喇叭繼續播完。
            self.pingTask?.cancel()
            self.peer = nil
            self.phase = .disconnected
        }
        self.peer = peer
        peer.start()
    }

    /// 離開房間、停止播放，回到房間列表。
    func leave() {
        pingTask?.cancel()
        let old = peer
        peer = nil
        old?.close()
        clock = ClockSync()
        incomingTrack = nil
        roundTripMilliseconds = nil
        player.shutdown()
        phase = .browsing
    }

    func stop() {
        leave()
        browser?.cancel()
        browser = nil
    }

    private func startPinging() {
        phase = .syncing
        pingTask = Task { [weak self] in
            var count = 0
            while !Task.isCancelled {
                self?.peer?.send(.ping(sentAt: LocalClock.now()))
                count += 1
                // 一開始密集對時，之後每 2 秒追蹤一次。
                try? await Task.sleep(for: .milliseconds(count < 6 ? 100 : 2_000))
            }
        }
    }

    private func handle(_ message: Message) {
        switch message {
        case .pong(let sentAt, let hostTime):
            clock.add(sentAt: sentAt, hostTime: hostTime, receivedAt: LocalClock.now())
            roundTripMilliseconds = clock.roundTrip.map { $0 * 1_000 }
            guard clock.sampleCount >= 5 else { return }
            player.clockOffset = clock.offset
            if phase == .syncing {
                // 對時完才要歌，避免大檔案塞住 pong。
                phase = .joined
                peer?.send(.join(name: name))
            }
        case .track(let info):
            incomingTrack = info
        case .state(let state):
            player.apply(state)
        case .ping, .join, .loaded:
            break
        }
    }

    private func receiveTrack(_ data: Data) {
        guard let info = incomingTrack else { return }
        incomingTrack = nil
        do {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("guest-track.\(info.safeFileExtension)")
            try data.write(to: url, options: .atomic)
            try player.load(url: url, info: info)
            errorText = nil
            peer?.send(.loaded(trackID: info.id))
        } catch {
            errorText = "無法播放收到的音檔：\(error.localizedDescription)"
        }
    }
}
