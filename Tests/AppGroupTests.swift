import Foundation

@main struct AppGroupTests {
    static func main() throws {
        var passed = 0
        func check(_ value: Bool) { precondition(value); passed += 1 }
        func profile(_ entitlements: [String: Any]) throws -> Data {
            Data([0x30,0x82,0,0]) + (try PropertyListSerialization.data(fromPropertyList: ["Entitlements": entitlements, "Name": "TEST_ONLY_NO_PERSONAL_PROFILE"], format: .xml, options: 0)) + Data([0,0])
        }
        let key = "com.apple.security.application-groups", original = WinterAppGroup.originalIdentifier
        let groups = ["group.test-resign.2", "group.test-resign.3", "group.test-resign.4", "group.test-resign.1", "group.test-resign.5"]
        let parsed = WinterAppGroup.profileGroups(try profile([key: groups]))
        check(parsed == groups.sorted())
        check(WinterAppGroup.profileGroups(try profile([key: ["group.valid", "group.valid", "bad", "group.*", "group.valid\n", "../../secret"]])) == ["group.valid"])
        check(WinterAppGroup.profileGroups(try profile([key: "group.wrong-type"])) == nil)
        check(WinterAppGroup.profileGroups(try profile([:])) == nil)
        check(WinterAppGroup.profileGroups(Data("not a profile".utf8)) == nil)
        check(WinterAppGroup.profileGroups(Data("<?xml truncated".utf8)) == nil)
        check(WinterAppGroup.profileGroups(Data(repeating: 65, count: 2_000_001)) == nil)
        check(WinterAppGroup.profileGroups(try profile([key: Array(repeating: "group.x", count: 129)])) == nil)
        check(WinterAppGroup.candidates([groups, groups.reversed().map { $0 }, groups.sorted()]) == groups.sorted())
        check(WinterAppGroup.candidates([[original] + groups, groups + [original], [original] + groups]).first == original)
        check(WinterAppGroup.candidates([groups, ["group.test-resign.3", "group.extension-only"], groups]) == ["group.test-resign.3"])
        check(WinterAppGroup.candidates([groups, ["group.unrelated"], groups]).isEmpty)
        check(WinterAppGroup.candidates([nil, nil, nil]) == [original])
        check(WinterAppGroup.candidates([groups, nil, groups]) == [original])
        check(WinterAppGroup.choose([parsed, parsed, parsed], access: { _ in nil }) == nil)
        var tried: [String] = []
        let selected = WinterAppGroup.choose([parsed, parsed, parsed]) { group in
            tried.append(group)
            return group.hasSuffix(".2") ? URL(fileURLWithPath: "/test/authorized") : nil
        }
        check(selected?.identifier == "group.test-resign.2" && tried == ["group.test-resign.1", "group.test-resign.2"])
        check(selected?.url.path == "/test/authorized")
        let app = URL(fileURLWithPath: "/test/Winter.app", isDirectory: true)
        check(WinterAppGroup.appURL(for: app) == app)
        check(WinterAppGroup.appURL(for: app.appendingPathComponent("PlugIns/WinterScreenBroadcast.appex"))?.path == app.path)
        check(WinterAppGroup.appURL(for: app.appendingPathComponent("PlugIns/YuyuanBridgeWidget.appex"))?.path == app.path)
        check(WinterAppGroup.appURL(for: URL(fileURLWithPath: "/test/Other.appex")) == nil)
        check(WinterAppGroup.appURL(for: app.appendingPathComponent("Other/Other.appex")) == nil)
        print("Winter App Group: \(passed) checks passed")
    }
}
