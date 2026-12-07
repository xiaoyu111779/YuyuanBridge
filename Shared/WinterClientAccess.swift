import Foundation

struct WinterBrowserAccess {
    let caller: String
    let corsOrigin: String
    let originAllowed: Bool
    let authenticated: Bool
}

enum WinterClientAccess {
    static func validPairOrigin(_ origin: String) -> Bool {
        guard origin.rangeOfCharacter(from: .controlCharacters) == nil,
              let u = URL(string: origin), u.host != nil,
              u.user == nil, u.password == nil, u.query == nil, u.fragment == nil,
              u.path.isEmpty || u.path == "/" else { return false }
        return ["http", "https"].contains(u.scheme ?? "") || origin == "tauri://localhost"
    }

    static func browser(headers: [String: String], method: String, pairedOrigin: String, token: String) -> WinterBrowserAccess {
        let actual = headers["origin"] ?? ""
        let requested = (headers["access-control-request-headers"] ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        // Some WKWebView versions serialize tauri://localhost as an opaque origin.
        // The opaque value alone grants nothing: require the approved client and token.
        let opaqueTauri = actual == "null" && pairedOrigin == "tauri://localhost" &&
            (headers["x-winter-client-origin"] == pairedOrigin || method == "OPTIONS" && requested.contains("x-winter-client-origin"))
        let caller = opaqueTauri ? pairedOrigin : actual
        let allowed = !pairedOrigin.isEmpty && caller == pairedOrigin
        return WinterBrowserAccess(caller: caller, corsOrigin: actual, originAllowed: allowed,
            authenticated: allowed && !token.isEmpty && headers["authorization"] == "Bearer " + token)
    }
}
