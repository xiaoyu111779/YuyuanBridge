import Foundation
import Security

final class VertexMockProtocol: URLProtocol {
    static var handler: ((URLRequest, Data) throws -> (Int, Data))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            var body = request.httpBody ?? Data()
            if let stream = request.httpBodyStream { stream.open(); defer { stream.close() }; var buffer = [UInt8](repeating: 0, count: 4096); while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; body.append(contentsOf: buffer.prefix(n)) } }
            let (code, data) = try Self.handler(request, body)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@main struct VertexTests {
    static var count = 0
    static func check(_ condition: Bool, _ message: String) { precondition(condition, message); count += 1 }
    static func rejects(_ message: String, _ work: () throws -> Void) { do { try work(); preconditionFailure(message) } catch { count += 1 } }
    static func json(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
    static func decode(_ value: String) -> Data { var s = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); while s.count % 4 != 0 { s += "=" }; return Data(base64Encoded: s)! }
    static func der(_ tag: UInt8, _ value: Data) -> Data {
        let n = value.count; var prefix: [UInt8] = [tag]
        if n < 128 { prefix.append(UInt8(n)) } else if n < 256 { prefix += [0x81, UInt8(n)] } else { prefix += [0x82, UInt8(n >> 8), UInt8(n & 255)] }
        return Data(prefix) + value
    }
    @MainActor static func main() async throws {
        var error: Unmanaged<CFError>?
        let privateKey = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048, kSecAttrIsPermanent: false] as CFDictionary, &error)!
        let publicKey = SecKeyCopyPublicKey(privateKey)!, raw = SecKeyCopyExternalRepresentation(privateKey, &error)! as Data
        let algorithm = Data([0x30,0x0d,0x06,0x09,0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x01,0x05,0x00])
        let pkcs8 = der(0x30, Data([0x02,0x01,0x00]) + algorithm + der(0x04, raw))
        let pem = "-----BEGIN PRIVATE KEY-----\n" + pkcs8.base64EncodedString(options: .lineLength64Characters) + "\n-----END PRIVATE KEY-----"
        let account = ["type":"service_account", "project_id":"winter-test", "client_email":"winter@winter-test.iam.gserviceaccount.com", "private_key":pem, "private_key_id":"test-only", "token_uri":WinterVertex.tokenURL.absoluteString]
        let accountJSON = String(data: try json(account), encoding: .utf8)!, credential = try WinterVertexCredential(json: accountJSON)
        check(credential.project == "winter-test", "Project must come from service account")
        let pastedJSON = "\n  " + String(data: try JSONSerialization.data(withJSONObject: account, options: [.prettyPrinted]), encoding: .utf8)! + "\n"
        check(try WinterVertexCredential(json: pastedJSON.trimmingCharacters(in: .whitespacesAndNewlines)).project == "winter-test", "Pasted multiline JSON must import")
        for pasted in [pem, "{\"type\":\"service_account\"}", String(repeating: " ", count: 64001)] {
            rejects("Incomplete or oversized pasted credentials accepted") { _ = try WinterVertexCredential(json: pasted) }
        }
        let assertion = try credential.assertion(now: Date(timeIntervalSince1970: 1700000000)), parts = assertion.split(separator: ".").map(String.init)
        let claims = try JSONSerialization.jsonObject(with: decode(parts[1])) as! [String: Any]
        check(claims["aud"] as? String == WinterVertex.tokenURL.absoluteString && claims["scope"] as? String == "https://www.googleapis.com/auth/cloud-platform", "Wrong OAuth audience/scope")
        check(claims["exp"] as? Int == 1700003600 && claims["iat"] as? Int == 1700000000, "JWT lifetime must be one hour")
        check(SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData, decode(parts[2]) as CFData, &error), "Google PKCS8 JWT signature must verify with original public key")
        for (field,value) in [("token_uri","https://evil.example/token"),("project_id","winter/../../evil"),("type","authorized_user"),("private_key","not-a-key")] {
            var broken = account; broken[field] = value; rejects("Invalid account accepted") { _ = try WinterVertexCredential(json: String(data: json(broken), encoding: .utf8)!) }
        }
        for (region,host) in [("global","aiplatform.googleapis.com"),("us","aiplatform.us.rep.googleapis.com"),("eu","aiplatform.eu.rep.googleapis.com"),("us-central1","us-central1-aiplatform.googleapis.com")] {
            let url = try WinterVertex.endpoint(project: "winter-test", region: region, model: "gemini-4-argon"); check(url.host == host && url.path.hasSuffix("gemini-4-argon:generateContent"), "Wrong Vertex endpoint")
        }
        rejects("Region injection accepted") { _ = try WinterVertex.endpoint(project: "winter-test", region: "evil.example", model: "gemini-4-argon") }
        rejects("Model injection accepted") { _ = try WinterVertex.endpoint(project: "winter-test", region: "global", model: "gemini-x?key=secret") }
        let frame = Data([0xff,0xd8,0x01,0x02,0xff,0xd9]), messages = [["role":"system","content":"ROLE_WORLD_STORY"],["role":"user","content":"USER_MESSAGE"],["role":"assistant","content":"CHAR_MESSAGE"]]
        let payload = try WinterVertex.payload(model: "gemini-4-argon", messages: messages, frame: frame, userText: "USER_SCREEN_COMMENT")
        let obj = try JSONSerialization.jsonObject(with: payload) as! [String: Any], contents = obj["contents"] as! [[String:Any]], final = contents.last!["parts"] as! [[String:Any]], generation = obj["generationConfig"] as! [String:Any]
        check((obj["systemInstruction"] as? [String:Any])?["parts"] as? [[String:String]] == [["text":"ROLE_WORLD_STORY"]], "Role context lost")
        check(contents[1]["role"] as? String == "model", "Assistant role must map to model")
        check((final.last?["inlineData"] as? [String:String])?["data"] == frame.base64EncodedString(), "Must send actual frame bytes")
        check((generation["thinkingConfig"] as? [String:String])?["thinkingLevel"] == "LOW" && generation["maxOutputTokens"] as? Int == 8192, "Gemini 4 must use a supported reasoning setting")
        check(!String(data: payload, encoding: .utf8)!.contains("private_key"), "Credential leaked into model prompt")
        rejects("Oversized frame accepted") { _ = try WinterVertex.payload(model: "gemini-4-argon", messages: messages, frame: Data(repeating: 1, count: 650001), userText: "") }
        func reply(_ finish: String = "STOP", thoughtOnly: Bool = false) throws -> Data { try json(["candidates":[["finishReason":finish,"content":["parts": thoughtOnly ? [["thought":true,"text":"DO_NOT_SHOW_THOUGHT"]] : [["thought":true,"text":"DO_NOT_SHOW_THOUGHT"],["text":"{\"speak\":false}"]]]]]]) }
        check(try WinterVertex.text(reply()) == "{\"speak\":false}", "Thought text must not appear in chat")
        rejects("Incomplete response accepted") { _ = try WinterVertex.text(reply("MAX_TOKENS")) }
        rejects("Thought-only response accepted") { _ = try WinterVertex.text(reply(thoughtOnly:true)) }
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [VertexMockProtocol.self]; config.httpCookieStorage = nil
        let session = URLSession(configuration: config); defer { session.invalidateAndCancel() }
        var instant = Date(timeIntervalSince1970:1700000000), oauth = 0, calls = 0, nextCode = 200
        VertexMockProtocol.handler = { request, body in
            if request.url == WinterVertex.tokenURL {
                oauth += 1; precondition(request.httpMethod == "POST" && request.value(forHTTPHeaderField:"Content-Type") == "application/x-www-form-urlencoded")
                let encoded = String(data:body,encoding:.utf8)!; precondition(encoded.hasPrefix("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=")); precondition(!encoded.contains("PRIVATE KEY"))
                return (200,try json(["access_token":"test-token-\(oauth)","expires_in":3600]))
            }
            calls += 1; precondition(request.url?.host == "aiplatform.googleapis.com" && request.value(forHTTPHeaderField:"Authorization") == "Bearer test-token-\(oauth)")
            precondition(!String(data:body,encoding:.utf8)!.contains("private_key"))
            return (nextCode, nextCode == 200 ? try reply() : Data("PRIVATE_PROVIDER_ERROR_MUST_NOT_LEAK".utf8))
        }
        let client = try WinterVertexClient(json: accountJSON, session: session, now: { instant })
        func comment() async throws -> String { try await client.comment(region:"global",model:"gemini-4-argon",messages:messages,frame:frame,userText:"") }
        _ = try await comment(); _ = try await comment(); check(oauth == 1 && calls == 2, "Valid access token should be reused")
        instant = instant.addingTimeInterval(3550); _ = try await comment(); check(oauth == 2 && calls == 3, "Token must refresh before expiry")
        nextCode = 401
        do { _ = try await comment(); preconditionFailure("401 accepted") } catch { check(oauth == 2 && calls == 4 && !(error as NSError).domain.contains("PRIVATE_PROVIDER"), "No automatic paid retry or raw provider error") }
        nextCode = 200; _ = try await comment(); check(oauth == 3 && calls == 5, "Explicit retry must renew invalid token")
        let cancelled = Task { try await comment() }; cancelled.cancel()
        do { _ = try await cancelled.value; preconditionFailure("Cancelled task ran") } catch { check(calls == 5, "Cancelled task sent another image") }
        print("Winter Vertex: \(count) checks passed")
    }
}
