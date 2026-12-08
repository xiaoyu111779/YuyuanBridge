import SwiftUI
import ReplayKit
import UniformTypeIdentifiers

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
    private struct PasteRequest: Identifiable { let id = UUID(); let sessionID: String }
    @ObservedObject var screen = WinterScreenBridge.shared
    @Environment(\.dismiss) var dismiss
    @State private var text = ""
    @State private var importingVertex = false
    @State private var importSessionID = ""
    @State private var pasteRequest: PasteRequest?
    @StateObject private var vertexFile = WinterVertexFileImport()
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
                    if screen.usesVertex && !screen.ready && screen.current?.status == "ready" {
                        if screen.vertexAccountStatus.isEmpty { Text("酒馆未提供凭证，请导入同一份服务账号 JSON。").font(.footnote).foregroundColor(.secondary) }
                        else { Text(screen.vertexAccountStatus).font(.footnote).foregroundColor(.secondary) }
                        Button(screen.vertexAccountStatus.isEmpty ? "导入 Vertex 服务账号 JSON" : "更换服务账号 JSON") { importSessionID = screen.currentID; importingVertex = true }.disabled(vertexFile.isReading)
                        Button("粘贴服务账号 JSON") { vertexFile.cancel(); pasteRequest = PasteRequest(sessionID: screen.currentID) }
                        if vertexFile.isReading { ProgressView("正在读取文件…"); Button("取消读取") { vertexFile.cancel() } }
                        if !vertexFile.error.isEmpty { Text(vertexFile.error).foregroundColor(.red) }
                    }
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
        .fileImporter(isPresented: $importingVertex, allowedContentTypes: [.data]) { result in
            importingVertex = false
            switch result {
            case .success(let url):
                let owner = importSessionID
                vertexFile.read(url) { json in screen.importVertexAccount(json, for: owner) }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { vertexFile.pickerFailed() }
            }
        }
        .sheet(item: $pasteRequest) { request in WinterVertexPasteView(sessionID: request.sessionID) }
        .onChange(of: screen.currentID) { _ in vertexFile.cancel(); importingVertex = false; pasteRequest = nil }
        .onChange(of: screen.usesVertex) { active in if !active { vertexFile.cancel(); importingVertex = false; pasteRequest = nil } }
        .onDisappear { vertexFile.cancel() }
    }
    private var label: String { ["ready": "对方已接受，等待你共享", "active": "正在一起看", "paused": "点评已暂停", "ended": "共享已结束", "interrupted": "共享已中断"][screen.current?.status ?? ""] ?? "等待邀请" }
}

private struct WinterVertexPasteView: View {
    let sessionID: String
    @ObservedObject private var screen = WinterScreenBridge.shared
    @Environment(\.dismiss) private var dismiss
    @State private var json = ""
    @State private var error = ""

    var body: some View {
        NavigationView {
            Form {
                Section("服务账号 JSON") {
                    TextEditor(text: $json)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 240)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .accessibilityLabel("服务账号 JSON 内容")
                    PasteButton(payloadType: String.self) { values in json = values.first ?? ""; error = "" }
                }
                if json.utf8.count > 64000 { Text("服务账号 JSON 不能超过 64 KB。").foregroundColor(.red) }
                if !error.isEmpty { Text(error).foregroundColor(.red) }
            }
            .navigationTitle("粘贴服务账号 JSON")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { json = ""; dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入") {
                        if screen.importVertexAccount(json.trimmingCharacters(in: .whitespacesAndNewlines), for: sessionID) { json = ""; dismiss() }
                        else { error = screen.error }
                    }.disabled(json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || json.utf8.count > 64000)
                }
            }
        }
        .onDisappear { json = ""; error = "" }
    }
}
