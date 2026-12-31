import Foundation
import Network
import Observation

@MainActor
@Observable
final class HostController {
    struct Guest: Identifiable {
        let id: UUID
        var name: String
        var loadedTrackID: UUID?
    }

    let player = SyncPlayer()
    private(set) var guests: [Guest] = []
    private(set) var statusText = "啟動中…"
    private(set) var errorText: String?

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connections: [UUID: PeerConnection] = [:]
    @ObservationIgnored private var trackData: Data?
    @ObservationIgnored private var endTimer: Timer?

    /// 按下播放後多久才出聲，讓指令有時間送到所有成員。
    private let lead = 1.5

    var isPlaying: Bool { player.state?.isPlaying == true }

    func start(roomName: String) {
        guard listener == nil else { return }
        player.clockOffset = 0   // 主機自己就是基準時鐘
        do {
            let listener = try NWListener(using: SyncService.parameters())
            listener.service = NWListener.Service(name: roomName, type: SyncService.type)
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready: self?.statusText = "等待成員加入：\(roomName)"
                    case .waiting(let error), .failed(let error):
                        self?.statusText = "無法開放房間（請確認已允許「區域網路」權限）：\(error.localizedDescription)"
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            statusText = "無法開放房間：\(error.localizedDescription)"
        }
        endTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopAtEnd() }
        }
    }

    func stop() {
        endTimer?.invalidate()
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.close() }
        player.shutdown()
    }

    // MARK: 曲目

    func chooseFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= SyncService.maxTrackBytes else {
                errorText = "檔案超過 200 MB"
                return
            }
            try load(Data(contentsOf: url),
                     name: url.deletingPathExtension().lastPathComponent,
                     fileExtension: url.pathExtension)
        } catch {
            errorText = "無法開啟音檔：\(error.localizedDescription)"
        }
    }

    func useTestTone() {
        do {
            try load(TestTone.wav(), name: "測試節拍音", fileExtension: "wav")
        } catch {
            errorText = "無法產生測試音：\(error.localizedDescription)"
        }
    }

    private func load(_ data: Data, name: String, fileExtension: String) throws {
        let info = TrackInfo(name: name, fileExtension: fileExtension)
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("host-track.\(info.safeFileExtension)")
        try data.write(to: local, options: .atomic)
        try player.load(url: local, info: info)   // 打不開就丟錯，不會送給成員
        trackData = data
        errorText = nil
        publish(PlaybackState(trackID: info.id, isPlaying: false, position: 0, anchorTime: 0))
        joinedConnections().forEach { sendTrack(to: $0) }
    }

    // MARK: 播放控制

    func play() {
        guard let track = player.track else { return }
        var position = player.currentPosition
        if position >= player.duration - 0.1 { position = 0 }
        publish(PlaybackState(trackID: track.id, isPlaying: true, position: position,
                              anchorTime: LocalClock.now() + lead))
    }

    func pause() {
        guard let track = player.track else { return }
        publish(PlaybackState(trackID: track.id, isPlaying: false,
                              position: player.currentPosition, anchorTime: 0))
    }

    func seek(to position: Double) {
        guard let track = player.track else { return }
        publish(PlaybackState(trackID: track.id, isPlaying: isPlaying, position: position,
                              anchorTime: isPlaying ? LocalClock.now() + lead : 0))
    }

    private func stopAtEnd() {
        guard isPlaying, let track = player.track, player.currentPosition >= player.duration else { return }
        publish(PlaybackState(trackID: track.id, isPlaying: false, position: 0, anchorTime: 0))
    }

    private func publish(_ state: PlaybackState) {
        player.apply(state)
        joinedConnections().forEach { $0.send(.state(state)) }
    }

    // MARK: 成員

    private func joinedConnections() -> [PeerConnection] {
        guests.compactMap { connections[$0.id] }
    }

    private func accept(_ incoming: NWConnection) {
        let peer = PeerConnection(incoming, maxPayload: SyncService.maxControlBytes)
        let id = peer.id
        connections[id] = peer
        peer.onMessage = { [weak self, weak peer] message in
            guard let self, let peer else { return }
            self.handle(message, from: peer)
        }
        peer.onClose = { [weak self] in
            self?.connections[id] = nil
            self?.guests.removeAll { $0.id == id }
        }
        peer.start()
    }

    private func handle(_ message: Message, from peer: PeerConnection) {
        switch message {
        case .ping(let sentAt):
            peer.send(.pong(sentAt: sentAt, hostTime: LocalClock.now()))
        case .join(let name):
            guard !guests.contains(where: { $0.id == peer.id }) else { return }
            guests.append(Guest(id: peer.id, name: String(name.prefix(40))))
            sendTrack(to: peer)
        case .loaded(let trackID):
            guard let index = guests.firstIndex(where: { $0.id == peer.id }) else { return }
            guests[index].loadedTrackID = trackID
        case .pong, .track, .state:
            break
        }
    }

    private func sendTrack(to peer: PeerConnection) {
        guard let track = player.track, let trackData else { return }
        peer.send(.track(track))
        peer.send(.blob(trackData))
        if let state = player.state { peer.send(.state(state)) }
    }
}
