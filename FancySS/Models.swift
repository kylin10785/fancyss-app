import Foundation

// MARK: - 容错解码小工具
//
// 接口字段类型偶有漂移（id 是数字、bool 是 0/1、列表是逗号串……），
// 全部在这里兜底，缺失/类型不对一律给默认值，不让整个响应解码失败。

private func flexID<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
    if let s = try? c.decode(String.self, forKey: key), !s.isEmpty { return s }
    if let n = try? c.decode(Int.self, forKey: key) { return String(n) }
    return nil
}

private func flexString<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
    if let s = try? c.decode(String.self, forKey: key) { return s }
    if let n = try? c.decode(Int.self, forKey: key) { return String(n) }
    if let list = try? c.decode([String].self, forKey: key) {
        return list.joined(separator: ",")
    }
    if let nums = try? c.decode([Int].self, forKey: key) {
        return nums.map(String.init).joined(separator: ",")
    }
    return nil
}

private func flexBool<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Bool? {
    if let b = try? c.decode(Bool.self, forKey: key) { return b }
    if let n = try? c.decode(Int.self, forKey: key) { return n != 0 }
    if let s = try? c.decode(String.self, forKey: key) {
        switch s.lowercased() {
        case "true", "1", "yes", "on": return true
        case "false", "0", "no", "off": return false
        default: return nil
        }
    }
    return nil
}

private func flexInt<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int? {
    if let n = try? c.decode(Int.self, forKey: key) { return n }
    if let d = try? c.decode(Double.self, forKey: key) { return Int(d.rounded()) }
    if let s = try? c.decode(String.self, forKey: key) { return Int(s) }
    return nil
}

private func flexInt64<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int64? {
    if let n = try? c.decode(Int64.self, forKey: key) { return n }
    if let d = try? c.decode(Double.self, forKey: key) { return Int64(d.rounded()) }
    if let s = try? c.decode(String.self, forKey: key) { return Int64(s) }
    return nil
}

private func flexStringArray<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> [String] {
    if let list = try? c.decode([String].self, forKey: key) {
        return list.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    if let nums = try? c.decode([Int].self, forKey: key) {
        return nums.map(String.init)
    }
    if let s = try? c.decode(String.self, forKey: key) {
        return s.components(separatedBy: CharacterSet(charactersIn: ",;，；\n\r \t"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    return []
}

// MARK: - 状态 / 节点

struct StatusResponse: Decodable {
    let running: Bool
    let currentNode: CurrentNode?
    let mode: String?
    let latency: Latency?

    enum CodingKeys: String, CodingKey {
        case running, mode, latency
        case currentNode = "current_node"
    }
}

struct CurrentNode: Decodable, Equatable {
    let id: String
    let name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? ""
        name = flexString(c, .name) ?? ""
    }

    enum CodingKeys: String, CodingKey { case id, name }
}

struct Latency: Decodable {
    let foreignMs: Int?
    let foreign6Ms: Int?
    let domesticMs: Int?

    enum CodingKeys: String, CodingKey {
        case foreignMs = "foreign_ms"
        case foreign6Ms = "foreign6_ms"
        case domesticMs = "domestic_ms"
    }
}

struct NodesResponse: Decodable {
    let nodes: [Node]
}

struct Node: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let latencyMs: Int?
    let current: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, current
        case latencyMs = "latency_ms"
    }

    init(id: String, name: String, latencyMs: Int?, current: Bool) {
        self.id = id
        self.name = name
        self.latencyMs = latencyMs
        self.current = current
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? UUID().uuidString
        name = flexString(c, .name) ?? "未知节点"
        latencyMs = flexInt(c, .latencyMs)
        current = flexBool(c, .current) ?? false
    }
}

/// 成功响应 {ok:true}；容忍缺字段（ok 缺失按 false 处理，调用方一般忽略）
struct OKResponse: Decodable {
    let ok: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok) ?? false
    }

    enum CodingKeys: String, CodingKey { case ok }
}

/// POST /api/ping 返回，容忍只有 {ok} 或带 latency_ms
struct PingResponse: Decodable {
    let ok: Bool?
    let latencyMs: Int?
    let id: String?

