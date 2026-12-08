import Foundation

// Storage is not exercised here; use the production receipt and presentation types.
enum YuyuanShared { static let group: String? = nil }

@main struct IslandTests {
    static func main() throws {
        var passed = 0
        func check(_ value: Bool) { precondition(value); passed += 1 }
        func event(_ id: String, _ text: String, role: String = "assistant") -> WinterScreenEvent {
            WinterScreenEvent(id: id, role: role, text: text, page: "纸箱里的猫", at: 1)
        }
        let first = event("first", "这只猫真的把纸箱当家了。")
        var receipt = WinterScreenReceipt(id: "session", owner: "owner", origin: "https://test.invalid", charName: "许", status: "active", events: [first])
        receipt = try JSONDecoder().decode(WinterScreenReceipt.self, from: JSONEncoder().encode(receipt))
        func present(_ status: String, late: String? = nil) -> WinterIslandPresentation {
            WinterIslandPresentation(charName: receipt.charName, status: status, events: receipt.events, lateCommentID: late)
        }
        for status in ["正在一起看", "正在一起看", "已暂停点评", "正在一起看", "点评暂未完成，点开查看"] {
            let value = present(status)
            check(value.text == first.text && value.status == status && value.commentID == first.id)
        }
        receipt.events.append(event("user", "哈哈", role: "user"))
        check(present("正在一起看").text == first.text)
        receipt.acknowledged = [first.id]
        check(present("正在一起看").commentID == first.id)
        receipt.events.append(event("blank", " \n "))
        check(present("正在一起看").commentID == first.id)
        let second = event("second", "刚才那张图也好笑。")
        receipt.events.append(second)
        check(present("正在一起看").text == second.text)
        check(present("正在一起看", late: second.id).text == "刚才那页：" + second.text)
        check(present("已暂停点评", late: second.id).text == "刚才那页：" + second.text)
        check(present("正在一起看").page == second.page)
        // An unsaved pending event must not become the visible comment.
        _ = event("unsaved", "还没有保存")
        check(present("保存失败").commentID == second.id)
        let fresh = WinterIslandPresentation(charName: "许", status: "等待你开始共享", events: [])
        check(fresh.text == "等待你开始共享" && fresh.commentID == nil && fresh.status == nil)
        var gate = WinterIslandAlertGate()
        check(!gate.consume(nil)); check(!gate.consume(""))
        check(gate.consume(first.id)); check(!gate.consume(first.id))
        check(gate.consume(second.id)); check(!gate.consume(first.id))
        gate.reset(); check(gate.consume(first.id))
        for i in 0..<150 { check(gate.consume("next-\(i)")) }
        check(!gate.consume(String(repeating: "x", count: 201)))
        for text in [String(repeating: "猫🐈\"\\\n", count: 1000), String(repeating: "\u{0000}", count: 3000), "a" + String(repeating: "\u{0301}", count: 4000)] {
            let value = WinterIslandPresentation(charName: text, status: text, events: [WinterScreenEvent(id: text, role: "assistant", text: text, page: text, at: 1)])
            // Same fields sent by ActivityBridge, plus a conservative image/date allowance.
            let state = ["kind": "screen", "title": value.title, "charName": value.title, "subtitle": value.text, "screenStatus": value.status ?? "", "screenPage": value.page ?? "", "screenCommentID": value.commentID ?? ""]
            check(try JSONEncoder().encode(state).count + 512 < 4096)
        }
        print("PASS \(passed) island comment persistence, alert deduplication and payload checks")
        let beforeAvatar = passed
        check(WinterScreenAvatar.source(nil).isEmpty)
        check(WinterScreenAvatar.source("https://images.example/portrait.png") == "https://images.example/portrait.png")
        check(WinterScreenAvatar.source("http://images.example/portrait.png") == "http://images.example/portrait.png")
        check(WinterScreenAvatar.source("data:image/png;base64,AQID") == "data:image/png;base64,AQID")
        for source in ["/thumbnail?file=character.png", "tauri://localhost/avatar.png", "file:///private/avatar.png", "javascript:alert(1)", "https://user:secret@images.example/avatar.png", "data:image/svg+xml;base64,AQID", "data:image/png;base64,???", String(repeating: "x", count: 80001)] { check(WinterScreenAvatar.source(source).isEmpty) }
        // Old clients can omit the optional avatar without breaking the invitation.
        let json = #"{"version":1,"id":"w_test","owner":"owner","source":"source","charName":"char","userName":"user","messages":[],"apiUrl":"https://model.example","apiKey":"","model":"vision","temperature":0.8,"expiresAt":123}"#
        check(try JSONDecoder().decode(WinterScreenConfig.self, from: Data(json.utf8)).avatarSource == nil)
        print("PASS \(passed - beforeAvatar) avatar source and old-client compatibility checks")
    }
}
