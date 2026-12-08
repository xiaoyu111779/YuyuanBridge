import Foundation
import UIKit
import Combine

private final class WinterNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor final class WinterScreenBridge: ObservableObject {
    static let shared = WinterScreenBridge()
    @Published var showPanel = false
    @Published var pendingOrigin = ""
    @Published var error = ""
    @Published var working = false
    @Published var receipts: [WinterScreenReceipt] = []
    @Published var currentID = ""
    @Published var ready = false
    @Published var vertexAccountStatus = ""
    private var pendingToken = ""
    private var pairToken = ""
    private var pairOrigin = ""
    private var config: WinterScreenConfig?
    private var vertexClient: WinterVertexClient?
    private var captureToken = ""
    private var task: Task<Void, Never>?
    private var epoch = UUID()
    private var lastFrame: Data?
    private var lastFrameID = ""
    private var pendingEvent: WinterScreenEvent?
    private var islandLateCommentID: String?
    private var timer: Timer?
    private var requests = 0
    private let noRedirect = WinterNoRedirect()
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 75
        c.timeoutIntervalForResource = 90
        c.httpCookieStorage = nil
        return URLSession(configuration: c, delegate: noRedirect, delegateQueue: nil)
    }()
    private var file: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("winter-screen-results.json") }
    var current: WinterScreenReceipt? { receipts.first { $0.id == currentID } }
    var usesVertex: Bool { config?.provider == "vertex" }
    var usesTauri: Bool { pairOrigin == "tauri://localhost" || URL(string: pairOrigin)?.host == "tauri.localhost" }

    private init() {
        if let d = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([WinterScreenReceipt].self, from: d) {
            receipts = stored.map { r in var r = r; if ["ready", "active", "paused"].contains(r.status) { r.status = "interrupted" }; return r }
        }
        WinterCaptureSettings.set(nil)
    }
    private func save(_ next: [WinterScreenReceipt]) throws {
        let data = try JSONEncoder().encode(next)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        receipts = next
    }
    func handle(_ url: URL) -> Bool {
        guard url.scheme == "yuyuanji", let host = url.host, ["winter-pair", "winter-share", "winter-notifications"].contains(host) else { return false }
        if host == "winter-notifications" { WinterNotifications.shared.requestPermission(); return true }
        showPanel = true
        if host == "winter-pair", let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            let key = q.first { $0.name == "token" }?.value ?? "", origin = q.first { $0.name == "origin" }?.value ?? ""
            guard key.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil, WinterClientAccess.validPairOrigin(origin) else { error = "连接地址无效。"; return true }
            pendingToken = key; pendingOrigin = origin
        }
        return true
    }
    func approvePair() {
        guard !pendingToken.isEmpty else { return }
        if !pairOrigin.isEmpty && pairOrigin != pendingOrigin { stop() }
        pairToken = pendingToken; pairOrigin = pendingOrigin; pendingOrigin = ""; pendingToken = ""
        error = ""; LiveLink.shared.start()
    }
    func returnToWinter() { if let u = URL(string: pairOrigin) { UIApplication.shared.open(u) } }
    private func island(_ status: String, end: Bool = false, reply: WinterScreenEvent? = nil, late: Bool = false) {
        if end { islandLateCommentID = nil }
        else if let reply = reply { islandLateCommentID = late ? reply.id : nil }
        let view = WinterIslandPresentation(charName: current?.charName ?? "一起看小红书", status: status, events: current?.events ?? [], lateCommentID: islandLateCommentID)
        ActivityBridge.shared.handle(act: end ? "end" : "update", kind: "screen", title: view.title, subtitle: view.text, progress: 0, charName: view.title, imageSrc: WinterScreenAvatar.source(config?.avatarSource), duration: 0, position: 0, screenStatus: view.status, screenPage: view.page, screenCommentID: view.commentID, alertID: reply?.id)
    }
    func arm() {
        guard let c = config, c.expiresAt > Date().timeIntervalSince1970 * 1000 else { error = "请回 Winter 发起新的共享邀请。"; return }
        guard !usesVertex || vertexClient != nil else { error = "请先导入酒馆正在使用的 Vertex 服务账号 JSON。"; return }
        guard WinterCaptureSettings.defaults != nil else { error = "无法访问共同的共享容器，请确认主程序和扩展的签名都授权了同一个 App Group。"; return }
        captureToken = UUID().uuidString + UUID().uuidString
        WinterCaptureSettings.set(["id": c.id, "token": captureToken, "paused": "false"])
        ready = true; error = ""; island("等待你开始共享")
    }
    func pause() {
        guard let i = receipts.firstIndex(where: { $0.id == currentID }), ["active", "paused"].contains(receipts[i].status) else { return }
        let paused = receipts[i].status != "paused"
        epoch = UUID(); task?.cancel(); working = false
        var next = receipts; next[i].status = paused ? "paused" : "active"
        do { try save(next); WinterCaptureSettings.set(["id": currentID, "token": captureToken, "paused": paused ? "true" : "false"]); island(paused ? "已暂停点评" : "正在一起看") } catch { self.error = "暂停状态保存失败。" }
    }
    func stop() {
        epoch = UUID(); task?.cancel(); task = nil; working = false; ready = false; timer?.invalidate(); timer = nil
        WinterCaptureSettings.set(nil); captureToken = ""; config = nil; vertexClient = nil; vertexAccountStatus = ""; lastFrame = nil; pendingEvent = nil
        if let i = receipts.firstIndex(where: { $0.id == currentID }) {
            var next = receipts; next[i].status = "ended"
            do { try save(next) } catch { self.error = "共享已停止，但结束状态保存失败。" }
        }
        island("共享已结束", end: true)
    }
    private func install(_ c: WinterScreenConfig) throws {
        let isVertex = c.provider == "vertex"
        guard (isVertex ? c.version == 2 : c.version == 1 && (c.provider == nil || c.provider == "openai")), c.id.range(of: "^w_[\\w-]+$", options: .regularExpression) != nil, !c.owner.isEmpty, c.charName.count <= 100, c.messages.count <= 200, c.messages.allSatisfy({ ["system", "user", "assistant"].contains($0.role) }), c.messages.reduce(0, { $0 + $1.content.utf8.count }) < 900000, let u = URL(string: c.apiUrl), u.scheme == "https", u.host != nil, u.user == nil, u.password == nil, u.query == nil, u.fragment == nil, !c.model.isEmpty, c.expiresAt > Date().timeIntervalSince1970 * 1000, c.expiresAt < Date().timeIntervalSince1970 * 1000 + 3601000 else { throw NSError(domain: "共享邀请数据无效。", code: 1) }
        var vertex: WinterVertexClient?
        if isVertex {
            guard c.apiUrl == "https://aiplatform.googleapis.com", c.apiKey.isEmpty, let region = c.vertexRegion else { throw WinterVertex.failure("Vertex 连接数据无效。") }
            _ = try WinterVertex.endpoint(project: "format-check", region: region, model: c.model)
            if let json = c.vertexServiceAccount, !json.isEmpty { vertex = try WinterVertexClient(json: json, session: session) }
        } else if c.vertexServiceAccount != nil { throw WinterVertex.failure("连接类型与凭证不匹配。") }
        if c.id == currentID, config != nil { return }
        if config != nil { stop() }
        var next = receipts.filter { r in r.events.contains { !r.acknowledged.contains($0.id) } || r.status == "active" }
        guard !next.contains(where: { $0.id == c.id }), next.flatMap(\.events).count < 500 else { throw NSError(domain: "请先收取已有点评，再发起新的邀请。", code: 1) }
        next.append(WinterScreenReceipt(id: c.id, owner: c.owner, origin: pairOrigin, charName: c.charName, status: "ready", events: []))
        try save(next); config = c; vertexClient = vertex; vertexAccountStatus = vertex.map { "服务账号已导入 · " + $0.credential.project } ?? ""; currentID = c.id; requests = 0; ready = false; error = ""; epoch = UUID()
        timer?.invalidate(); timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in Task { @MainActor in if let c = self.config, c.expiresAt <= Date().timeIntervalSince1970 * 1000 { self.stop() } } }
    }
    @discardableResult func importVertexAccount(_ json: String, for id: String) -> Bool {
        guard usesVertex, currentID == id, current?.status == "ready", !ready, !working else { error = "共享会话已变化，请回到当前会话导入。"; return false }
        do { let client = try WinterVertexClient(json: json, session: session); vertexClient = client; vertexAccountStatus = "服务账号已导入 · " + client.credential.project; error = ""; return true }
        catch { self.error = (error as NSError).domain; return false }
    }
    private func append(_ e: WinterScreenEvent) throws {
        guard let i = receipts.firstIndex(where: { $0.id == currentID }) else { throw NSError(domain: "共享已失效。", code: 1) }
        if receipts[i].events.contains(where: { $0.id == e.id }) { return }
        guard receipts[i].events.count < 500 else { throw NSError(domain: "本次共享记录已满，请结束并收取点评。", code: 1) }
        var next = receipts; next[i].events.append(e); try save(next)
    }
    func retry() { if let e = pendingEvent { do { try append(e); pendingEvent = nil; error = ""; island("正在一起看", reply: e) } catch { self.error = "保存仍未完成，请稍后重试。" }; return }; if let f = lastFrame { generate(f, frameID: lastFrameID, userText: "") } }
    func say(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working, !text.isEmpty, text.count <= 2000, let frame = lastFrame, current?.status == "active" else { error = "请先共享一页画面，再发送回应。"; return }
        do { try append(WinterScreenEvent(id: UUID().uuidString, role: "user", text: text, page: "", at: Date().timeIntervalSince1970 * 1000)); generate(frame, frameID: lastFrameID, userText: text) } catch { self.error = "你的回应尚未保存，请重试。" }
    }
    private func generate(_ frame: Data, frameID: String, userText: String) {
        guard !working, pendingEvent == nil, let cfg = config, current?.status == "active" else { return }
        guard requests < 60, cfg.expiresAt > Date().timeIntervalSince1970 * 1000 else { stop(); error = "本次一起看已结束，请回 Winter 重新邀请。"; return }
        requests += 1; working = true; error = ""; let owner = epoch, id = cfg.id
        let vertex = vertexClient
        task = Task { @MainActor in
            defer {
                if self.epoch == owner {
                    self.working = false
                    // Retain at most the latest waiting page; never replay every frame.
                    if self.error.isEmpty, self.pendingEvent == nil, self.lastFrameID != frameID, let latest = self.lastFrame {
                        self.generate(latest, frameID: self.lastFrameID, userText: "")
                    }
                }
            }
            do {
                try Task.checkCancellation()
                guard self.epoch == owner, self.currentID == id else { return }
                let content: String
                if cfg.provider == "vertex" {
                    guard let vertex = vertex else { throw WinterVertex.failure("请先导入 Vertex 服务账号 JSON。") }
                    let messages = cfg.messages.map { ["role": $0.role, "content": $0.content] } + (self.current?.events.suffix(16) ?? []).map { ["role": $0.role, "content": $0.text] }
                    content = try await vertex.comment(region: cfg.vertexRegion ?? "", model: cfg.model, messages: messages, frame: frame, userText: userText)
                } else {
                    var messages: [[String: Any]] = cfg.messages.map { ["role": $0.role, "content": $0.content] }
                    messages += (current?.events.suffix(16) ?? []).map { ["role": $0.role, "content": $0.text] }
                    messages.append(["role": "user", "content": [["type": "text", "text": userText.isEmpty ? "这是我正在共享的一页屏幕。可以聊聊，也可以安静陪我看。" : "我说：" + userText + "。附图是刚才共享的那一页。"], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + frame.base64EncodedString()]]]])
                    var endpoint = cfg.apiUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if URL(string: endpoint)?.path.isEmpty == true { endpoint += "/v1" }
                    if !endpoint.hasSuffix("/chat/completions") { endpoint += "/chat/completions" }
                    guard let url = URL(string: endpoint), let body = try? JSONSerialization.data(withJSONObject: ["model": cfg.model, "messages": messages, "temperature": min(2, max(0, cfg.temperature)), "max_tokens": 600, "stream": false]) else { throw WinterVertex.failure("模型连接无效。") }
                    var request = URLRequest(url: url); request.httpMethod = "POST"; request.httpBody = body; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); if !cfg.apiKey.isEmpty { request.setValue("Bearer " + cfg.apiKey, forHTTPHeaderField: "Authorization") }
                    let (data, response) = try await self.session.data(for: request)
                    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count < 1000000 else { throw NSError(domain: "看图模型返回错误，请检查连接后重试。", code: 1) }
                    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                    guard let choices = json?["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any], let result = message["content"] as? String else { throw NSError(domain: "模型没有返回可用的点评。", code: 1) }
                    content = result
                }
                guard self.epoch == owner, self.currentID == id, !Task.isCancelled else { return }
                let clean = content.replacingOccurrences(of: "^```(?:json)?\\s*|\\s*```$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let parsed = try JSONSerialization.jsonObject(with: Data(clean.utf8)) as? [String: Any], let speak = parsed["speak"] as? Bool else { throw NSError(domain: "点评格式不完整，请重试。", code: 1) }
                if !speak { self.island("正在一起看"); return }
                guard let text = parsed["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 1000, let page = parsed["page"] as? String, page.count <= 100 else { throw NSError(domain: "点评格式不完整，请重试。", code: 1) }
                let e = WinterScreenEvent(id: UUID().uuidString, role: "assistant", text: text, page: page, at: Date().timeIntervalSince1970 * 1000)
                self.pendingEvent = e
                try self.append(e); self.pendingEvent = nil
                self.island("正在一起看", reply: e, late: self.lastFrameID != frameID)
            } catch { if self.epoch == owner && !Task.isCancelled { self.error = self.pendingEvent != nil ? "点评已生成，保存失败。点重试只重新保存。" : (error as NSError).domain; self.island("点评暂未完成，点开查看") } }
        }
    }
    // The legacy listener delegates only /winter/* here. Browser requests require both origin and capability.
    func route(method: String, path: String, headers: [String: String], body: Data) -> (Int, [String: Any], String) {
        let access = WinterClientAccess.browser(headers: headers, method: method, pairedOrigin: pairOrigin, token: pairToken)
        let browserOrigin = access.corsOrigin, caller = access.caller, allowed = access.originAllowed
        let capture = ["/winter/frame", "/winter/capture-start", "/winter/capture-end"].contains(path)
        if method == "OPTIONS" { return allowed ? (204, [:], browserOrigin) : (403, ["ok": false, "error": "尚未授权此网页。"], "") }
        if capture {
            guard caller.isEmpty, !captureToken.isEmpty, headers["x-winter-capture-token"] == captureToken, headers["x-winter-session"] == currentID else { return (403, ["ok": false], "") }
        } else if !access.authenticated { return (403, ["ok": false, "error": "请先在助手中确认连接。"], allowed ? browserOrigin : "") }
        do {
            if body.count > 1200000 { throw NSError(domain: "共享数据过大。", code: 1) }
            let json = body.isEmpty || capture ? [:] : ((try JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:])
            switch (method, path) {
            case ("GET", "/winter/ping"): return (200, ["ok": true, "version": 4, "screenShare": true, "notifications": true, "providers": ["openai", "vertex"]], browserOrigin)
            case ("POST", "/winter/notification-settings"):
                guard let enabled = json["enabled"] as? Bool else { throw NSError(domain: "通知设置无效。", code: 1) }
                return (200, WinterNotifications.shared.configure(enabled, origin: caller), browserOrigin)
            case ("POST", "/winter/notifications"): try WinterNotifications.shared.send(body, origin: caller)
            case ("POST", "/winter/session"): try install(JSONDecoder().decode(WinterScreenConfig.self, from: body))
            case ("GET", "/winter/results"):
                let list = receipts.filter { $0.origin == caller }.map { r in var copy = r; copy.events = r.events.filter { !r.acknowledged.contains($0.id) }; return copy }; let data = try JSONEncoder().encode(list)
                return (200, ["ok": true, "sessions": try JSONSerialization.jsonObject(with: data)], browserOrigin)
            case ("POST", "/winter/ack"):
                guard let id = json["id"] as? String, let ids = json["ids"] as? [String], ids.count <= 100 else { throw NSError(domain: "确认记录无效。", code: 1) }
                var next = receipts
                if let i = next.firstIndex(where: { $0.id == id && $0.origin == caller }) {
                    let available = Set(next[i].events.map(\.id))
                    let acknowledged = Set(next[i].acknowledged).union(ids.filter { available.contains($0) })
                    next[i].acknowledged = Array(acknowledged)
                }
                try save(next)
            case ("POST", "/winter/stop"):
                if json["id"] == nil || json["id"] as? String == currentID { stop() }
            case ("POST", "/winter/capture-start"):
                guard ready, let i = receipts.firstIndex(where: { $0.id == currentID }) else { throw NSError(domain: "尚未准备共享。", code: 1) }; var next = receipts; next[i].status = "active"; try save(next); island("正在一起看")
            case ("POST", "/winter/capture-end"): stop()
            case ("POST", "/winter/frame"):
                guard current?.status == "active", body.count <= 650000, body.starts(with: [0xff, 0xd8]), let image = UIImage(data: body), image.size.width <= 1300, image.size.height <= 1300 else { return (409, ["ok": false, "error": "共享已暂停或画面无效。"], "") }
                lastFrame = body; lastFrameID = headers["x-winter-frame"] ?? UUID().uuidString
                if !working { generate(body, frameID: lastFrameID, userText: "") }
            default: return (404, ["ok": false], browserOrigin)
            }
            return (200, ["ok": true], browserOrigin)
        } catch { self.error = (error as NSError).domain; return (400, ["ok": false, "error": self.error], browserOrigin) }
    }
}