    enum CodingKeys: String, CodingKey {
        case ok, id
        case latencyMs = "latency_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok)
        latencyMs = flexInt(c, .latencyMs)
        id = flexID(c, .id)
    }
}

/// POST /api/pingall 返回，容忍 {ok} 或 {ok, nodes:[...]}
struct PingAllResponse: Decodable {
    let ok: Bool?
    let nodes: [Node]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok)
        nodes = (try? c.decodeIfPresent([Node].self, forKey: .nodes)) ?? nil
    }

    enum CodingKeys: String, CodingKey { case ok, nodes }
}

// MARK: - 分流（v1.1.0 接口，兼容旧版只有 rules/fallback 的返回）

/// 规则出站 / 兜底出站。id 可为节点 id、"direct"、"main"、"group:x"。
struct ShuntTarget: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let kind: String
    let latencyMs: Int?
    let uplink: Int64?
    let downlink: Int64?

    var displayName: String {
        if !name.isEmpty { return name }
        switch id {
        case "direct": return "直连"
        case "main": return "主节点"
        default: return id.isEmpty ? "—" : id
        }
    }

    init(id: String, name: String, kind: String = "",
         latencyMs: Int? = nil, uplink: Int64? = nil, downlink: Int64? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.latencyMs = latencyMs
        self.uplink = uplink
        self.downlink = downlink
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? ""
        name = flexString(c, .name) ?? ""
        kind = flexString(c, .kind) ?? ""
        latencyMs = flexInt(c, .latencyMs)
        uplink = flexInt64(c, .uplink) ?? flexInt64(c, .upBytes)
        downlink = flexInt64(c, .downlink) ?? flexInt64(c, .downBytes)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, kind, uplink, downlink
        case latencyMs = "latency_ms"
        case upBytes = "up_bytes"
        case downBytes = "down_bytes"
    }
}

struct ShuntRule: Decodable, Identifiable, Equatable {
    let id: String
    var name: String
    var enabled: Bool
    /// 规则所属范围：剩余主机规则一般为 "remaining"，设备组规则为组标识。
    /// 旧接口没有该字段，默认 "remaining"。
    var scope: String
    var order: Int
    /// "preset" / "custom"
    var matchType: String
    var presetID: String?
    var presetLabel: String?
    var presetSite: [String]
    var presetIP: [String]
    var customDomains: [String]
    var customIPs: [String]
    var protocols: [String]
    /// "tcp" / "udp" / "tcp,udp"（接口若给 "tcp/udp" 在此归一化）
    var network: String
    /// 端口串，空 = 全部端口
    var port: String
    var target: ShuntTarget
    /// 保存语义："hot" 热重载（规则类默认）/ "restart" 必须重启插件。
    /// 接口可选字段 apply_kind / requires_restart，缺失按 hot。
    var applyKind: String

    var requiresRestart: Bool { applyKind == "restart" }

    /// 本地新建/复制、尚未保存到路由器的规则（id 为本地临时 id，
    /// 提交 /api/shunt/apply 时不带 id，服务端按新规则创建）
    var isLocalNew: Bool { id.hasPrefix("local-") }

    /// 匹配摘要：预设名，或自定义域名/IP 条数
    var matchSummary: String {
        if matchType == "preset" {
            if let label = presetLabel, !label.isEmpty { return label }
            if let pid = presetID, !pid.isEmpty { return "预设 \(pid)" }
            return "预设规则"
        }
        var parts: [String] = []
        if !customDomains.isEmpty { parts.append("域名 \(customDomains.count) 条") }
        if !customIPs.isEmpty { parts.append("IP \(customIPs.count) 条") }
        return parts.isEmpty ? "自定义规则" : parts.joined(separator: " · ")
    }

    /// network 的展示文案
    var networkLabel: String {
        switch network {
        case "tcp": return "TCP"
        case "udp": return "UDP"
        default: return "TCP+UDP"
        }
    }

    init(id: String, name: String, enabled: Bool = true, scope: String = "remaining",
         order: Int = 0, matchType: String, presetID: String? = nil,
         presetLabel: String? = nil, presetSite: [String] = [], presetIP: [String] = [],
         customDomains: [String] = [], customIPs: [String] = [], protocols: [String] = [],
         network: String = "tcp,udp", port: String = "", target: ShuntTarget,
         applyKind: String = "hot") {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.scope = scope
        self.order = order
        self.matchType = matchType
        self.presetID = presetID
        self.presetLabel = presetLabel
        self.presetSite = presetSite
        self.presetIP = presetIP
        self.customDomains = customDomains
        self.customIPs = customIPs
        self.protocols = protocols
        self.network = network
        self.port = port
        self.target = target
        self.applyKind = applyKind
    }

