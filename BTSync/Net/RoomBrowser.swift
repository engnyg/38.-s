import Foundation
import Network
import Observation

/// 用 Bonjour 找附近的房間。第一次使用會跳出「區域網路」權限詢問。
@MainActor
@Observable
final class RoomBrowser {
    struct Room: Identifiable {
        let name: String
        let endpoint: NWEndpoint
        var id: String { name }
    }

    private(set) var rooms: [Room] = []
    private(set) var errorText: String?

    @ObservationIgnored private var browser: NWBrowser?

    func start() {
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

    func stop() {
        browser?.cancel()
        browser = nil
    }
}
