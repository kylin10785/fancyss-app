import Foundation

// MARK: - 容错解码小工具
//
// 接口字段类型偶有漂移（id 是数字、bool 是 0/1、列表是逗号串……），
// 全部在这里兜底，缺失/类型不对一律给默认值，不让整个响应解码失败。

func flexID<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
    if let s = try? c.decode(String.self, forKey: key), !s.isEmpty { return s }
    if let n = try? c.decode(Int.self, forKey: key) { return String(n) }
    return nil
}

func flexString<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> String? {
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

func flexBool<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Bool? {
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

func flexInt<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int? {
    if let n = try? c.decode(Int.self, forKey: key) { return n }
    if let d = try? c.decode(Double.self, forKey: key) { return Int(d.rounded()) }
    if let s = try? c.decode(String.self, forKey: key) { return Int(s) }
    return nil
}

func flexInt64<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int64? {
    if let n = try? c.decode(Int64.self, forKey: key) { return n }
    if let d = try? c.decode(Double.self, forKey: key) { return Int64(d.rounded()) }
    if let s = try? c.decode(String.self, forKey: key) { return Int64(s) }
    return nil
}

func flexStringArray<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> [String] {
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
    /// v1.3.0 首页运行概览（接口可选字段，缺失不显示）
    let uptimeSec: Int64?
    let subscriptionUpdatedAt: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        running = flexBool(c, .running) ?? false
        currentNode = (try? c.decodeIfPresent(CurrentNode.self, forKey: .currentNode)) ?? nil
        mode = flexString(c, .mode)
        latency = (try? c.decodeIfPresent(Latency.self, forKey: .latency)) ?? nil
        uptimeSec = flexInt64(c, .uptimeSec) ?? flexInt64(c, .uptime)
        subscriptionUpdatedAt = flexString(c, .subscriptionUpdatedAt)
            ?? flexString(c, .subscribeUpdatedAt)
    }

    enum CodingKeys: String, CodingKey {
        case running, mode, latency, uptime
        case currentNode = "current_node"
        case uptimeSec = "uptime_sec"
        case subscriptionUpdatedAt = "subscription_updated_at"
        case subscribeUpdatedAt = "subscribe_updated_at"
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
    /// 匹配方式可读文案（接口给 ip/mac 等代码，界面不直接展示代码）
    var matchModeLabel: String? {
        switch matchMode.lowercased() {
        case "": return nil
        case "ip": return "按 IP 匹配"
        case "mac": return "按 MAC 匹配"
        case "ip_mac", "mac_ip", "ip+mac": return "IP+MAC 匹配"
        case "hostname", "host", "name": return "按主机名匹配"
        case "ipv4", "ipv4_only", "v4": return "仅 IPv4"
        case "ipv6", "ipv6_only", "v6": return "仅 IPv6"
        case "all": return "全部匹配"
        default: return matchMode
        }
    }
    /// IPv6 处理方式可读文案（skip = IPv6 不走代理）
    var ipv6ModeLabel: String? {
        switch ipv6Mode.lowercased() {
        case "": return nil
        case "skip", "none", "off", "direct", "bypass": return "IPv6 不代理"
        case "follow", "main", "same": return "IPv6 跟随"
        case "proxy", "on", "enable", "enabled": return "IPv6 代理"
        case "only", "ipv6_only": return "仅 IPv6"
        case "ipv4_only", "v4_only": return "仅 IPv4"
        default: return ipv6Mode
        }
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

/// 出站选择项（直连 / 主节点 / 设备组 / 虚拟节点 / 节点统一成一种行）
struct TargetOption: Identifiable, Equatable {
    let id: String
    let name: String
    let latencyMs: Int?
    /// 副标题，如「虚拟节点 · 最低延迟」「设备组」
    let detail: String?

    init(id: String, name: String, latencyMs: Int? = nil, detail: String? = nil) {
        self.id = id
        self.name = name
        self.latencyMs = latencyMs
        self.detail = detail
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
    /// v1.3.0 首页运行概览（接口可选字段）
    let subscriptionUpdatedAt: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = flexString(c, .version)
        mode = flexString(c, .mode)
        running = flexBool(c, .running) ?? false
        uptimeSec = flexInt64(c, .uptimeSec) ?? flexInt64(c, .uptime)
        subscriptionUpdatedAt = flexString(c, .subscriptionUpdatedAt)
            ?? flexString(c, .subscribeUpdatedAt)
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
        case subscriptionUpdatedAt = "subscription_updated_at"
        case subscribeUpdatedAt = "subscribe_updated_at"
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

/// GET /api/settings 的响应：Go handleSettings 直接返回顶层数组
/// [{key,label,value,type,options?,apply_kind}]（value 恒为字符串，
/// bool 是 "0"/"1"，options 仅 select 有），不是 {settings:[...]} 对象。
/// 1.3.1 按对象解码，顶层数组在 keyed container 处抛错，
/// 界面只报「接口返回的数据看不懂」。对象形仅作旧接口兜底。
struct RemoteSettingsResponse: Decodable {
    let settings: [RemoteSetting]

    init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer()
            .decode([RemoteSetting].self) {
            settings = list
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = ((try? c.decodeIfPresent([RemoteSetting].self, forKey: .settings)) ?? nil)
            ?? ((try? c.decodeIfPresent([RemoteSetting].self, forKey: .items)) ?? nil)
            ?? []
    }

    enum CodingKeys: String, CodingKey { case settings, items }
}

// MARK: - v1.3.0 接口（节点管理 / 订阅 / 黑白名单 / 虚拟组 / 更新 / 实时日志）
//
// 按后端 v1.3.0 真实契约写：全部 Bearer，错误 {error}，
// 写响应带 apply: hot|restart|none，引用冲突 409 {error,references}。
// 字段仍容错解码（id 数字/字符串、时间 epoch/字符串等），
// 缺失给默认值，不让整个响应解码失败。

/// 通用写响应：{ok, apply, message?, id?, created?}
struct MessageResponse: Decodable {
    let ok: Bool
    let message: String?
    let apply: String?
    let id: String?
    let created: Bool?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok) ?? false
        message = flexString(c, .message) ?? flexString(c, .note)
        apply = flexString(c, .apply)?.lowercased()
        id = flexID(c, .id)
        created = flexBool(c, .created)
    }

    enum CodingKeys: String, CodingKey { case ok, message, note, apply, id, created }
}

/// 引用冲突 409 的 references[] 一项：{kind, detail}，
/// 后端实际还带 rule_name / group_name / field / scope，一并拼进展示文案
struct NodeReference: Decodable, Identifiable, Equatable {
    let kind: String
    let detail: String?
    let label: String
    var id: String { label }

    init(label: String) {
        kind = ""
        detail = nil
        self.label = label
    }

    init(from decoder: Decoder) throws {
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            kind = ""
            detail = text
            label = text
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (flexString(c, .kind) ?? flexString(c, .type) ?? "").lowercased()
        detail = flexString(c, .detail)
        let kindLabel: String
        switch kind {
        case "rule", "shunt_rule": kindLabel = "分流规则"
        case "fallback", "device_default": kindLabel = "兜底出站"
        case "group_member": kindLabel = "虚拟组成员"
        case "group_selected": kindLabel = "虚拟组手动选择"
        case "group_fallback": kindLabel = "虚拟组兜底"
        case "main_target", "main", "current": kindLabel = "主节点"
        case "failover": kindLabel = "故障转移备份"
        case "chain": kindLabel = "链式代理"
        default: kindLabel = kind
        }
        let name = flexString(c, .ruleName) ?? flexString(c, .groupName)
            ?? flexString(c, .name) ?? ""
        if let detail, !detail.isEmpty {
            label = kindLabel.isEmpty ? detail : "\(kindLabel)：\(detail)"
        } else if !kindLabel.isEmpty && !name.isEmpty {
            label = "\(kindLabel)「\(name)」"
        } else if !name.isEmpty {
            label = name
        } else if !kindLabel.isEmpty {
            label = kindLabel
        } else {
            label = "未知引用"
        }
    }

    enum CodingKeys: String, CodingKey {
        case kind, type, detail, name
        case ruleName = "rule_name"
        case groupName = "group_name"
    }
}

/// 删除被引用（HTTP 409）时的响应体：{error, references:[{kind,detail}]}
struct ReferenceConflict: Decodable {
    let message: String?
    let references: [NodeReference]

    init(message: String?, references: [NodeReference]) {
        self.message = message
        self.references = references
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        message = flexString(c, .error) ?? flexString(c, .message)
        references = ((try? c.decodeIfPresent([NodeReference].self, forKey: .references)) ?? nil) ?? []
    }

    enum CodingKeys: String, CodingKey { case error, message, references }
}

/// POST /api/nodes/add {links} 返回：{ok, apply, added:[{id,name,type}], added_count, total}
struct AddNodesResponse: Decodable {
    struct AddedNode: Decodable, Identifiable, Equatable {
        let id: String
        let name: String
        let type: String

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = flexID(c, .id) ?? UUID().uuidString
            name = flexString(c, .name) ?? "未命名节点"
            type = flexString(c, .type) ?? ""
        }

        enum CodingKeys: String, CodingKey { case id, name, type }
    }

    let ok: Bool
    let apply: String?
    let added: [AddedNode]
    let addedCount: Int
    let total: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok) ?? false
        apply = flexString(c, .apply)?.lowercased()
        added = ((try? c.decodeIfPresent([AddedNode].self, forKey: .added)) ?? nil) ?? []
        addedCount = flexInt(c, .addedCount) ?? added.count
        total = flexInt(c, .total)
    }

    enum CodingKeys: String, CodingKey {
        case ok, apply, added, total
        case addedCount = "added_count"
    }
}

/// 一条订阅。exclude/include 是过滤规则字符串（原样透传保存，不拆分重组）；
/// updated_at 为 epoch 秒（也容忍字符串），last_error 为上次更新失败原因。
struct Subscription: Decodable, Identifiable, Equatable {
    let id: String
    var name: String
    var url: String
    /// 列表展示用的打码地址；编辑仍用 url 原文
    let urlMasked: String?
    var enabled: Bool
    var exclude: String
    var include: String
    let nodeCount: Int?
    let updatedAt: String?
    let lastError: String?

    /// 本地新建、还没保存到路由器
    var isLocalNew: Bool { id.hasPrefix("local-") }

    init(id: String, name: String, url: String, urlMasked: String? = nil,
         enabled: Bool = true, exclude: String = "", include: String = "",
         nodeCount: Int? = nil, updatedAt: String? = nil, lastError: String? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.urlMasked = urlMasked
        self.enabled = enabled
        self.exclude = exclude
        self.include = include
        self.nodeCount = nodeCount
        self.updatedAt = updatedAt
        self.lastError = lastError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? UUID().uuidString
        name = flexString(c, .name) ?? "未命名订阅"
        url = flexString(c, .url) ?? ""
        urlMasked = flexString(c, .urlMasked)
        enabled = flexBool(c, .enabled) ?? true
        exclude = flexString(c, .exclude) ?? ""
        include = flexString(c, .include) ?? ""
        nodeCount = flexInt(c, .nodeCount)
        updatedAt = flexString(c, .updatedAt)
        let error = flexString(c, .lastError)
        lastError = (error?.isEmpty == false) ? error : nil
    }

    enum CodingKeys: String, CodingKey {
        case id, name, url, enabled, exclude, include
        case urlMasked = "url_masked"
        case nodeCount = "node_count"
        case updatedAt = "updated_at"
        case lastError = "last_error"
    }
}

/// GET /api/subscriptions：{subscriptions:[...]}
struct SubscriptionsResponse: Decodable {
    let subscriptions: [Subscription]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subscriptions = ((try? c.decodeIfPresent([Subscription].self, forKey: .subscriptions)) ?? nil) ?? []
    }

    enum CodingKeys: String, CodingKey { case subscriptions }
}