    /// 复制一条规则（新 id、新名字，其余字段照抄，含 applyKind）
    func duplicated(id: String, name: String) -> ShuntRule {
        ShuntRule(id: id, name: name, enabled: enabled, scope: scope, order: order,
                  matchType: matchType, presetID: presetID, presetLabel: presetLabel,
                  presetSite: presetSite, presetIP: presetIP,
                  customDomains: customDomains, customIPs: customIPs,
                  protocols: protocols, network: network, port: port,
                  target: target, applyKind: applyKind)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? UUID().uuidString
        name = flexString(c, .name) ?? "未命名规则"
        enabled = flexBool(c, .enabled) ?? true
        let rawScope = flexString(c, .scope) ?? ""
        scope = rawScope.isEmpty ? "remaining" : rawScope
        order = flexInt(c, .order) ?? 0
        presetID = flexID(c, .presetID)
        presetLabel = flexString(c, .presetLabel)
        presetSite = flexStringArray(c, .presetSite)
        presetIP = flexStringArray(c, .presetIP)
        customDomains = flexStringArray(c, .customDomains)
        customIPs = flexStringArray(c, .customIPs)
        protocols = flexStringArray(c, .protocols)
        let rawMatch = (flexString(c, .matchType) ?? "").lowercased()
        if rawMatch == "preset" || rawMatch == "custom" {
            matchType = rawMatch
        } else {
            matchType = (presetID != nil || presetLabel != nil) ? "preset" : "custom"
        }
        let rawNetwork = (flexString(c, .network) ?? "").lowercased()
            .replacingOccurrences(of: " ", with: "")
        switch rawNetwork {
        case "tcp": network = "tcp"
        case "udp": network = "udp"
        default: network = "tcp,udp" // 含 "tcp,udp" / "tcp/udp" / 空
        }
        port = flexString(c, .port) ?? ""
        if let obj = try? c.decode(ShuntTarget.self, forKey: .target) {
            target = obj
        } else if let str = flexString(c, .target), !str.isEmpty {
            target = ShuntTarget(id: str, name: "")
        } else if let tid = flexID(c, .targetID) {
            target = ShuntTarget(id: tid, name: "")
        } else {
            target = ShuntTarget(id: "direct", name: "直连")
        }
        let rawKind = (flexString(c, .applyKind) ?? "").lowercased()
        if rawKind == "restart" || flexBool(c, .requiresRestart) == true {
            applyKind = "restart"
        } else {
            applyKind = "hot"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, scope, order, network, port, target
        case matchType = "match_type"
        case presetID = "preset_id"
        case presetLabel = "preset_label"
        case presetSite = "preset_site"
        case presetIP = "preset_ip"
        case customDomains = "custom_domains"
        case customIPs = "custom_ips"
        case protocols = "protocol"
        case applyKind = "apply_kind"
        case requiresRestart = "requires_restart"
        case targetID = "target_id"
    }
}

struct ShuntSummary: Decodable, Equatable {
    let totalUplink: Int64?
    let totalDownlink: Int64?
    let totalTraffic: Int64?
    let xrayMemoryRSSKB: Int64?
    let xrayMemoryText: String?
    let ipv6Proxy: Bool

    /// 流量总计：优先 total_traffic，其次上下行相加
    var totalTrafficValue: Int64? {
        if let totalTraffic { return totalTraffic }
        if totalUplink == nil && totalDownlink == nil { return nil }
        return (totalUplink ?? 0) + (totalDownlink ?? 0)
    }

