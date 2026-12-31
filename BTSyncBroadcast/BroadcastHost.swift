import AVFoundation
import Network

/// 在錄製擴充功能裡開房間，把擷取到的聲音即時送給各個喇叭。
/// 放在擴充功能裡，是因為使用者切到其他 App 時主 App 會被系統暫停。
@MainActor
final class BroadcastHost {
    var onFailure: ((Error) -> Void)?

    private var listener: NWListener?
    private var connections: [UUID: PeerConnection] = [:]
    private var listening: Set<UUID> = []
    private var timeline = StreamTimeline()

    /// 每個喇叭最多積壓約 1 秒的資料，超過就丟，避免擴充功能記憶體爆掉。
    private let backlogLimit = 200 * 1024

    func start(roomName: String) {
        do {
            let listener = try NWListener(using: SyncService.parameters())
            listener.service = NWListener.Service(name: roomName, type: SyncService.type)
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    if case .failed(let error) = state { self?.onFailure?(error) }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            onFailure?(error)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        connections.values.forEach { $0.close() }
    }

    /// - Parameter capturedAt: 擷取到這段聲音時的本機時間。
    func broadcast(pcm: Data, sampleRate: Int, channels: Int, capturedAt: Double) {
        let frames = pcm.count / (2 * channels)
        let playAt = timeline.stamp(frames: frames, sampleRate: sampleRate, now: capturedAt)
        guard !listening.isEmpty else { return }
        let chunk = AudioChunk(playAt: playAt, sampleRate: sampleRate, channels: channels, pcm: pcm)
        let frame = Frame.audio(chunk.encoded())
        for id in listening {
            connections[id]?.send(frame, droppingIfBacklogOver: backlogLimit)
        }
    }

    private func accept(_ incoming: NWConnection) {
        let peer = PeerConnection(incoming, maxPayload: SyncService.maxControlBytes)
        let id = peer.id
        connections[id] = peer
        peer.onMessage = { [weak self, weak peer] message in
            guard let self, let peer else { return }
            switch message {
            case .ping(let sentAt):
                peer.send(.pong(sentAt: sentAt, hostTime: LocalClock.now()))
            case .join:
                self.listening.insert(id)
            default:
                break
            }
        }
        peer.onClose = { [weak self] in
            self?.connections[id] = nil
            self?.listening.remove(id)
        }
        peer.start()
    }
}