/// POST /api/subscriptions/update 同步返回：{ok, apply, updated/subscriptions, total_nodes}
struct SubscriptionUpdateResponse: Decodable {
    let ok: Bool
    let apply: String?
    let subscriptions: [Subscription]?
    let totalNodes: Int?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok) ?? false
        apply = flexString(c, .apply)?.lowercased()
        subscriptions = ((try? c.decodeIfPresent([Subscription].self, forKey: .subscriptions)) ?? nil)
            ?? ((try? c.decodeIfPresent([Subscription].self, forKey: .updated)) ?? nil)
        totalNodes = flexInt(c, .totalNodes)
    }

    enum CodingKeys: String, CodingKey {
        case ok, apply, subscriptions, updated
        case totalNodes = "total_nodes"
    }
}

/// 黑白名单四组（GET /api/lists，含 apply_kind）
struct AccessLists: Decodable, Equatable {
    var whiteDomains: [String]
    var whiteIPs: [String]
    var blackDomains: [String]
    var blackIPs: [String]
    let applyKind: String?

    static let empty = AccessLists(whiteDomains: [], whiteIPs: [],
                                   blackDomains: [], blackIPs: [])

    init(whiteDomains: [String], whiteIPs: [String],
         blackDomains: [String], blackIPs: [String], applyKind: String? = nil) {
        self.whiteDomains = whiteDomains
        self.whiteIPs = whiteIPs
        self.blackDomains = blackDomains
        self.blackIPs = blackIPs
        self.applyKind = applyKind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        whiteDomains = flexStringArray(c, .whiteDomains)
        whiteIPs = flexStringArray(c, .whiteIPs)
        blackDomains = flexStringArray(c, .blackDomains)
        blackIPs = flexStringArray(c, .blackIPs)
        applyKind = flexString(c, .applyKind)?.lowercased()
    }

