import Foundation
import UIKit
import UserNotifications
import CryptoKit

@MainActor final class WinterNotifications {
    static let shared = WinterNotifications()
    private let center = UNUserNotificationCenter.current()
    private var allowed = false
    private var enabled: Set<String>
    private var gate: WinterNotificationGate
    private init() {
        enabled = Set(UserDefaults.standard.stringArray(forKey: "winter.notifications.origins") ?? [])
        gate = WinterNotificationGate(delivered: UserDefaults.standard.stringArray(forKey: "winter.notifications.delivered") ?? [])
        refresh()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in Task { @MainActor in self.refresh() } }
    }
    func refresh() {
        center.getNotificationSettings { settings in Task { @MainActor in
            self.allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
            AppStore.shared.notifyGranted = self.allowed
        } }
    }
    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in Task { @MainActor in
            self.allowed = ok; AppStore.shared.notifyGranted = ok
            AppStore.shared.append(ok ? "通知权限：已允许，请返回 Winter。" : "请在 iPhone 设置 → 通知 → winter助手中允许通知。")
        } }
    }
    func configure(_ value: Bool, origin: String) -> [String: Any] {
        if value { enabled.insert(origin) } else { enabled.remove(origin); center.removePendingNotificationRequests(withIdentifiers: gate.cancel()) }
        UserDefaults.standard.set(Array(enabled), forKey: "winter.notifications.origins")
        refresh()
        return ["ok": true, "authorized": allowed, "enabled": value]
    }
    func send(_ data: Data, origin: String) throws {
        guard enabled.contains(origin) else { throw failure("消息通知已关闭。") }
        guard allowed else { refresh(); throw failure("请在 winter助手中允许通知，再接收消息提醒。") }
        let packet = try JSONDecoder().decode(WinterNotificationContent.self, from: data)
        guard packet.valid else { throw failure("通知内容无效。") }
        let hash = SHA256.hash(data: Data((origin + "|" + packet.id).utf8)).map { String(format: "%02x", $0) }.joined()
        let id = "winter-message-" + hash
        guard let revision = gate.reserve(id) else { return }
        let content = UNMutableNotificationContent()
        content.title = packet.title; content.body = packet.body; content.sound = .default
        content.threadIdentifier = "winter-messages"
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in Task { @MainActor in
            guard self.gate.finish(id, revision: revision, success: error == nil), self.enabled.contains(origin) else {
                self.center.removePendingNotificationRequests(withIdentifiers: [id]); return
            }
            if error == nil { UserDefaults.standard.set(self.gate.delivered, forKey: "winter.notifications.delivered") }
            else { AppStore.shared.append("消息通知未能提交：\(error!.localizedDescription)") }
        } }
    }
    private func failure(_ text: String) -> NSError { NSError(domain: text, code: 1) }
}
