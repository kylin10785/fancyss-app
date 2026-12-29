import Foundation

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
        if let s = try? c.decode(String.self, forKey: .id) {
            id = s
        } else if let n = try? c.decode(Int.self, forKey: .id) {
            id = String(n)
        } else {
            id = ""
        }
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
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
        if let s = try? c.decode(String.self, forKey: .id) {
            id = s
        } else if let n = try? c.decode(Int.self, forKey: .id) {
            id = String(n)
        } else {
            id = UUID().uuidString
        }
        name = (try? c.decode(String.self, forKey: .name)) ?? "未知节点"
        latencyMs = (try? c.decodeIfPresent(Int.self, forKey: .latencyMs)) ?? nil
        current = ((try? c.decodeIfPresent(Bool.self, forKey: .current)) ?? nil) ?? false
    }
}

struct OKResponse: Decodable {
    let ok: Bool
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
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        latencyMs = (try? c.decodeIfPresent(Int.self, forKey: .latencyMs)) ?? nil
        if let s = try? c.decode(String.self, forKey: .id) {
            id = s
        } else if let n = try? c.decode(Int.self, forKey: .id) {
            id = String(n)
        } else {
            id = nil
        }
    }
}

/// POST /api/pingall 返回，容忍 {ok} 或 {ok, nodes:[...]}
struct PingAllResponse: Decodable {
    let ok: Bool?
    let nodes: [Node]?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        nodes = (try? c.decodeIfPresent([Node].self, forKey: .nodes)) ?? nil
    }

    enum CodingKeys: String, CodingKey { case ok, nodes }
}

struct ShuntResponse: Decodable {
    let rules: [ShuntRule]
    let fallback: CurrentNode?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = ((try? c.decodeIfPresent([ShuntRule].self, forKey: .rules)) ?? nil) ?? []
        fallback = (try? c.decodeIfPresent(CurrentNode.self, forKey: .fallback)) ?? nil
    }

    enum CodingKeys: String, CodingKey { case rules, fallback }
}

struct ShuntRule: Decodable, Identifiable {
    let id: String
    let name: String
    let target: CurrentNode
    let enabled: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try? c.decode(String.self, forKey: .id) {
            id = v
        } else if let n = try? c.decode(Int.self, forKey: .id) {
            id = String(n)
        } else {
            id = UUID().uuidString
        }
        name = (try? c.decode(String.self, forKey: .name)) ?? "未命名规则"
        if let obj = try? c.decode(CurrentNode.self, forKey: .target) {
            target = obj
        } else if let str = try? c.decode(String.self, forKey: .target) {
            target = CurrentNode(id: str, name: str == "direct" ? "直连" : str)
        } else {
            target = CurrentNode(id: "direct", name: "直连")
        }
        enabled = ((try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? nil) ?? true
    }

    enum CodingKeys: String, CodingKey { case id, name, target, enabled }
}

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
        upBytes = (try? c.decodeIfPresent(Int64.self, forKey: .upBytes)) ?? nil
        downBytes = (try? c.decodeIfPresent(Int64.self, forKey: .downBytes)) ?? nil
    }
}