    /// Xray 内存文案：优先接口给的文本，其次 RSS KB 换算字节
    var xrayMemoryBytes: Int64? {
        xrayMemoryRSSKB.map { $0 * 1024 }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalUplink = flexInt64(c, .totalUplink)
        totalDownlink = flexInt64(c, .totalDownlink)
        totalTraffic = flexInt64(c, .totalTraffic)
        xrayMemoryRSSKB = flexInt64(c, .xrayMemoryRSSKB)
        xrayMemoryText = flexString(c, .xrayMemoryText)
        ipv6Proxy = flexBool(c, .ipv6Proxy) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case totalUplink = "total_uplink"
        case totalDownlink = "total_downlink"
        case totalTraffic = "total_traffic"
        case xrayMemoryRSSKB = "xray_memory_rss_kb"
        case xrayMemoryText = "xray_memory_text"
        case ipv6Proxy = "ipv6_proxy"
    }
}

struct DeviceMember: Decodable, Identifiable, Equatable {
    let label: String
    let ip: String
    let mac: String
    let matchMode: String
    let ipv6Mode: String
    let enabled: Bool

    var id: String { "\(mac)|\(ip)|\(label)" }
    var displayName: String {
        if !label.isEmpty { return label }
        if !ip.isEmpty { return ip }
        return mac.isEmpty ? "未知设备" : mac
    }
    /// "ip · mac"（缺哪项省哪项）
    var detailText: String {
        [ip, mac].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = flexString(c, .label) ?? ""
        ip = flexString(c, .ip) ?? ""
        mac = flexString(c, .mac) ?? ""
        matchMode = flexString(c, .matchMode) ?? ""
        ipv6Mode = flexString(c, .ipv6Mode) ?? ""
        enabled = flexBool(c, .enabled) ?? true
    }

    enum CodingKeys: String, CodingKey {
        case label, ip, mac, enabled
        case matchMode = "match_mode"
        case ipv6Mode = "ipv6_mode"
    }
}

struct DeviceGroup: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let enabled: Bool
    let mode: Int
    let modeLabel: String
    let memberCount: Int
    let matchLabel: String
    let members: [DeviceMember]
    let rules: [ShuntRule]
    let defaultTarget: ShuntTarget?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? UUID().uuidString
        name = flexString(c, .name) ?? "设备组"
        enabled = flexBool(c, .enabled) ?? true
        mode = flexInt(c, .mode) ?? 0
        modeLabel = flexString(c, .modeLabel) ?? ""
        matchLabel = flexString(c, .matchLabel) ?? ""
        members = ((try? c.decodeIfPresent([DeviceMember].self, forKey: .members)) ?? nil) ?? []
        let declared = flexInt(c, .memberCount)
        memberCount = (declared != nil && declared != 0) ? (declared ?? members.count) : members.count
        let rawRules = ((try? c.decodeIfPresent([ShuntRule].self, forKey: .rules)) ?? nil) ?? []
        rules = rawRules.sorted { $0.order < $1.order }
        if let obj = try? c.decode(ShuntTarget.self, forKey: .defaultTarget) {
            defaultTarget = obj
        } else if let str = flexString(c, .defaultTarget), !str.isEmpty {
            defaultTarget = ShuntTarget(id: str, name: "")
        } else {
            defaultTarget = nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, mode, members, rules
        case modeLabel = "mode_label"
        case memberCount = "member_count"
        case matchLabel = "match_label"
        case defaultTarget = "default_target"
    }
}

/// 剩余主机入口（gate）设置，只读展示
struct ShuntGate: Decodable, Equatable {
    let ingressMode: String
    let ingressLabel: String
    let ports: String
    let portsLabel: String
    let customPorts: String
    let udp: Bool
    let quicBlock: Bool

    var ingressText: String {
        if !ingressLabel.isEmpty { return ingressLabel }
        switch ingressMode.lowercased() {
        case "follow", "main", "": return "跟随主模式"
        case "whitelist", "cn", "cn_whitelist": return "大陆白名单"
        case "gfwlist": return "GFWList"
        case "global": return "全局代理"
        default: return ingressMode
        }
    }

    var portsText: String {
        if !portsLabel.isEmpty { return portsLabel }
        let p = ports.trimmingCharacters(in: .whitespaces)
        if p.isEmpty || p.lowercased() == "all" { return "全部 TCP 端口" }
        return "端口 \(p)"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ingressMode = flexString(c, .ingressMode) ?? ""
        ingressLabel = flexString(c, .ingressLabel) ?? ""
        ports = flexString(c, .ports) ?? ""
        portsLabel = flexString(c, .portsLabel) ?? ""
        customPorts = flexString(c, .customPorts) ?? ""
        udp = flexBool(c, .udp) ?? false
        quicBlock = flexBool(c, .quicBlock) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case ports, udp
        case ingressMode = "ingress_mode"
        case ingressLabel = "ingress_label"
        case portsLabel = "ports_label"
        case customPorts = "custom_ports"
        case quicBlock = "quic_block"
    }
}

