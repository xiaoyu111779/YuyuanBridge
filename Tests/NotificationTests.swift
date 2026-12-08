import Foundation

@main struct NotificationTests {
    static func main() throws {
        var count = 0
        func check(_ value: Bool) { precondition(value); count += 1 }
        let id = String(repeating: "a", count: 64)
        let raw = ["version": 1, "id": id, "title": "许今闻", "body": "我到楼下了。"] as [String: Any]
        let packet = try JSONDecoder().decode(WinterNotificationContent.self, from: JSONSerialization.data(withJSONObject: raw))
        check(packet.valid && packet.title == "许今闻" && packet.body == "我到楼下了。")
        check(!packet.title.contains("winter") && !packet.body.contains("winter"))
        for change in [["version":2],["id":"../other"],["title":" "],["title":String(repeating:"人",count:81)],["body":"\n"],["body":String(repeating:"字",count:2001)]] as [[String: Any]] {
            let changed = raw.merging(change) { _, new in new }
            check(!(try JSONDecoder().decode(WinterNotificationContent.self, from: JSONSerialization.data(withJSONObject: changed))).valid)
        }
        var gate = WinterNotificationGate()
        let first = gate.reserve(id)!
        check(gate.reserve(id) == nil)
        check(gate.finish(id, revision:first, success:false))
        let retry = gate.reserve(id)!
        check(gate.finish(id, revision:retry, success:true))
        check(gate.reserve(id) == nil)
        var restored = WinterNotificationGate(delivered: gate.delivered)
        check(restored.reserve(id) == nil)
        let second = restored.reserve("second")!
        check(restored.cancel() == ["second"])
        check(!restored.finish("second", revision:second, success:true))
        let latest = restored.reserve("second")!
        check(restored.finish("second", revision:latest, success:true))
        print("PASS \(count) notification content, retry, persistence and cancellation checks")
    }
}