    enum CodingKeys: String, CodingKey {
        case whiteDomains = "white_domains"
        case whiteIPs = "white_ips"
        case blackDomains = "black_domains"
        case blackIPs = "black_ips"
        case applyKind = "apply_kind"
    }
}

/// POST /api/lists 返回：{ok, apply, counts:{white_domains:N,...}}
struct ListsSaveResponse: Decodable {
    let ok: Bool
    let apply: String?
    let counts: [String: Int]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = flexBool(c, .ok) ?? false
        apply = flexString(c, .apply)?.lowercased()
        counts = (try? c.decodeIfPresent([String: Int].self, forKey: .counts)) ?? nil
    }

    enum CodingKeys: String, CodingKey { case ok, apply, counts }
}

/// 虚拟组的一个成员：{id,name,latency_ms,alive,delay_ms,active}，后三者可为 null
struct GroupMember: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let latencyMs: Int?
    let alive: Bool?
    let delayMs: Int?
    let active: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = flexID(c, .id) ?? ""
        name = flexString(c, .name) ?? ""
        latencyMs = flexInt(c, .latencyMs)
        alive = flexBool(c, .alive)
        delayMs = flexInt(c, .delayMs)
        active = flexBool(c, .active) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, name, alive, active
        case latencyMs = "latency_ms"
        case delayMs = "delay_ms"
    }
}

