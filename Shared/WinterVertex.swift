import Foundation
import Security

enum WinterVertex {
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static func failure(_ text: String) -> NSError { NSError(domain: text, code: 1) }
    static func matches(_ value: String, _ pattern: String) -> Bool { value.range(of: pattern, options: .regularExpression) == (value.startIndex..<value.endIndex) }
    static func endpoint(project: String, region: String, model: String) throws -> URL {
        guard matches(project, "^[a-z][a-z0-9-]{4,61}[a-z0-9]$"),
              matches(region, "^(?:global|us|eu|[a-z]{2,20}-[a-z]{2,20}[1-9][0-9]?)$"),
              matches(model, "^gemini-[a-zA-Z0-9._-]{1,100}$") else { throw failure("Vertex 项目、地区或模型格式无效。") }
        let host = region == "global" ? "aiplatform.googleapis.com" : ["us", "eu"].contains(region) ? "aiplatform.\(region).rep.googleapis.com" : "\(region)-aiplatform.googleapis.com"
        return URL(string: "https://\(host)/v1/projects/\(project)/locations/\(region)/publishers/google/models/\(model):generateContent")!
    }
    static func payload(model: String, messages: [[String: String]], frame: Data, userText: String) throws -> Data {
        guard frame.count <= 650000, frame.starts(with: [0xff, 0xd8]) else { throw failure("共享图片无效。") }
        var contents: [[String: Any]] = [], system: [[String: String]] = []
        for message in messages {
            let text = message["content"] ?? "", role = message["role"] ?? ""
            guard ["system", "user", "assistant"].contains(role) else { throw failure("共享上下文角色无效。") }
            if text.isEmpty { continue }
            if role == "system" { system.append(["text": text]) }
            else { contents.append(["role": role == "assistant" ? "model" : "user", "parts": [["text": text]]]) }
        }
        let prompt = userText.isEmpty ? "这是我正在共享的一页屏幕。可以聊聊，也可以安静陪我看。" : "我说：" + userText + "。附图是刚才共享的那一页。"
        contents.append(["role": "user", "parts": [["text": prompt], ["inlineData": ["mimeType": "image/jpeg", "data": frame.base64EncodedString()]]]])
        var generation: [String: Any] = ["maxOutputTokens": 8192, "responseMimeType": "application/json"]
        if model.hasPrefix("gemini-3") || model.hasPrefix("gemini-4") { generation["thinkingConfig"] = ["thinkingLevel": "LOW"] }
        else if model.hasPrefix("gemini-2.5") { generation["thinkingConfig"] = ["thinkingBudget": 1024] }
        var body: [String: Any] = ["contents": contents, "generationConfig": generation]
        if !system.isEmpty { body["systemInstruction"] = ["parts": system] }
        return try JSONSerialization.data(withJSONObject: body)
    }
    static func text(_ data: Data) throws -> String {
        guard data.count < 1000000, let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]], let candidate = candidates.first else { throw failure("Vertex 没有返回可用点评，请检查模型或内容限制。") }
        if let finish = candidate["finishReason"] as? String, finish != "STOP" { throw failure(finish == "MAX_TOKENS" ? "Vertex 点评尚未完成，请重试。" : "Vertex 未完成本次点评，请检查模型或内容限制。") }
        guard let content = candidate["content"] as? [String: Any], let parts = content["parts"] as? [[String: Any]] else { throw failure("Vertex 没有返回可用点评。") }
        let text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw failure("Vertex 只返回了思考内容，没有完成点评。") }
        return text
    }
    static func base64URL(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

struct WinterVertexCredential {
    let project: String
    let email: String
    let keyID: String
    let key: SecKey
    init(json: String) throws {
        guard json.utf8.count <= 64000, let raw = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              raw["type"] as? String == "service_account", let project = raw["project_id"] as? String,
              let email = raw["client_email"] as? String, email.count <= 320, email.contains("@"), !email.contains(where: { $0.isWhitespace }),
              let pem = raw["private_key"] as? String,
              raw["token_uri"] == nil || raw["token_uri"] as? String == WinterVertex.tokenURL.absoluteString else { throw WinterVertex.failure("请选择完整的 Google 服务账号 JSON 文件。") }
        _ = try WinterVertex.endpoint(project: project, region: "global", model: "gemini-test")
        let kid = raw["private_key_id"] as? String ?? ""
        guard kid.count <= 200 else { throw WinterVertex.failure("服务账号密钥编号无效。") }
        let pkcs8 = pem.contains("-----BEGIN PRIVATE KEY-----"), pkcs1 = pem.contains("-----BEGIN RSA PRIVATE KEY-----")
        guard pkcs8 || pkcs1 else { throw WinterVertex.failure("服务账号需要 RSA 私钥。") }
        let encoded = pem.components(separatedBy: .newlines).filter { !$0.hasPrefix("-----") }.joined()
        guard let decoded = Data(base64Encoded: encoded) else { throw WinterVertex.failure("服务账号私钥格式无效。") }
        let bytes = pkcs8 ? try Self.unwrapPKCS8(decoded) : decoded
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(bytes as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrIsPermanent: false] as CFDictionary, &error),
              SecKeyGetBlockSize(key) >= 256, SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureMessagePKCS1v15SHA256) else { throw WinterVertex.failure("服务账号 RSA 私钥无法使用，请重新导入原始 JSON。") }
        self.project = project; self.email = email; self.keyID = kid; self.key = key
    }
    // Security imports PKCS#1 RSA keys. Google JSON contains an unencrypted PKCS#8 wrapper.
    private static func unwrapPKCS8(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        func take(_ tag: UInt8, _ index: inout Int, _ limit: Int) throws -> Range<Int> {
            guard index + 2 <= limit, bytes[index] == tag else { throw WinterVertex.failure("服务账号私钥结构无效。") }
            index += 1; let head = Int(bytes[index]); index += 1; var length = head
            if head & 128 != 0 {
                let count = head & 127; guard count > 0, count <= 4, index + count <= limit else { throw WinterVertex.failure("服务账号私钥长度无效。") }
                length = 0; for _ in 0..<count { length = length * 256 + Int(bytes[index]); index += 1 }
            }
            guard length <= limit - index else { throw WinterVertex.failure("服务账号私钥已截断。") }
            let range = index..<(index + length); index += length; return range
        }
        var outer = 0; let root = try take(0x30, &outer, bytes.count)
        guard outer == bytes.count else { throw WinterVertex.failure("服务账号私钥包含多余内容。") }
        var i = root.lowerBound; let version = try take(0x02, &i, root.upperBound)
        guard Array(bytes[version]) == [0] else { throw WinterVertex.failure("服务账号私钥版本无效。") }
        let algorithm = try take(0x30, &i, root.upperBound)
        guard Array(bytes[algorithm]) == [0x06,0x09,0x2a,0x86,0x48,0x86,0xf7,0x0d,0x01,0x01,0x01,0x05,0x00] else { throw WinterVertex.failure("服务账号私钥不是 RSA。") }
        let value = try take(0x04, &i, root.upperBound)
        guard i == root.upperBound else { throw WinterVertex.failure("服务账号私钥结构无效。") }
        return Data(bytes[value])
    }
    func assertion(now: Date) throws -> String {
        var header = ["alg": "RS256", "typ": "JWT"]; if !keyID.isEmpty { header["kid"] = keyID }
        let seconds = Int(now.timeIntervalSince1970)
        let claims: [String: Any] = ["iss": email, "scope": "https://www.googleapis.com/auth/cloud-platform", "aud": WinterVertex.tokenURL.absoluteString, "iat": seconds, "exp": seconds + 3600]
        let input = try WinterVertex.base64URL(JSONSerialization.data(withJSONObject: header)) + "." + WinterVertex.base64URL(JSONSerialization.data(withJSONObject: claims))
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, &error) else { throw WinterVertex.failure("服务账号签名失败，请重新导入 JSON。") }
        return input + "." + WinterVertex.base64URL(signature as Data)
    }
}

