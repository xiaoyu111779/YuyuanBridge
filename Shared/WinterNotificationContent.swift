import Foundation

struct WinterNotificationContent: Decodable {
    let version: Int
    let id: String
    let title: String
    let body: String
    var valid: Bool {
        version == 1 && id.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil &&
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 80 && title.utf8.count <= 800 &&
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && body.count <= 2000 && body.utf8.count <= 16000
    }
}

struct WinterNotificationGate {
    private(set) var delivered: [String]
    private var pending: Set<String> = []
    private var revision = 0
    init(delivered: [String] = []) { self.delivered = Array(delivered.suffix(2048)) }
    mutating func reserve(_ id: String) -> Int? {
        guard !delivered.contains(id), pending.insert(id).inserted else { return nil }
        return revision
    }
    mutating func finish(_ id: String, revision: Int, success: Bool) -> Bool {
        guard self.revision == revision, pending.remove(id) != nil else { return false }
        if success { delivered.append(id); delivered = Array(delivered.suffix(2048)) }
        return true
    }
    mutating func cancel() -> [String] { revision += 1; let ids = Array(pending); pending.removeAll(); return ids }
}