/// 虚拟组（策略组）。id 即出站 id "group:<gid>"，group_id 为裸 gid；
/// 没有 enabled 字段。active_member 为 {id,name,delay_ms} 或 null。
struct NodeGroup: Decodable, Identifiable, Equatable {
    let id: String
    let groupID: String
    var name: String
    var strategy: String
    let strategyLabel: String?
    let members: [GroupMember]
    var memberIDs: [String]
    let memberCount: Int
    var selectedMemberID: String?
    let activeMemberID: String?
    let activeMemberName: String?
    let activeDelayMs: Int?
    let healthyCount: Int?
    let isMain: Bool

    var isLocalNew: Bool { id.hasPrefix("local-") }

    /// 出站选择器里用的 id："group:<gid>"
    var targetID: String {
        if id.hasPrefix("group:") { return id }
        return "group:\(groupID.isEmpty ? id : groupID)"
    }

    /// 当前实际出站成员：优先 active_member，其次 members 里 active 的，
    /// 再其次手动选定的 selected_member_id
    var currentID: String? {
        activeMemberID ?? members.first(where: { $0.active })?.id ?? selectedMemberID
    }
    var currentName: String? {
        if let activeMemberName, !activeMemberName.isEmpty { return activeMemberName }
        if let currentID,
           let member = members.first(where: { $0.id == currentID }),
           !member.name.isEmpty {
            return member.name
        }
        return nil
    }
    /// 当前成员延迟：active delay 优先，其次成员 latency
    var currentLatencyMs: Int? {
        if let activeDelayMs { return activeDelayMs }
        guard let currentID else { return nil }
        let member = members.first(where: { $0.id == currentID })
        return member?.delayMs ?? member?.latencyMs
    }

