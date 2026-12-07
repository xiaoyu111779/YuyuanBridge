import Foundation

let token = String(repeating: "a", count: 64)
var cases = 0
func check(_ value: Bool, _ message: String) {
    precondition(value, message)
    cases += 1
}
for origin in ["https://tavern.example", "http://127.0.0.1:8000", "tauri://localhost"] {
    check(WinterClientAccess.validPairOrigin(origin), "Valid pairing origin rejected")
}
for origin in ["null", "tauri://other", "tauri://localhost:8000", "tauri://localhost/", "file:///tmp", "https://user:secret@example.com", "https://example.com/path", "https://example.com?token=secret", "https://example.com\r\nX-Test: injected"] {
    check(!WinterClientAccess.validPairOrigin(origin), "Untrusted pairing origin accepted")
}
func access(_ headers: [String: String], origin: String = "tauri://localhost", method: String = "GET") -> WinterBrowserAccess {
    WinterClientAccess.browser(headers: headers, method: method, pairedOrigin: origin, token: token)
}
check(access(["origin": "https://tavern.example", "authorization": "Bearer " + token], origin: "https://tavern.example").authenticated, "Browser auth failed")
check(!access(["origin": "https://other.example", "authorization": "Bearer " + token], origin: "https://tavern.example").authenticated, "Wrong web origin accepted")
check(access(["origin": "tauri://localhost", "authorization": "Bearer " + token]).authenticated, "Direct Tauri auth failed")
let opaque = access(["origin": "null", "x-winter-client-origin": "tauri://localhost", "authorization": "Bearer " + token])
check(opaque.authenticated && opaque.caller == "tauri://localhost" && opaque.corsOrigin == "null", "Opaque Tauri response must echo the actual CORS origin")
check(!access(["origin": "null", "authorization": "Bearer " + token]).authenticated, "Bare opaque origin accepted")
check(!access(["origin": "null", "x-winter-client-origin": "tauri://localhost"]).authenticated, "Missing capability accepted")
check(!access(["origin": "null", "x-winter-client-origin": "tauri://localhost", "authorization": "Bearer wrong"]).authenticated, "Wrong capability accepted")
check(!access(["origin": "null", "x-winter-client-origin": "tauri://localhost", "authorization": "Bearer " + token], origin: "https://tavern.example").authenticated, "Opaque origin escaped paired client")
check(!access(["x-winter-client-origin": "tauri://localhost", "authorization": "Bearer " + token]).authenticated, "Missing Origin accepted")
let preflight = access(["origin": "null", "access-control-request-headers": "Authorization, X-Winter-Client-Origin"], method: "OPTIONS")
check(preflight.originAllowed && !preflight.authenticated, "Preflight must not authorize data requests")
check(!access(["origin": "null"], method: "OPTIONS").originAllowed, "Unknown opaque preflight accepted")
print("Winter client access: \(cases) checks passed")