struct ShuntRemaining: Decodable, Equatable {
    let aclMode: String
    let gate: ShuntGate?
    let ruleCount: Int?

    var aclModeText: String {
        switch aclMode.lowercased() {
        case "follow", "main", "": return "跟随主模式"
        case "whitelist", "cn", "cn_whitelist": return "大陆白名单"
        case "gfwlist": return "GFWList"
        case "global": return "全局代理"
        case "direct": return "直连"
        default: return aclMode
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aclMode = flexString(c, .aclMode) ?? ""
        gate = (try? c.decodeIfPresent(ShuntGate.self, forKey: .gate)) ?? nil
        ruleCount = flexInt(c, .ruleCount)
    }

    enum CodingKeys: String, CodingKey {
        case gate
        case aclMode = "acl_mode"
        case ruleCount = "rule_count"
    }
}

struct ShuntPreset: Decodable, Identifiable, Equatable {
    let id: String
    let label: String
    let detail: String
    let site: [String]
    let ip: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? UUID().uuidString
        label = flexString(c, .label) ?? id
        detail = flexString(c, .detail) ?? ""
        site = flexStringArray(c, .site)
        ip = flexStringArray(c, .ip)
    }

    enum CodingKeys: String, CodingKey {
        case id, label, site, ip
        case detail = "description"
    }
}

struct ShuntResponse: Decodable {
    var rules: [ShuntRule]
    let fallback: ShuntTarget?
    let summary: ShuntSummary?
    let deviceGroups: [DeviceGroup]
    let remaining: ShuntRemaining?
    let presets: [ShuntPreset]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawRules = ((try? c.decodeIfPresent([ShuntRule].self, forKey: .rules)) ?? nil) ?? []
        // 按 order 排（Swift sorted 是稳定排序，order 全 0 时保持接口顺序）
        rules = rawRules.sorted { $0.order < $1.order }
        if let obj = try? c.decode(ShuntTarget.self, forKey: .fallback) {
            fallback = obj
        } else if let str = flexString(c, .fallback), !str.isEmpty {
            fallback = ShuntTarget(id: str, name: "")
        } else {
            fallback = nil
        }
        summary = (try? c.decodeIfPresent(ShuntSummary.self, forKey: .summary)) ?? nil
        deviceGroups = ((try? c.decodeIfPresent([DeviceGroup].self, forKey: .deviceGroups)) ?? nil) ?? []
        remaining = (try? c.decodeIfPresent(ShuntRemaining.self, forKey: .remaining)) ?? nil
        presets = ((try? c.decodeIfPresent([ShuntPreset].self, forKey: .presets)) ?? nil) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case rules, fallback, summary, remaining, presets
        case deviceGroups = "device_groups"
    }
}

/// 编辑/新建规则时提交的草稿，先进本地待保存草稿，保存时批量 apply
struct ShuntRuleDraft {
    var name: String
    var matchType: String // "preset" / "custom"
    var presetID: String?
    var customDomains: [String] = []
    var customIPs: [String] = []
    var protocols: [String] = []
    var network: String = "tcp,udp"
    var port: String = ""
    var targetID: String
    var scope: String?
    /// 预设展示信息（编辑页从预设列表带过来，草稿行上显示用，不提交）
    var presetLabel: String?
    var presetSite: [String] = []
    var presetIP: [String] = []
}

/// 出站选择项（直连 / 主节点 / 设备组 / 节点统一成一种行）
struct TargetOption: Identifiable, Equatable {
    let id: String
    let name: String
    let latencyMs: Int?

    init(id: String, name: String, latencyMs: Int? = nil) {
        self.id = id
        self.name = name
        self.latencyMs = latencyMs
    }
}

// MARK: - DNS / 日志 / 流量