    init(id: String, groupID: String = "", name: String, strategy: String,
         strategyLabel: String? = nil, members: [GroupMember] = [],
         memberIDs: [String], memberCount: Int? = nil,
         selectedMemberID: String? = nil, activeMemberID: String? = nil,
         activeMemberName: String? = nil, activeDelayMs: Int? = nil,
         healthyCount: Int? = nil, isMain: Bool = false) {
        self.id = id
        self.groupID = groupID
        self.name = name
        self.strategy = strategy
        self.strategyLabel = strategyLabel
        self.members = members
        self.memberIDs = memberIDs
        self.memberCount = memberCount ?? memberIDs.count
        self.selectedMemberID = selectedMemberID
        self.activeMemberID = activeMemberID
        self.activeMemberName = activeMemberName
        self.activeDelayMs = activeDelayMs
        self.healthyCount = healthyCount
        self.isMain = isMain
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groupID = flexID(c, .groupID) ?? ""
        id = flexID(c, .id) ?? (groupID.isEmpty ? UUID().uuidString : "group:\(groupID)")
        name = flexString(c, .name) ?? "未命名虚拟组"
        strategy = (flexString(c, .strategy) ?? "least_load").lowercased()
        strategyLabel = flexString(c, .strategyLabel)
        members = ((try? c.decodeIfPresent([GroupMember].self, forKey: .members)) ?? nil) ?? []
        var ids = flexStringArray(c, .memberIDs)
        if ids.isEmpty { ids = members.map(\.id).filter { !$0.isEmpty } }
        memberIDs = ids
        memberCount = flexInt(c, .memberCount) ?? ids.count
        selectedMemberID = flexID(c, .selectedMemberID)
        if let active = (try? c.decodeIfPresent(ActiveMember.self, forKey: .activeMember)) ?? nil {
            activeMemberID = active.id.isEmpty ? nil : active.id
            activeMemberName = active.name.isEmpty ? nil : active.name
            activeDelayMs = active.delayMs
        } else if let activeID = flexID(c, .activeMember) {
            activeMemberID = activeID
            activeMemberName = nil
            activeDelayMs = nil
        } else {
            activeMemberID = nil
            activeMemberName = nil
            activeDelayMs = nil
        }
        healthyCount = flexInt(c, .healthyCount)
        isMain = flexBool(c, .isMain) ?? false
    }

    private struct ActiveMember: Decodable {
        let id: String
        let name: String
        let delayMs: Int?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = flexID(c, .id) ?? ""
            name = flexString(c, .name) ?? ""
            delayMs = flexInt(c, .delayMs)
        }

        enum CodingKeys: String, CodingKey {
            case id, name
            case delayMs = "delay_ms"
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, strategy, members
        case groupID = "group_id"
        case strategyLabel = "strategy_label"
        case memberIDs = "member_ids"
        case memberCount = "member_count"
        case selectedMemberID = "selected_member_id"
        case activeMember = "active_member"
        case healthyCount = "healthy_count"
        case isMain = "is_main"
    }
}

/// 五种策略（后端真实 value）
enum GroupStrategy: String, CaseIterable, Identifiable {
    case failover = "failover"
    case leastPing = "least_ping"
    case leastLoad = "least_load"
    case roundRobin = "round_robin"
    case manual = "manual"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .failover: return "自动容灾"
        case .leastPing: return "最低延迟"
        case .leastLoad: return "综合优选"
        case .roundRobin: return "负载均衡"
        case .manual: return "手动选择"
        }
    }

    var detail: String {
        switch self {
        case .failover: return "按顺序用第一个可用的成员，挂了自动切下一个"
        case .leastPing: return "定期测速，自动用延迟最低的成员"
        case .leastLoad: return "综合延迟与健康状态自动优选成员"
        case .roundRobin: return "连接依次轮流走每个成员，兼顾健康检查"
        case .manual: return "固定用选定的成员，手动切换"
        }
    }

    /// 接口策略值 → 中文名；未知值原样返回
    static func label(for raw: String) -> String {
        if let known = GroupStrategy(rawValue: raw.lowercased()) {
            return known.label
        }
        return raw
    }
}

