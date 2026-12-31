import SwiftUI
import UniformTypeIdentifiers

struct HostView: View {
    @State private var host: HostController?
    @State private var roomName = "房間-\(Int.random(in: 1000...9999))"
    @State private var importing = false
    @State private var scrubbing: Double?

    var body: some View {
        List {
            if let host {
                Section {
                    Text(host.statusText)
                }
                trackSection(host)
                OutputSection(player: host.player)
                Section("成員（\(host.guests.count)）") {
                    ForEach(host.guests) { guest in
                        let ready = guest.loadedTrackID != nil && guest.loadedTrackID == host.player.track?.id
                        LabeledContent(guest.name, value: ready ? "已就緒" : "等待中")
                    }
                }
            }
        }
        .navigationTitle("房主")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            if case .success(let url) = result { host?.chooseFile(url) }
        }
        .onAppear {
            if host == nil {
                let controller = HostController()
                controller.start(roomName: roomName)
                host = controller
            }
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            host?.stop()
            host = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    @ViewBuilder
    private func trackSection(_ host: HostController) -> some View {
        Section("歌曲") {
            Button("從「檔案」選擇音樂") { importing = true }
            Button("使用測試節拍音") { host.useTestTone() }
            if let error = host.errorText {
                Text(error).foregroundStyle(.red)
            }
            if let track = host.player.track {
                Text(track.name).font(.headline)
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let position = scrubbing ?? host.player.currentPosition
                    VStack {
                        Slider(value: Binding(get: { position }, set: { scrubbing = $0 }),
                               in: 0...max(host.player.duration, 0.1)) { editing in
                            if !editing, let target = scrubbing {
                                host.seek(to: target)
                                scrubbing = nil
                            }
                        }
                        HStack {
                            Text(formatTime(position))
                            Spacer()
                            Text(formatTime(host.player.duration))
                        }
                        .font(.caption.monospacedDigit())
                    }
                }
                Button {
                    host.isPlaying ? host.pause() : host.play()
                } label: {
                    Label(host.isPlaying ? "暫停" : "全部一起播放",
                          systemImage: host.isPlaying ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