struct DNSResponse: Decodable {
    let chinaDNS: [String]
    let trustDNS: [String]
    let mode: String?

    enum CodingKeys: String, CodingKey {
        case mode
        case chinaDNS = "china_dns"
        case trustDNS = "trust_dns"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        chinaDNS = Self.decodeStringList(c, .chinaDNS)
        trustDNS = Self.decodeStringList(c, .trustDNS)
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? nil
    }

    /// 列表元素可能是字符串，也可能是对象（取 name/address/value 字段）
    private static func decodeStringList(
        _ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
    ) -> [String] {
        if let list = try? c.decode([String].self, forKey: key) {
            return list
        }
        if let objs = try? c.decode([DNSEntry].self, forKey: key) {
            return objs.map(\.display)
        }
        if let single = try? c.decode(String.self, forKey: key) {
            return [single]
        }
        return []
    }
}

private struct DNSEntry: Decodable {
    let display: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        display = (try? c.decode(String.self, forKey: .address))
            ?? (try? c.decode(String.self, forKey: .name))
            ?? (try? c.decode(String.self, forKey: .value))
            ?? (try? c.decode(String.self, forKey: .server))
            ?? "—"
    }

    enum CodingKeys: String, CodingKey { case address, name, value, server }
}

struct LogResponse: Decodable {
    let lines: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let list = try? c.decode([String].self, forKey: .lines) {
            lines = list
        } else if let text = try? c.decode(String.self, forKey: .lines) {
            lines = text.components(separatedBy: "\n")
        } else {
            lines = []
        }
    }

    enum CodingKeys: String, CodingKey { case lines }
}

/// GET /api/traffic，字段可为 null
struct TrafficResponse: Decodable {
    let upBytes: Int64?
    let downBytes: Int64?

    enum CodingKeys: String, CodingKey {
        case upBytes = "up_bytes"
        case downBytes = "down_bytes"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        upBytes = flexInt64(c, .upBytes)
        downBytes = flexInt64(c, .downBytes)
    }
}

// MARK: - v1.2.0 接口（apply / detail / check / settings，全部容错解码）

/// POST /api/shunt/apply 与 POST /api/settings 的返回：
/// {ok, apply:"hot"|"restart"|"none"}，apply 缺失时由调用方按预期兜底
struct ApplyResponse: Decodable {
    let ok: Bool
    let apply: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok) ?? false
        apply = flexString(c, .apply)?.lowercased()
    }

    enum CodingKeys: String, CodingKey { case ok, apply }
}

/// POST /api/shunt/check 返回
struct ShuntCheckResponse: Decodable {
    let domain: String
    let matched: MatchedRule?
    let target: ShuntTarget?
    let via: String
    let note: String

    struct MatchedRule: Decodable {
        let ruleID: String
        let ruleName: String

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ruleID = flexID(c, .ruleID) ?? flexID(c, .id) ?? ""
            ruleName = flexString(c, .ruleName) ?? flexString(c, .name) ?? ""
        }

        enum CodingKeys: String, CodingKey {
            case id, name
            case ruleID = "rule_id"
            case ruleName = "rule_name"
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        domain = flexString(c, .domain) ?? ""
        // matched 可能为 null / false / 对象
        matched = (try? c.decodeIfPresent(MatchedRule.self, forKey: .matched)) ?? nil
        if let obj = try? c.decode(ShuntTarget.self, forKey: .target) {
            target = obj
        } else if let str = flexString(c, .target), !str.isEmpty {
            target = ShuntTarget(id: str, name: "")
        } else if let tid = flexID(c, .targetID) {
            target = ShuntTarget(id: tid, name: flexString(c, .targetName) ?? "")
        } else {
            target = nil
        }
        via = flexString(c, .via) ?? ""
        note = flexString(c, .note) ?? flexString(c, .message) ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case domain, matched, target, via, note, message
        case targetID = "target_id"
        case targetName = "target_name"
    }
}