/// GET /api/groups 的 strategies[] 一项：{value,label}
struct GroupStrategyOption: Decodable, Identifiable, Equatable {
    let value: String
    let label: String
    var id: String { value }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = flexString(c, .value) ?? ""
        label = flexString(c, .label) ?? value
    }

    enum CodingKeys: String, CodingKey { case value, label }
}

/// GET /api/groups：{groups:[...], strategies:[...], targets:[...], main_target:{...}}
struct GroupsResponse: Decodable {
    let groups: [NodeGroup]
    let strategies: [GroupStrategyOption]
    let targets: [ShuntTarget]
    let mainTarget: ShuntTarget?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        groups = ((try? c.decodeIfPresent([NodeGroup].self, forKey: .groups)) ?? nil) ?? []
        strategies = ((try? c.decodeIfPresent([GroupStrategyOption].self, forKey: .strategies)) ?? nil) ?? []
        targets = ((try? c.decodeIfPresent([ShuntTarget].self, forKey: .targets)) ?? nil) ?? []
        if let obj = (try? c.decodeIfPresent(ShuntTarget.self, forKey: .mainTarget)) ?? nil {
            mainTarget = obj
        } else if let str = flexString(c, .mainTarget), !str.isEmpty {
            mainTarget = ShuntTarget(id: str, name: "")
        } else {
            mainTarget = nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case groups, strategies, targets
        case mainTarget = "main_target"
    }
}

/// 规则信息：{date, generated_at, updated_at}，时间为 epoch 秒或字符串
struct RulesInfo: Decodable, Equatable {
    let date: String?
    let generatedAt: String?
    let updatedAt: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = flexString(c, .date)
        generatedAt = flexString(c, .generatedAt)
        updatedAt = flexString(c, .updatedAt)
    }

    enum CodingKeys: String, CodingKey {
        case date
        case generatedAt = "generated_at"
        case updatedAt = "updated_at"
    }
}

/// GET /api/update/check?refresh=1：
/// {fancyss:{local:{version},has_update,recommended,stable:{...},prerelease:{...}},
///  rules:{...}, kernels:{xray:{version},chinadns_ng:{version}},
///  plugin:{version,online_update,note}}
struct UpdateCheckResponse: Decodable {
    let currentVersion: String?
    let stableVersion: String?
    let prereleaseVersion: String?
    let hasUpdate: Bool?
    /// 推荐通道（"stable"/"prerelease" 等，后端原样透传的未知形状容错解码）
    let recommended: String?
    let stableNotes: String?
    let prereleaseNotes: String?
    let stablePublishedAt: String?
    let prereleasePublishedAt: String?
    let fancyssError: String?
    let rules: RulesInfo?
    let xrayVersion: String?
    let chinadnsVersion: String?
    /// 接口插件（fancyssapi）版本，与 fancyss 本体版本是两回事
    let pluginVersion: String?
    let pluginOnlineUpdate: Bool?
    let pluginNote: String?

    var latestVersion: String? { stableVersion }
    var rulesUpdatedAt: String? { rules?.updatedAt ?? rules?.generatedAt }
    /// 展示的更新说明：推荐预发布时优先预发布说明，否则正式版说明
    var releaseNote: String? {
        if recommended?.lowercased().contains("pre") == true {
            return prereleaseNotes ?? stableNotes
        }
        return stableNotes ?? prereleaseNotes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fancyss = (try? c.decodeIfPresent(FancyssPart.self, forKey: .fancyss)) ?? nil
        let kernels = (try? c.decodeIfPresent(KernelsPart.self, forKey: .kernels)) ?? nil
        let plugin = (try? c.decodeIfPresent(PluginPart.self, forKey: .plugin)) ?? nil
        currentVersion = fancyss?.localVersion
        stableVersion = fancyss?.stable?.version
        prereleaseVersion = fancyss?.prerelease?.version
        hasUpdate = fancyss?.hasUpdate
        recommended = fancyss?.recommended
        stableNotes = fancyss?.stable?.notes
        prereleaseNotes = fancyss?.prerelease?.notes
        stablePublishedAt = fancyss?.stable?.publishedAt
        prereleasePublishedAt = fancyss?.prerelease?.publishedAt
        fancyssError = fancyss?.error
        rules = (try? c.decodeIfPresent(RulesInfo.self, forKey: .rules)) ?? nil
        xrayVersion = kernels?.xrayVersion
        chinadnsVersion = kernels?.chinadnsVersion
        pluginVersion = plugin?.version
        pluginOnlineUpdate = plugin?.onlineUpdate
        pluginNote = plugin?.note
    }

