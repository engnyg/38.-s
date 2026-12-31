import Foundation
import Network

enum SyncService {
    static let type = "_btsync._tcp"
    static let maxTrackBytes = 200 * 1024 * 1024
    static let maxControlBytes = 64 * 1024

    static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true          // ping/pong 不要被合併延遲
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }
}

/// 一條 TCP 連線加上封包解析。所有 callback 都在主執行緒。
@MainActor
final class PeerConnection {
    let id = UUID()
    var onReady: (() -> Void)?
    var onMessage: ((Message) -> Void)?
    var onBlob: ((Data) -> Void)?
    var onAudio: ((Data) -> Void)?
    var onClose: (() -> Void)?

    private let connection: NWConnection
    private var decoder: FrameDecoder
    private var closed = false
    private var backlog = 0

    init(_ connection: NWConnection, maxPayload: Int) {
        self.connection = connection
        decoder = FrameDecoder(maxPayload: maxPayload)
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .ready:
                    self?.onReady?()
                    self?.receive()
                case .failed, .cancelled:
                    self?.close()
                default:
                    break
                }
            }
        }
        connection.start(queue: .main)
    }

    func send(_ message: Message) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        send(.control(data))
    }

    func send(_ frame: Frame) {
        transmit(frame.encoded())
    }

    /// 即時資料用：對方收太慢時寧可丟掉，也不要一直堆在記憶體。
    func send(_ frame: Frame, droppingIfBacklogOver limit: Int) {
        guard backlog <= limit else { return }
        transmit(frame.encoded())
    }

    private func transmit(_ data: Data) {
        let size = data.count
        backlog += size
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                self?.backlog -= size
                if error != nil { self?.close() }
            }
        })
    }

    func close() {
        guard !closed else { return }
        closed = true
        connection.cancel()
        onClose?()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                do {
                    for frame in try self.decoder.append(data ?? Data()) {
                        switch frame {
                        case .control(let json):
                            self.onMessage?(try JSONDecoder().decode(Message.self, from: json))
                        case .blob(let blob):
                            self.onBlob?(blob)
                        case .audio(let audio):
                            self.onAudio?(audio)
                        }
                    }
                } catch {
                    self.close()
                    return
                }
                if isComplete || error != nil {
                    self.close()
                } else {
                    self.receive()
                }
            }
        }
    }
}