/// GET /api/detail 返回
struct DetailResponse: Decodable {
    let version: String?
    let mode: String?
    let running: Bool
    let uptimeSec: Int64?
    let xray: DetailXray?
    let dns: DetailDNS?
    let nodes: DetailNodes?
    let shunt: DetailShunt?
    let ports: [DetailPort]
    let checks: [DetailCheck]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = flexString(c, .version)
        mode = flexString(c, .mode)
        running = flexBool(c, .running) ?? false
        uptimeSec = flexInt64(c, .uptimeSec) ?? flexInt64(c, .uptime)
        xray = (try? c.decodeIfPresent(DetailXray.self, forKey: .xray)) ?? nil
        dns = (try? c.decodeIfPresent(DetailDNS.self, forKey: .dns)) ?? nil
        nodes = (try? c.decodeIfPresent(DetailNodes.self, forKey: .nodes)) ?? nil
        shunt = (try? c.decodeIfPresent(DetailShunt.self, forKey: .shunt)) ?? nil
        ports = ((try? c.decodeIfPresent([DetailPort].self, forKey: .ports)) ?? nil) ?? []
        checks = ((try? c.decodeIfPresent([DetailCheck].self, forKey: .checks)) ?? nil) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case version, mode, running, xray, dns, nodes, shunt, ports, checks
        case uptimeSec = "uptime_sec"
        case uptime
    }
}

struct DetailXray: Decodable {
    let pid: Int?
    let memoryText: String?
    let memoryRSSKB: Int64?
    let version: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pid = flexInt(c, .pid)
        memoryText = flexString(c, .memoryText)
        memoryRSSKB = flexInt64(c, .memoryRSSKB)
        version = flexString(c, .version)
    }

    enum CodingKeys: String, CodingKey {
        case pid, version
        case memoryText = "memory_text"
        case memoryRSSKB = "memory_rss_kb"
    }
}

struct DetailDNS: Decodable {
    let mode: String?
    let china: [String]
    let trust: [String]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = flexString(c, .mode)
        china = Self.decodeList(c, .china, .chinaDNS)
        trust = Self.decodeList(c, .trust, .trustDNS)
    }

    /// 列表元素可能是字符串，也可能是对象（取 address/name/value/server）
    private static func decodeList(
        _ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys, _ altKey: CodingKeys
    ) -> [String] {
        for k in [key, altKey] {
            let list = flexStringArray(c, k)
            if !list.isEmpty { return list }
            if let objs = try? c.decode([DNSEntry].self, forKey: k), !objs.isEmpty {
                return objs.map(\.display)
            }
        }
        return []
    }

    enum CodingKeys: String, CodingKey {
        case mode, china, trust
        case chinaDNS = "china_dns"
        case trustDNS = "trust_dns"
    }
}

struct DetailNodes: Decodable {
    let total: Int?
    /// 当前节点名（接口可能给对象 {id,name}、名字串或 id）
    let currentName: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = flexInt(c, .total) ?? flexInt(c, .count)
        if let obj = try? c.decode(CurrentNode.self, forKey: .current), !obj.name.isEmpty {
            currentName = obj.name
        } else {
            currentName = flexString(c, .current) ?? flexString(c, .currentName)
        }
    }

    enum CodingKeys: String, CodingKey {
        case total, count, current
        case currentName = "current_name"
    }
}

struct DetailShunt: Decodable {
    /// rules / device_groups 接口可能给条数，也可能给数组——统一成条数
    let ruleCount: Int?
    let deviceGroupCount: Int?
    let fallbackName: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let n = flexInt(c, .rules) ?? flexInt(c, .ruleCount) {
            ruleCount = n
        } else if let list = try? c.decode([ShuntRule].self, forKey: .rules) {
            ruleCount = list.count
        } else {
            ruleCount = nil
        }
        if let n = flexInt(c, .deviceGroups) ?? flexInt(c, .deviceGroupCount) {
            deviceGroupCount = n
        } else if let list = try? c.decode([DeviceGroup].self, forKey: .deviceGroups) {
            deviceGroupCount = list.count
        } else {
            deviceGroupCount = nil
        }
        if let obj = try? c.decode(ShuntTarget.self, forKey: .fallback) {
            fallbackName = obj.displayName
        } else {
            fallbackName = flexString(c, .fallback)
        }
    }

    enum CodingKeys: String, CodingKey {
        case rules, fallback
        case ruleCount = "rule_count"
        case deviceGroups = "device_groups"
        case deviceGroupCount = "device_group_count"
    }
}

struct DetailPort: Decodable, Identifiable {
    let port: Int
    let proto: String
    let process: String
    let listening: Bool