    private struct ReleasePart: Decodable {
        let version: String?
        let notes: String?
        let publishedAt: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = flexString(c, .version) ?? flexString(c, .tag)
            notes = flexString(c, .notes) ?? flexString(c, .note)
            publishedAt = flexString(c, .publishedAt)
        }

        enum CodingKeys: String, CodingKey {
            case version, tag, notes, note
            case publishedAt = "published_at"
        }
    }

    private struct FancyssPart: Decodable {
        let localVersion: String?
        let hasUpdate: Bool?
        let recommended: String?
        let stable: ReleasePart?
        let prerelease: ReleasePart?
        let error: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if let local = (try? c.decodeIfPresent(LocalPart.self, forKey: .local)) ?? nil {
                localVersion = local.version
            } else {
                localVersion = flexString(c, .local)
            }
            hasUpdate = flexBool(c, .hasUpdate)
            if let text = flexString(c, .recommended), !text.isEmpty {
                recommended = text
            } else if let obj = (try? c.decodeIfPresent(RecommendedPart.self, forKey: .recommended)) ?? nil {
                recommended = obj.channel ?? obj.version
            } else {
                recommended = nil
            }
            stable = (try? c.decodeIfPresent(ReleasePart.self, forKey: .stable)) ?? nil
            prerelease = (try? c.decodeIfPresent(ReleasePart.self, forKey: .prerelease)) ?? nil
            let err = flexString(c, .error)
            error = (err?.isEmpty == false) ? err : nil
        }

        private struct LocalPart: Decodable {
            let version: String?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                version = flexString(c, .version)
            }
            enum CodingKeys: String, CodingKey { case version }
        }

        private struct RecommendedPart: Decodable {
            let channel: String?
            let version: String?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                channel = flexString(c, .channel) ?? flexString(c, .name)
                version = flexString(c, .version) ?? flexString(c, .tag)
            }
            enum CodingKeys: String, CodingKey { case channel, name, version, tag }
        }

        enum CodingKeys: String, CodingKey {
            case local, recommended, stable, prerelease, error
            case hasUpdate = "has_update"
        }
    }

    private struct KernelsPart: Decodable {
        let xrayVersion: String?
        let chinadnsVersion: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            xrayVersion = ((try? c.decodeIfPresent(VersionPart.self, forKey: .xray)) ?? nil)?.version
            chinadnsVersion = ((try? c.decodeIfPresent(VersionPart.self, forKey: .chinadnsNG)) ?? nil)?.version
        }

        private struct VersionPart: Decodable {
            let version: String?
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                version = flexString(c, .version)
            }
            enum CodingKeys: String, CodingKey { case version }
        }

        enum CodingKeys: String, CodingKey {
            case xray
            case chinadnsNG = "chinadns_ng"
        }
    }

    private struct PluginPart: Decodable {
        let version: String?
        let onlineUpdate: Bool?
        let note: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = flexString(c, .version)
            onlineUpdate = flexBool(c, .onlineUpdate)
            note = flexString(c, .note)
        }

        enum CodingKeys: String, CodingKey {
            case version, note
            case onlineUpdate = "online_update"
        }
    }

    enum CodingKeys: String, CodingKey { case fancyss, rules, kernels, plugin }
}

