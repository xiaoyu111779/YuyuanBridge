import Foundation

// The latest persisted comment is content; quiet rounds and pause/error labels
// only change status. A user message must never replace the character's comment.
struct WinterIslandPresentation: Equatable {
    let title: String
    let text: String
    let status: String?
    let page: String?
    let commentID: String?

    init(charName: String, status: String, events: [WinterScreenEvent], lateCommentID: String? = nil) {
        title = Self.bounded(charName, characters: 80, jsonBytes: 240)
        let last = events.last { $0.role == "assistant" && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let label = Self.bounded(status, characters: 80, jsonBytes: 200)
        if let comment = last {
            text = Self.bounded((comment.id == lateCommentID ? "刚才那页：" : "") + comment.text, characters: 300, jsonBytes: 1500)
            self.status = label
            page = comment.page.isEmpty ? nil : Self.bounded(comment.page, characters: 80, jsonBytes: 300)
            commentID = Self.bounded(comment.id, characters: 100, jsonBytes: 160)
        } else {
            text = label; self.status = nil; page = nil; commentID = nil
        }
    }

    // ActivityKit limits encoded content to 4 KB. Budget encoded strings, including
    // escapes and long grapheme clusters, while leaving ample space for other fields.
    static func bounded(_ text: String, characters: Int, jsonBytes: Int) -> String {
        var result = "", used = 2
        let encoder = JSONEncoder()
        for character in text.prefix(characters) {
            let piece = String(character)
            guard let encoded = try? encoder.encode(piece), used + encoded.count - 2 <= jsonBytes else { break }
            used += encoded.count - 2; result += piece
        }
        return result
    }
}

struct WinterIslandAlertGate {
    private var delivered: Set<String> = []
    mutating func consume(_ id: String?) -> Bool {
        guard let id = id, !id.isEmpty, id.utf8.count <= 200, delivered.count < 500 else { return false }
        return delivered.insert(id).inserted
    }
    mutating func reset() { delivered.removeAll() }
}
