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
    let name: String
    var enabled: Bool
    /// 规则所属范围：剩余主机规则一般为 "remaining"，设备组规则为组标识。
    /// 旧接口没有该字段，默认 "remaining"（排序接口要用）。
    let scope: String
    var order: Int
    /// "preset" / "custom"
    let matchType: String
    let presetID: String?
    let presetLabel: String?
    let presetSite: [String]
    let presetIP: [String]
    let customDomains: [String]
    let customIPs: [String]
    let protocols: [String]
    /// "tcp" / "udp" / "tcp,udp"（接口若给 "tcp/udp" 在此归一化）
    let network: String
    /// 端口串，空 = 全部端口
    let port: String
    let target: ShuntTarget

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
        } else {
            target = ShuntTarget(id: "direct", name: "直连")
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

/// 编辑/新建规则时提交的草稿，APIClient 负责拼请求体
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