/// 规则更新状态：POST /api/update/rules 返回 202 {ok,state:"running"}，
/// GET /api/update/rules/status 返回 {state,running,ok,log_tail,rules}
struct RulesUpdateStatus: Decodable {
    /// idle / running / done / failed
    let state: String
    let running: Bool
    let ok: Bool?
    let logTail: [String]
    let rules: RulesInfo?

    var isRunning: Bool { running || state == "running" }
    var isDone: Bool { state == "done" }
    var isFailed: Bool { state == "failed" }
    var lastLogLine: String? {
        logTail.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    init(state: String, running: Bool, ok: Bool? = nil,
         logTail: [String] = [], rules: RulesInfo? = nil) {
        self.state = state
        self.running = running
        self.ok = ok
        self.logTail = logTail
        self.rules = rules
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // 409 响应把状态嵌在 status 里，一并容忍
        if let nested = (try? c.decodeIfPresent(RulesUpdateStatus.self, forKey: .status)) ?? nil {
            self = nested
            return
        }
        state = (flexString(c, .state) ?? "idle").lowercased()
        running = flexBool(c, .running) ?? (state == "running")
        ok = flexBool(c, .ok)
        if let list = try? c.decode([String].self, forKey: .logTail) {
            logTail = list
        } else if let text = flexString(c, .logTail), !text.isEmpty {
            logTail = text.components(separatedBy: "\n")
        } else {
            logTail = []
        }
        rules = (try? c.decodeIfPresent(RulesInfo.self, forKey: .rules)) ?? nil
    }

    enum CodingKeys: String, CodingKey {
        case state, running, ok, rules, status
        case logTail = "log_tail"
    }
}

/// 实时日志单个目标状态：{enabled, level, remaining_sec, size_bytes}
struct LiveLogTargetStatus: Decodable, Equatable {
    let enabled: Bool
    let level: String?
    let remainingSec: Int64?
    let sizeBytes: Int64?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = flexBool(c, .enabled) ?? flexBool(c, .enable) ?? false
        level = flexString(c, .level)
        remainingSec = flexInt64(c, .remainingSec)
        sizeBytes = flexInt64(c, .sizeBytes)
    }

    enum CodingKeys: String, CodingKey {
        case enabled, enable, level
        case remainingSec = "remaining_sec"
        case sizeBytes = "size_bytes"
    }
}

/// GET /api/runtime-log/status：{xray:{...}, chinadns:{...}, ttl_options_min:[5,10,15,30]}
struct LiveLogStatusResponse: Decodable {
    let xray: LiveLogTargetStatus?
    let chinadns: LiveLogTargetStatus?
    let ttlOptionsMin: [Int]

    func status(for target: String) -> LiveLogTargetStatus? {
        target == "chinadns" ? chinadns : xray
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        xray = (try? c.decodeIfPresent(LiveLogTargetStatus.self, forKey: .xray)) ?? nil
        chinadns = (try? c.decodeIfPresent(LiveLogTargetStatus.self, forKey: .chinadns)) ?? nil
        var options: [Int] = []
        if let list = try? c.decode([Int].self, forKey: .ttlOptionsMin) {
            options = list
        }
        ttlOptionsMin = options.isEmpty ? [5, 10, 15, 30] : options
    }

    enum CodingKeys: String, CodingKey {
        case xray, chinadns
        case ttlOptionsMin = "ttl_options_min"
    }
}

/// GET /api/runtime-log/read 返回：{target, lines[], offset, next_offset, total}
/// 增量读用 next_offset 继续；total 变化（清空/窗口滑动）时从头重读。
struct LiveLogReadResponse: Decodable {
    let target: String
    let lines: [String]
    let offset: Int
    let nextOffset: Int
    let total: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = flexString(c, .target) ?? ""
        if let list = try? c.decode([String].self, forKey: .lines) {
            lines = list
        } else if let text = flexString(c, .lines), !text.isEmpty {
            lines = text.components(separatedBy: "\n")
        } else {
            lines = []
        }
        offset = flexInt(c, .offset) ?? 0
        nextOffset = flexInt(c, .nextOffset) ?? (offset + lines.count)
        total = flexInt(c, .total) ?? nextOffset
    }

    enum CodingKeys: String, CodingKey {
        case target, lines, offset, total
        case nextOffset = "next_offset"
    }
}
