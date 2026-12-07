import SwiftUI
import ReplayKit

struct WinterBroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 60, height: 60))
        view.preferredExtension = (Bundle.main.bundleIdentifier ?? "com.yuyuan.bridge") + ".broadcast"
        view.showsMicrophoneButton = false
        return view
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
struct WinterScreenView: View {
    @ObservedObject var screen = WinterScreenBridge.shared
    @Environment(\.dismiss) var dismiss
    @State private var text = ""
    var body: some View {
        NavigationView {
            List {
                if !screen.pendingOrigin.isEmpty {
                    Section("连接 Winter") {
                        Text(screen.pendingOrigin)
                        Button("允许此酒馆连接") { screen.approvePair() }
                    }
                }
                Section(screen.current?.charName ?? "一起刷小红书") {
                    Text(screen.current == nil ? "先在 Winter 微信里发出共享屏幕邀请。" : label)
                    if !screen.ready && screen.current?.status == "ready" { Button("准备共享") { screen.arm() } }
                    if screen.ready {
                        Text("点下方系统按钮开始广播。开启后会共享屏幕，离开小红书请暂停或结束。")
                            .font(.footnote).foregroundColor(.secondary)
                        WinterBroadcastPicker().frame(width: 60, height: 60)
                        Button(screen.current?.status == "paused" ? "继续点评" : "暂停点评") { screen.pause() }
                        Button("结束共享", role: .destructive) { screen.stop() }
                    }
                    if !screen.error.isEmpty { Text(screen.error).foregroundColor(.red); Button("重试点评 / 保存") { screen.retry() } }
                    if screen.working { ProgressView("正在看这一页…") }
                    if screen.usesTauri { Text("完成后从多任务切回 TauriTavern。").font(.footnote).foregroundColor(.secondary) }
                    else { Button("返回酒馆") { screen.returnToWinter() } }
                }
                if let current = screen.current {
                    Section("一起看的时候") {
                        ForEach(current.events) { e in VStack(alignment: .leading, spacing: 5) { if !e.page.isEmpty { Text(e.page).font(.caption).foregroundColor(.secondary) }; Text(e.role == "user" ? "你：" + e.text : e.text) } }
                        TextField("说点什么", text: $text, axis: .vertical)
                        Button("发送") { let value = text; screen.say(value); if screen.error.isEmpty { text = "" } }.disabled(screen.working)
                    }
                }
            }.navigationTitle("屏幕共享").toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("关闭") { dismiss() } } }
        }
    }
    private var label: String { ["ready": "对方已接受，等待你共享", "active": "正在一起看", "paused": "点评已暂停", "ended": "共享已结束", "interrupted": "共享已中断"][screen.current?.status ?? ""] ?? "等待邀请" }
}
