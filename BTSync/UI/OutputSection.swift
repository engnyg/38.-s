import SwiftUI

/// 目前輸出的喇叭與延遲補償。
struct OutputSection: View {
    @Bindable var player: SyncPlayer

    var body: some View {
        Section {
            LabeledContent("輸出裝置", value: player.routeName)
            VStack(alignment: .leading) {
                Text("延遲補償：\(Int(player.trimMilliseconds)) ms")
                Slider(value: $player.trimMilliseconds, in: -500...500, step: 5) {
                    Text("延遲補償")
                } minimumValueLabel: {
                    Text("晚")
                } maximumValueLabel: {
                    Text("早")
                } onEditingChanged: { editing in
                    if !editing { player.reschedule() }
                }
            }
            if let error = player.errorText {
                Text(error).foregroundStyle(.red)
            }
        } header: {
            Text("這支手機的喇叭")
        } footer: {
            Text("這個喇叭聽起來比別人慢就往「早」調，比別人快就往「晚」調。")
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    let total = Int(max(0, seconds))
    return String(format: "%d:%02d", total / 60, total % 60)
}