@MainActor final class WinterVertexClient {
    let credential: WinterVertexCredential
    private let session: URLSession
    private let now: () -> Date
    private var token = ""
    private var refreshAt = Date.distantPast
    init(json: String, session: URLSession, now: @escaping () -> Date = Date.init) throws {
        self.credential = try WinterVertexCredential(json: json); self.session = session; self.now = now
    }
    private func accessToken() async throws -> String {
        try Task.checkCancellation()
        if !token.isEmpty && now() < refreshAt { return token }
        let assertion = try credential.assertion(now: now())
        var request = URLRequest(url: WinterVertex.tokenURL); request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=" + assertion).utf8)
        let (data, response) = try await session.data(for: request); try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw WinterVertex.failure("Vertex 服务账号认证失败，请检查 JSON 和手机时间。") }
        guard data.count < 32000, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = json["access_token"] as? String, !value.isEmpty, value.count <= 16000,
              let expiry = json["expires_in"] as? Double, expiry.isFinite, expiry > 60 else { throw WinterVertex.failure("Vertex 未返回有效的访问凭证。") }
        token = value; refreshAt = now().addingTimeInterval(min(expiry, 3600) - 60); return value
    }
    func comment(region: String, model: String, messages: [[String: String]], frame: Data, userText: String) async throws -> String {
        try Task.checkCancellation()
        let url = try WinterVertex.endpoint(project: credential.project, region: region, model: model)
        let body = try WinterVertex.payload(model: model, messages: messages, frame: frame, userText: userText)
        let access = try await accessToken(); try Task.checkCancellation()
        var request = URLRequest(url: url); request.httpMethod = "POST"; request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request); try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw WinterVertex.failure("Vertex 返回无效响应。") }
        if http.statusCode == 401 { token = ""; throw WinterVertex.failure("Vertex 凭证已失效，请点重试重新认证。") }
        guard (200..<300).contains(http.statusCode) else { throw WinterVertex.failure("Vertex 看图请求失败（HTTP \(http.statusCode)），请检查项目权限、地区和模型。") }
        return try WinterVertex.text(data)
    }
}
