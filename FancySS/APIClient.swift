import Foundation

enum APIError: LocalizedError {
    case badURL
    case http(Int)
    case unauthorized
    case transport(String)
    case decoding
    /// 接口返回的 {error:"原文"}，原样透传给用户看
    case server(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "路由器地址无效，请在设置里检查"
        case .http(let code): return "路由器返回错误（HTTP \(code)），接口可能还没就绪"
        case .unauthorized: return "Token 不对，请在设置里检查"
        case .transport(let msg): return "连不上路由器：\(msg)"
        case .decoding: return "接口返回的数据看不懂，可能是接口版本对不上"
        case .server(let msg): return msg
        }
    }
}

/// 错误信封：{ok:false, error:"原文"} 或 {error:"原文"} / {message:"原文"}
private struct ErrorEnvelope: Decodable {
    let ok: Bool?
    let message: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        if let s = try? c.decode(String.self, forKey: .error), !s.isEmpty {
            message = s
        } else if let nested = try? c.decode(Nested.self, forKey: .error),
                  let s = nested.message, !s.isEmpty {
            message = s
        } else if let s = try? c.decode(String.self, forKey: .message), !s.isEmpty {
            message = s
        } else {
            message = nil
        }
    }

    private struct Nested: Decodable {
        let message: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            message = (try? c.decodeIfPresent(String.self, forKey: .message)) ?? nil
        }
        enum CodingKeys: String, CodingKey { case message }
    }

    enum CodingKeys: String, CodingKey { case ok, error, message }
}

struct APIClient {
    var baseURLString: String
    var token: String

    private func makeRequest(path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 8) throws -> URLRequest {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed + path) else { throw APIError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func perform<T: Decodable>(_ req: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            // 非 2xx：优先把接口 {error:"原文"} 原样抛出来，不要只报 HTTP 码
            if let message = envelope?.message {
                throw APIError.server(message)
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw APIError.unauthorized
            }
            throw APIError.http(http.statusCode)
        }
        // 2xx 但 {ok:false, error:"原文"} 同样按失败处理
        if envelope?.ok == false {
            throw APIError.server(envelope?.message ?? "操作失败，接口未说明原因")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding
        }
    }

    private func idValue(_ id: String) -> Any {
        Int(id) ?? id
    }

    // MARK: - 基础

    func status() async throws -> StatusResponse {
        try await perform(try makeRequest(path: "/api/status"))
    }

    func nodes() async throws -> [Node] {
        let resp: NodesResponse = try await perform(try makeRequest(path: "/api/nodes"))
        return resp.nodes
    }

    func switchNode(id: String) async throws {
        let _: OKResponse = try await perform(
            try makeRequest(path: "/api/switch", method: "POST", body: ["id": idValue(id)]))
    }

    func toggle(enable: Bool) async throws {
        let _: OKResponse = try await perform(
            try makeRequest(path: "/api/toggle", method: "POST", body: ["enable": enable], timeout: 20))
    }

    func health() async throws -> Bool {
        let resp: OKResponse = try await perform(try makeRequest(path: "/api/health"))
        return resp.ok
    }

    /// GET /api/detail：版本 / 运行时长 / 进程端口 / 诊断 checks
    func detail() async throws -> DetailResponse {
        try await perform(try makeRequest(path: "/api/detail", timeout: 15))
    }

    // MARK: - 测速

    func ping(id: String) async throws -> PingResponse {
        try await perform(
            try makeRequest(path: "/api/ping", method: "POST", body: ["id": idValue(id)], timeout: 20))
    }

    func pingAll() async throws -> PingAllResponse {
        try await perform(
            try makeRequest(path: "/api/pingall", method: "POST", body: [:], timeout: 60))
    }

    // MARK: - 分流（v1.2.0：本地草稿 + 一次批量 apply）

    func shunt() async throws -> ShuntResponse {
        try await perform(try makeRequest(path: "/api/shunt"))
    }

    /// 草稿规则 → apply 请求体的一项。本地新建/复制的规则不带 id，
    /// 服务端按新规则创建；其余字段全量发送（含空值），清空操作能生效。
    private func applyRuleBody(_ rule: ShuntRule) -> [String: Any] {
        var body: [String: Any] = [
            "name": rule.name,
            "enabled": rule.enabled,
            "match_type": rule.matchType,
            "custom_domains": rule.customDomains,
            "custom_ips": rule.customIPs,
            "protocol": rule.protocols,
            "network": rule.network,
            "port": rule.port,
            "target_id": idValue(rule.target.id),
        ]
        if !rule.isLocalNew {
            body["id"] = idValue(rule.id)
        }
        if rule.matchType == "preset", let presetID = rule.presetID, !presetID.isEmpty {
            body["preset_id"] = presetID
        }
        return body
    }

    /// POST /api/shunt/apply：整表规则（数组顺序即规则顺序）+ 兜底出站一次提交。
    /// 返回 apply:"hot" 热重载 / "restart" 全重启 / "none" 无变化。
    func shuntApply(rules: [ShuntRule], fallbackTargetID: String) async throws -> ApplyResponse {
        let body: [String: Any] = [
            "rules": rules.map { applyRuleBody($0) },
            "fallback_target_id": idValue(fallbackTargetID),
        ]
        return try await perform(
            try makeRequest(path: "/api/shunt/apply", method: "POST", body: body, timeout: 45))
    }

    /// POST /api/shunt/check：域名会命中哪条规则 / 走哪个出站
    func shuntCheck(domain: String) async throws -> ShuntCheckResponse {
        try await perform(
            try makeRequest(path: "/api/shunt/check", method: "POST",
                            body: ["domain": domain], timeout: 15))
    }

    func dns() async throws -> DNSResponse {
        try await perform(try makeRequest(path: "/api/dns"))
    }

    func log(lines: Int = 100) async throws -> [String] {
        let resp: LogResponse = try await perform(
            try makeRequest(path: "/api/log?lines=\(lines)", timeout: 15))
        return resp.lines
    }

    func traffic() async throws -> TrafficResponse {
        try await perform(try makeRequest(path: "/api/traffic"))
    }

    // MARK: - 附加功能设置

    func remoteSettings() async throws -> [RemoteSetting] {
        let resp: RemoteSettingsResponse = try await perform(
            try makeRequest(path: "/api/settings", timeout: 15))
        return resp.settings
    }

    /// POST /api/settings {key,value}，value 保持接口原始类型（bool/数字/字符串）
    func updateRemoteSetting(key: String, value: Any) async throws -> ApplyResponse {
        try await perform(
            try makeRequest(path: "/api/settings", method: "POST",
                            body: ["key": key, "value": value], timeout: 45))
    }

    // MARK: - 维护

    func restart() async throws {
        let _: OKResponse = try await perform(
            try makeRequest(path: "/api/restart", method: "POST", body: [:], timeout: 30))
    }

    func subscribe() async throws {
        let _: OKResponse = try await perform(
            try makeRequest(path: "/api/subscribe", method: "POST", body: [:], timeout: 60))
    }
}
