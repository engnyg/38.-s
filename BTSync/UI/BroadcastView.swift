import Network
import ReplayKit
import SwiftUI

/// 開始系統的「螢幕直播」，讓錄製擴充功能把其他 App 的聲音送給各喇叭。
struct BroadcastView: View {
    // 只找房間，不建立播放器，才不會打斷正在播音樂的 App。
    @State private var finder = RoomBrowser()

    var body: some View {
        List {
            Section {
                HStack {
                    BroadcastButton()
                        .frame(width: 60, height: 60)
                    Text("按左邊的按鈕，選「多喇叭直播」，再按「開始直播」。")
                }
            }
            Section("目前開著的房間") {
                if let error = finder.errorText {
                    Text(error).foregroundStyle(.red)
                }
                if finder.rooms.isEmpty {
                    Text("尚未發現房間")
                }
                ForEach(finder.rooms) { room in
                    Text(room.name)
                }
            }
            Section("接下來") {
                Text("1. 其他手機按「加入房間」，選「直播-」開頭的房間。")
                Text("2. 回到音樂或影片 App 播放。")
                Text("3. 結束時按畫面上方的紅色指示，停止直播。")
            }
            Section("注意") {
                Text("這支手機不要當喇叭：它會比其他喇叭早約 1 秒出聲。請戴耳機或把音量調小。")
                Text("影片畫面會比喇叭的聲音早約 1 秒。")
                Text("有版權保護的 App（例如部分串流服務）可能只錄到靜音，這是系統限制。")
            }
            .font(.callout)
        }
        .navigationTitle("直播 App 聲音")
        // 瀏覽房間順便觸發「區域網路」權限詢問；擴充功能自己沒辦法跳出詢問。
        .onAppear { finder.start() }
        .onDisappear { finder.stop() }
    }
}

private struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        // 側載工具會改 Bundle ID，所以從安裝好的擴充功能讀實際的值。
        picker.preferredExtension = Bundle.main.builtInPlugInsURL
            .map { $0.appendingPathComponent("BTSyncBroadcast.appex") }
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        picker.showsMicrophoneButton = false
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
