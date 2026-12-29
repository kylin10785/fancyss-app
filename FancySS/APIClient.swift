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

    /// 原始请求：返回状态码 + 数据，调用方自己处理特殊状态码（如删除节点 409）
    private func performRaw(_ req: URLRequest) async throws -> (Int, Data) {
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (code, data)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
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

    // MARK: - v1.3.0 节点管理 / 订阅

    /// 409 引用冲突的统一处理：返回冲突对象让 UI 弹「仍被引用，强制删除？」；
    /// 成功返回 nil，其它失败抛 {error} 原文。
    private func performDelete(path: String, body: [String: Any]) async throws -> ReferenceConflict? {
        let req = try makeRequest(path: path, method: "POST", body: body, timeout: 60)
        let (code, data) = try await performRaw(req)
        if code == 409 {
            if let conflict = try? JSONDecoder().decode(ReferenceConflict.self, from: data) {
                return conflict
            }
            return ReferenceConflict(message: "仍被引用", references: [])
        }
        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
        if !(200..<300).contains(code) {
            if let message = envelope?.message { throw APIError.server(message) }
            if code == 401 || code == 403 { throw APIError.unauthorized }
            throw APIError.http(code)
        }
        if envelope?.ok == false {
            throw APIError.server(envelope?.message ?? "删除失败，接口未说明原因")
        }
        return nil
    }

    /// POST /api/nodes/add {links:"多行分享链接"}：全部行一次提交，
    /// 失败 400 中文指明第几行；返回 {ok,apply,added,added_count,total}
    func addNodes(links: String) async throws -> AddNodesResponse {
        try await perform(
            try makeRequest(path: "/api/nodes/add", method: "POST",
                            body: ["links": links], timeout: 60))
    }

    /// POST /api/nodes/delete {id, force?}；被引用 409 返回冲突，force 清引用
    func deleteNode(id: String, force: Bool) async throws -> ReferenceConflict? {
        try await performDelete(path: "/api/nodes/delete",
                                body: ["id": id, "force": force])
    }

    func subscriptions() async throws -> [Subscription] {
        let resp: SubscriptionsResponse = try await perform(
            try makeRequest(path: "/api/subscriptions", timeout: 15))
        return resp.subscriptions
    }

    /// POST /api/subscriptions/save {id?,name,url,enabled,exclude,include}
    /// 新建不带 id；exclude/include 为过滤规则字符串，原样发送
    func saveSubscription(_ sub: Subscription) async throws -> MessageResponse {
        var body: [String: Any] = [
            "name": sub.name,
            "url": sub.url,
            "enabled": sub.enabled,
            "exclude": sub.exclude,
            "include": sub.include,
        ]
        if !sub.isLocalNew {
            body["id"] = sub.id
        }
        return try await perform(
            try makeRequest(path: "/api/subscriptions/save", method: "POST",
                            body: body, timeout: 60))
    }

    /// POST /api/subscriptions/delete {id, remove_nodes?, force?}
    /// remove_nodes 默认 true：连节点一起删，节点被引用时 409 返回冲突；
    /// remove_nodes=false 只删订阅保留节点
    func deleteSubscription(id: String, removeNodes: Bool = true,
                            force: Bool = false) async throws -> ReferenceConflict? {
        try await performDelete(
            path: "/api/subscriptions/delete",
            body: ["id": id, "remove_nodes": removeNodes, "force": force])
    }

    /// POST /api/subscriptions/update {id?}：空对象=全部，同步等待返回（无轮询）
    func updateSubscription(id: String?) async throws -> SubscriptionUpdateResponse {
        var body: [String: Any] = [:]
        if let id {
            body["id"] = id
        }
        return try await perform(
            try makeRequest(path: "/api/subscriptions/update", method: "POST",
                            body: body, timeout: 240))
    }

    // MARK: - v1.3.0 黑白名单

    /// GET /api/lists：{white_domains,white_ips,black_domains,black_ips,apply_kind}
    func lists() async throws -> AccessLists {
        try await perform(try makeRequest(path: "/api/lists", timeout: 15))
    }

    /// POST /api/lists：只改传入字段，四组全量提交，返回 {ok,apply,counts}
    func saveLists(_ lists: AccessLists) async throws -> ListsSaveResponse {
        let body: [String: Any] = [
            "white_domains": lists.whiteDomains,
            "white_ips": lists.whiteIPs,
            "black_domains": lists.blackDomains,
            "black_ips": lists.blackIPs,
        ]
        return try await perform(
            try makeRequest(path: "/api/lists", method: "POST",
                            body: body, timeout: 60))
    }

    // MARK: - v1.3.0 虚拟组

    /// GET /api/groups：{groups,strategies,targets,main_target}
    func groupsResponse() async throws -> GroupsResponse {
        try await perform(try makeRequest(path: "/api/groups", timeout: 15))
    }

    func groups() async throws -> [NodeGroup] {
        try await groupsResponse().groups
    }

    /// 新建 POST /api/groups/add {name,strategy,member_ids,selected_member_id?}；
    /// 编辑 POST /api/groups/update {id,name,strategy,member_ids,selected_member_id?}
    /// id 为出站 id "group:<gid>"；manual 策略带 selected_member_id，
    /// 切到其它策略时发空字符串清掉旧的手动选择
    func saveGroup(_ group: NodeGroup) async throws -> MessageResponse {
        var body: [String: Any] = [
            "name": group.name,
            "strategy": group.strategy,
            "member_ids": group.memberIDs,
        ]
        if group.strategy == GroupStrategy.manual.rawValue {
            if let selected = group.selectedMemberID, !selected.isEmpty {
                body["selected_member_id"] = selected
            }
        } else if !group.isLocalNew {
            body["selected_member_id"] = ""
        }
        let path: String
        if group.isLocalNew {
            path = "/api/groups/add"
        } else {
            path = "/api/groups/update"
            body["id"] = group.id
        }
        return try await perform(
            try makeRequest(path: path, method: "POST", body: body, timeout: 60))
    }

    /// POST /api/groups/delete {id, force?}；被引用 409 返回冲突，force 清引用
    func deleteGroup(id: String, force: Bool) async throws -> ReferenceConflict? {
        try await performDelete(path: "/api/groups/delete",
                                body: ["id": id, "force": force])
    }

    /// POST /api/groups/select {id, node_id}：手动选择成员（node_id 空=清除）
    func selectGroupMember(id: String, nodeID: String) async throws -> MessageResponse {
        try await perform(
            try makeRequest(path: "/api/groups/select", method: "POST",
                            body: ["id": id, "node_id": nodeID], timeout: 60))
    }

    // MARK: - v1.3.0 更新管理

    /// GET /api/update/check?refresh=1
    func updateCheck() async throws -> UpdateCheckResponse {
        try await perform(try makeRequest(path: "/api/update/check?refresh=1", timeout: 75))
    }

    /// POST /api/update/rules {force?}：202 {ok,state:"running"} 后台更新；
    /// 已在进行中返回 409，此时不抛错、返回 running 状态让 UI 直接接上轮询
    func updateRules(force: Bool = false) async throws -> RulesUpdateStatus {
        let req = try makeRequest(path: "/api/update/rules", method: "POST",
                                  body: ["force": force], timeout: 30)
        let (code, data) = try await performRaw(req)
        if code == 409 {
            if let status = try? JSONDecoder().decode(RulesUpdateStatus.self, from: data) {
                return status
            }
            return RulesUpdateStatus(state: "running", running: true)
        }
        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
        if !(200..<300).contains(code) {
            if let message = envelope?.message { throw APIError.server(message) }
            if code == 401 || code == 403 { throw APIError.unauthorized }
            throw APIError.http(code)
        }
        if envelope?.ok == false {
            throw APIError.server(envelope?.message ?? "规则更新触发失败，接口未说明原因")
        }
        if let status = try? JSONDecoder().decode(RulesUpdateStatus.self, from: data) {
            return status
        }
        return RulesUpdateStatus(state: "running", running: true)
    }

    /// GET /api/update/rules/status：{state,running,ok,log_tail,rules}
    func rulesUpdateStatus() async throws -> RulesUpdateStatus {
        try await perform(try makeRequest(path: "/api/update/rules/status", timeout: 15))
    }

    // MARK: - v1.3.0 实时日志（xray / chinadns）

    /// GET /api/runtime-log/status
    func liveLogStatus() async throws -> LiveLogStatusResponse {
        try await perform(try makeRequest(path: "/api/runtime-log/status", timeout: 15))
    }

    /// POST /api/runtime-log/enable {target, level?, ttl_min:5|10|15|30}
    /// level 只有 xray 用（info/warning），chinadns 不发
    func liveLogEnable(target: String, level: String?, ttlMin: Int) async throws -> MessageResponse {
        var body: [String: Any] = ["target": target, "ttl_min": ttlMin]
        if target == "xray", let level, level == "info" || level == "warning" {
            body["level"] = level
        }
        return try await perform(
            try makeRequest(path: "/api/runtime-log/enable", method: "POST",
                            body: body, timeout: 30))
    }

    /// POST /api/runtime-log/disable {target}
    func liveLogDisable(target: String) async throws -> MessageResponse {
        try await perform(
            try makeRequest(path: "/api/runtime-log/disable", method: "POST",
                            body: ["target": target], timeout: 30))
    }

    /// GET /api/runtime-log/read?target=&lines=&offset=：增量读，next_offset 继续
    func liveLogRead(target: String, lines: Int = 500,
                     offset: Int = 0) async throws -> LiveLogReadResponse {
        try await perform(
            try makeRequest(
                path: "/api/runtime-log/read?target=\(target)&lines=\(lines)&offset=\(offset)",
                timeout: 15))
    }

    /// POST /api/runtime-log/clear {target}
    func liveLogClear(target: String) async throws -> MessageResponse {
        try await perform(
            try makeRequest(path: "/api/runtime-log/clear", method: "POST",
                            body: ["target": target], timeout: 15))
    }
}
