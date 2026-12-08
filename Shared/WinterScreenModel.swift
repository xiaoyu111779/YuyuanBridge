import Foundation

struct WinterScreenConfig: Decodable {
    let version: Int
    let id: String
    let owner: String
    let source: String
    let charName: String
    let userName: String
    let messages: [WinterPromptMessage]
    let apiUrl: String
    let apiKey: String
    let model: String
    let temperature: Double
    let expiresAt: Double
    let provider: String?
    let vertexRegion: String?
    let vertexServiceAccount: String?
}
struct WinterPromptMessage: Codable { let role: String; let content: String }
struct WinterScreenEvent: Codable, Identifiable {
    let id: String
    let role: String
    let text: String
    let page: String
    let at: Double
}
struct WinterScreenReceipt: Codable, Identifiable {
    let id: String
    let owner: String
    let origin: String
    let charName: String
    var status: String
    var events: [WinterScreenEvent]
    var acknowledged: [String] = []
}
enum WinterCaptureSettings {
    static let key = "winter.screen.capture"
    static var defaults: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: YuyuanShared.group) != nil else { return nil }
        return UserDefaults(suiteName: YuyuanShared.group)
    }
    static func read() -> [String: String]? { defaults?.dictionary(forKey: key) as? [String: String] }
    static func set(_ value: [String: String]?) {
        if let value = value { defaults?.set(value, forKey: key) } else { defaults?.removeObject(forKey: key) }
    }
}