    var id: String { "\(port)-\(proto)-\(process)" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        port = flexInt(c, .port) ?? 0
        proto = flexString(c, .proto) ?? flexString(c, .protoAlt) ?? ""
        process = flexString(c, .process) ?? flexString(c, .name) ?? ""
        listening = flexBool(c, .listening) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case port, proto, process, listening, name
        case protoAlt = "protocol"
    }
}

struct DetailCheck: Decodable, Identifiable {
    let name: String
    let ok: Bool
    let detail: String

    var id: String { "\(name)|\(detail)" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = flexString(c, .name) ?? flexString(c, .label) ?? "检查项"
        ok = flexBool(c, .ok) ?? flexBool(c, .passed) ?? false
        detail = flexString(c, .detail) ?? flexString(c, .message) ?? ""
    }

    enum CodingKeys: String, CodingKey { case name, label, ok, passed, detail, message }
}

/// 设置值：bool / 数字 / 字符串都可能，保留原始类型提交回去
enum SettingValue: Decodable, Equatable {
    case bool(Bool)
    case number(Double)
    case string(String)

    var boolValue: Bool {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            return ["true", "1", "yes", "on"].contains(s.lowercased())
        }
    }

    /// 选择器匹配用的规范化字符串
    var stringValue: String {
        switch self {
        case .bool(let b): return b ? "true" : "false"
        case .number(let n):
            return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .string(let s): return s
        }
    }

    /// 提交给接口的 JSON 值（保持原始类型）
    var jsonValue: Any {
        switch self {
        case .bool(let b): return b
        case .number(let n):
            return n == n.rounded() && abs(n) < 1e15 ? Int64(n) : n
        case .string(let s): return s
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(Double.self) {
            self = .number(n)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else {
            self = .string("")
        }
    }
}

struct SettingOption: Decodable, Identifiable, Equatable {
    let value: SettingValue
    let label: String

    var id: String { "\(value.stringValue)|\(label)" }

    init(from decoder: Decoder) throws {
        // 选项可能是对象 {value,label}，也可能就是一个裸值
        if let c = try? decoder.container(keyedBy: CodingKeys.self),
           let v = try? c.decode(SettingValue.self, forKey: .value) {
            value = v
            label = flexString(c, .label) ?? flexString(c, .name) ?? v.stringValue
        } else {
            let v = try SettingValue(from: decoder)
            value = v
            label = v.stringValue
        }
    }

    enum CodingKeys: String, CodingKey { case value, label, name }
}

/// GET /api/settings 的一项附加功能
struct RemoteSetting: Decodable, Identifiable, Equatable {
    let key: String
    let label: String
    var value: SettingValue
    let type: String
    let options: [SettingOption]
    /// "hot" 热重载 / "restart" 需重启插件（接口 apply_kind，缺失按 hot）
    let applyKind: String

    var id: String { key }
    var needsRestart: Bool { applyKind == "restart" }

    var isToggle: Bool {
        if ["bool", "boolean", "switch", "toggle"].contains(type) { return true }
        if case .bool = value, options.isEmpty { return true }
        return false
    }

    var isPicker: Bool {
        if !options.isEmpty { return true }
        return ["select", "enum", "picker", "choice", "dropdown"].contains(type)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = flexID(c, .key) ?? UUID().uuidString
        label = flexString(c, .label) ?? flexString(c, .name) ?? key
        value = (try? c.decodeIfPresent(SettingValue.self, forKey: .value)) ?? .string("")
        type = (flexString(c, .type) ?? "").lowercased()
        options = ((try? c.decodeIfPresent([SettingOption].self, forKey: .options)) ?? nil) ?? []
        let rawKind = (flexString(c, .applyKind) ?? "").lowercased()
        applyKind = rawKind == "restart" ? "restart" : "hot"
    }

    enum CodingKeys: String, CodingKey {
        case key, label, name, value, type, options
        case applyKind = "apply_kind"
    }
}

struct RemoteSettingsResponse: Decodable {
    let settings: [RemoteSetting]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = ((try? c.decodeIfPresent([RemoteSetting].self, forKey: .settings)) ?? nil) ?? []
    }

    enum CodingKeys: String, CodingKey { case settings }
}
