import SwiftUI

struct GuestView: View {
    @State private var guest: GuestController?

    var body: some View {
        List {
            if let guest {
                if let error = guest.errorText {
                    Text(error).foregroundStyle(.red)
                }
                if guest.phase == .browsing {
                    Section("附近的房間") {
                        if guest.rooms.isEmpty {
                            HStack {
                                ProgressView()
                                Text("搜尋中…")
                            }
                        }
                        ForEach(guest.rooms) { room in
                            Button(room.name) { guest.join(room) }
                        }
                    }
                } else {
                    statusSection(guest)
                    OutputSection(player: guest.player)
                }
            }
        }
        .navigationTitle("喇叭")
        .onAppear {
            if guest == nil {
                let controller = GuestController()
                controller.startBrowsing()
                guest = controller
            }
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            guest?.stop()
            guest = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func statusSection(_ guest: GuestController) -> some View {
        Section {
            switch guest.phase {
            case .connecting: Text("連線中…")
            case .syncing: Text("對時中…")
            case .joined: Text("已加入")
            case .disconnected: Text("已與房主斷線")
            case .browsing: EmptyView()
            }
            if let track = guest.player.track {
                LabeledContent("歌曲", value: track.name)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    ProgressView(value: guest.player.currentPosition, total: max(guest.player.duration, 0.1))
                }
            }
            if let roundTrip = guest.roundTripMilliseconds {
                LabeledContent("網路來回", value: "\(Int(roundTrip.rounded())) ms")
            }
            Button("離開房間", role: .destructive) { guest.leave() }
        }
    }
}
