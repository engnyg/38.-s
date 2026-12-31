import SwiftUI

struct ContentView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        HostView()
                    } label: {
                        Label("建立房間（選歌的手機）", systemImage: "music.note.house")
                    }
                    NavigationLink {
                        BroadcastView()
                    } label: {
                        Label("直播其他 App 的聲音", systemImage: "dot.radiowaves.left.and.right")
                    }
                    NavigationLink {
                        GuestView()
                    } label: {
                        Label("加入房間（當喇叭）", systemImage: "hifispeaker.and.homepod")
                    }
                }
                Section("使用方式") {
                    Text("1. 每支 iPhone 先在「設定 → 藍牙」各自連上一個喇叭。")
                    Text("2. 所有手機連同一個 Wi-Fi。")
                    Text("3. 一支建立房間，其他支加入。")
                    Text("4. 播「測試節拍音」，用延遲補償滑桿調到沒有回音。")
                }
                .font(.callout)
            }
            .navigationTitle("多喇叭同步")
        }
    }
}
