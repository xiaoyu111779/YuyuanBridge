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
    let avatarSource: String?
}

enum WinterScreenAvatar {
    static func source(_ raw: String?) -> String {
        guard let raw = raw, !raw.isEmpty, raw.utf8.count <= 80000 else { return "" }
        if let comma = raw.firstIndex(of: ","), ["data:image/png;base64", "data:image/jpeg;base64", "data:image/webp;base64"].contains(String(raw[..<comma])), let data = Data(base64Encoded: String(raw[raw.index(after: comma)...])), !data.isEmpty { return raw }
        guard raw.utf8.count <= 4000, let url = URL(string: raw), ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil, url.user == nil, url.password == nil else { return "" }
        return url.absoluteString
    }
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
        guard let group = YuyuanShared.group else { return nil }
        return UserDefaults(suiteName: group)
    }
    static func read() -> [String: String]? { defaults?.dictionary(forKey: key) as? [String: String] }
    static func set(_ value: [String: String]?) {
        if let value = value { defaults?.set(value, forKey: key) } else { defaults?.removeObject(forKey: key) }
    }
}
