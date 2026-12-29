import Foundation

/// 分流草稿保存的动画阶段：悬浮条按阶段显示转圈 / 重启 / 打勾
enum ApplyPhase: Equatable {
    case idle
    /// 保存请求进行中；restart=true 表示草稿含需重启项，文案「正在重启插件…」，
    /// 否则规则类默认热重载，文案「正在热重载…」
    case applying(restart: Bool)
    /// 接口返回 apply=restart（保存前按热重载预期）：短暂显示「正在重启插件…」再打勾
    case restarting
    /// 成功打勾，文案如实区分：热重载完成 / 已应用（全重启）/ 已保存
    case succeeded(String)
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var status: StatusResponse?
    @Published var nodes: [Node] = []
    @Published var shunt: ShuntResponse?
    @Published var dns: DNSResponse?
    @Published var logLines: [String] = []
    @Published var traffic: TrafficResponse?
    @Published var detail: DetailResponse?
    /// v1.3.0：虚拟节点（出站选择器要用）、订阅（首页概览要用）
    @Published var groups: [NodeGroup] = []
    @Published var subscriptions: [Subscription] = []

    @Published var isLoading = false
    @Published var busyMessage: String?
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var toastIsError = false

    // MARK: 分流待保存草稿
    //
    // 所有规则改动（启停/出站/增删复制/排序/兜底/编辑）只改本地草稿，
    // 点悬浮条「保存并应用」才一次批量 POST /api/shunt/apply。
    // baseline 是草稿开始时服务端的快照，改动计数 = 草稿与 baseline 的语义 diff；
    // 改回原样计数归零、草稿自动清除。有草稿时刷新不覆盖草稿（只更新
    // summary/设备组/预设等展示数据，规则与兜底仍显示草稿）。

    /// 草稿规则；nil = 无草稿，显示服务端规则
    @Published private(set) var draftRules: [ShuntRule]?
    /// 草稿兜底；nil = 兜底未改，显示服务端兜底
    @Published private(set) var draftFallback: ShuntTarget?
    private var baselineRules: [ShuntRule]?
    private var baselineFallbackID: String?

    @Published private(set) var applyPhase: ApplyPhase = .idle
    /// 本次保存开始时刻（悬浮条显示已用秒数）
    @Published private(set) var applyStartedAt: Date?
    /// 保存失败的错误原文（分流页弹框，草稿保留）
    @Published var applyError: String?

    /// 分流页实际显示的规则 / 兜底（有草稿显示草稿）
    var displayRules: [ShuntRule] { draftRules ?? shunt?.rules ?? [] }
    var displayFallback: ShuntTarget? { draftFallback ?? shunt?.fallback }
    var hasDraft: Bool { draftRules != nil }
    /// 保存动画进行中（含成功打勾展示期）：期间锁定规则编辑，防草稿与刷新打架
    var isDraftBusy: Bool { applyPhase != .idle }

    /// 改动计数：新增/删除/内容变化各算一处，排序变化算一处，兜底变化算一处
    var draftChangeCount: Int { draftDiff().count }
    /// 草稿是否含需重启项（被改/新增/删除的规则 apply_kind=restart，
    /// 或排序动到了这类规则）：按钮文案变「保存并重启」
    var draftNeedsRestart: Bool { draftDiff().needsRestart }

    private func draftDiff() -> (count: Int, needsRestart: Bool) {
        guard let draft = draftRules, let baseline = baselineRules else {
            return (0, false)
        }
        var count = 0
        var needsRestart = false
        let baselineByID = Dictionary(baseline.map { ($0.id, $0) },
                                      uniquingKeysWith: { first, _ in first })
        let draftByID = Dictionary(draft.map { ($0.id, $0) },
                                   uniquingKeysWith: { first, _ in first })
        let draftIDs = Set(draft.map(\.id))
        let baselineIDs = Set(baseline.map(\.id))
        for id in draftIDs.subtracting(baselineIDs) {
            count += 1
            if draftByID[id]?.requiresRestart == true { needsRestart = true }
        }
        for id in baselineIDs.subtracting(draftIDs) {
            count += 1
            if baselineByID[id]?.requiresRestart == true { needsRestart = true }
        }
        for rule in draft {
            guard let base = baselineByID[rule.id] else { continue }
            if !Self.rulesSemanticallyEqual(rule, base) {
                count += 1
                if rule.requiresRestart || base.requiresRestart { needsRestart = true }
            }
        }
        let commonBaselineOrder = baseline.map(\.id).filter { draftIDs.contains($0) }
        let commonDraftOrder = draft.map(\.id).filter { baselineIDs.contains($0) }
        if commonBaselineOrder != commonDraftOrder {
            count += 1
            if draft.contains(where: { baselineIDs.contains($0.id) && $0.requiresRestart }) {
                needsRestart = true
            }
        }
        if let fallback = draftFallback, fallback.id != baselineFallbackID {
            count += 1
        }
        return (count, needsRestart)
    }

    /// 语义相等：只比会提交的字段，不比流量/延迟/预设展示信息
    private static func rulesSemanticallyEqual(_ a: ShuntRule, _ b: ShuntRule) -> Bool {
        a.name == b.name
            && a.enabled == b.enabled
            && a.matchType == b.matchType
            && a.presetID == b.presetID
            && a.customDomains == b.customDomains
            && a.customIPs == b.customIPs
            && a.protocols == b.protocols
            && a.network == b.network
            && a.port == b.port
            && a.target.id == b.target.id
    }

    /// 开始草稿（拍 baseline 快照）；已有草稿或还没拉到分流数据时返回 false
    @discardableResult
    private func ensureDraft() -> Bool {
        if draftRules != nil { return true }
        guard let shunt else { return false }
        baselineRules = shunt.rules
        baselineFallbackID = shunt.fallback?.id
        draftRules = shunt.rules
        draftFallback = nil
        return true
    }

    private func clearDraft() {
        draftRules = nil
        draftFallback = nil
        baselineRules = nil
        baselineFallbackID = nil
    }

    /// 改动改回原样（计数归零）时自动清除草稿，悬浮条消失
    private func normalizeDraft() {
        if draftRules != nil && draftChangeCount == 0 {
            clearDraft()
        }
    }

    // MARK: 分流检测

    @Published var checkResult: ShuntCheckResponse?
    @Published var checkError: String?
    @Published var isCheckingDomain = false
    @Published private(set) var checkHistory: [String] = []

    // MARK: 详细状态 / 附加功能

    @Published var detailLoading = false
    @Published var detailError: String?

    @Published var remoteSettings: [RemoteSetting] = []
    @Published var remoteSettingsLoading = false
    @Published var remoteSettingsError: String?
    /// 正在提交的附加功能：key → apply_kind（行内动画文案按它区分热重载/重启）
    @Published private(set) var updatingSettings: [String: String] = [:]

    private var toastTask: Task<Void, Never>?

    /// 本地测速结果缓存：切 Tab / 刷新节点列表时保留，不被接口旧值覆盖
    private var latencyCache: [String: Int] = [:]

    init() {
        checkHistory = UserDefaults.standard.stringArray(forKey: "shuntCheckHistory") ?? []
    }

    private func mergeLatency(_ fetched: [Node]) -> [Node] {
        fetched.map { node in
            if let cached = latencyCache[node.id] {
                return Node(id: node.id, name: node.name, latencyMs: cached, current: node.current)
            }
            return node
        }
    }

    func showToast(_ message: String, isError: Bool = false) {
        toast = message
        toastIsError = isError
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { toast = nil }
        }
    }

    // MARK: - 刷新

    func refreshHome(using client: APIClient) async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let s = client.status()
            async let n = client.nodes()
            status = try await s
            nodes = mergeLatency(try await n)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        // 流量单独取，失败不影响首页
        traffic = try? await client.traffic()
        // 运行概览卡数据：detail（时长/内存/规则数）+ 订阅更新时间，
        // 旧后端没有这些接口时保持旧值/空，概览卡显示「—」
        if let fresh = try? await client.detail() {
            detail = fresh
        }
        if let fresh = try? await client.subscriptions() {
            subscriptions = fresh
        }
    }

    /// 首页概览「订阅更新」：优先订阅列表里最近一次更新时间，
    /// 其次 status/detail 可能带的 subscription_updated_at
    var subscriptionUpdatedText: String? {
        let times = subscriptions.compactMap { formatTimestamp($0.updatedAt) }
        if let latest = times.max() { return latest }
        return formatTimestamp(status?.subscriptionUpdatedAt)
            ?? formatTimestamp(detail?.subscriptionUpdatedAt)
    }

    func refreshNodes(using client: APIClient) async {
        isLoading = true
        defer { isLoading = false }
        do {
            nodes = mergeLatency(try await client.nodes())
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        if let fresh = try? await client.groups() {
            groups = fresh
        }
    }

    /// 拉虚拟节点列表（失败抛错给页面显示；成功更新 vm.groups 供选择器用）
    func loadGroups(using client: APIClient) async throws {
        groups = try await client.groups()
    }

    /// 拉订阅列表（失败抛错给页面显示）
    func loadSubscriptions(using client: APIClient) async throws {
        subscriptions = try await client.subscriptions()
    }

    /// 出站选择项：直连 / 主节点 / 设备组 / 虚拟节点 / 全部节点
    func targetOptions() -> [TargetOption] {
        var options: [TargetOption] = [
            TargetOption(id: "direct", name: "直连"),
            TargetOption(id: "main", name: "主节点"),
        ]
        // 虚拟组出站 id 为 group:<gid>，与设备组的 group:<id> 同前缀：
        // 虚拟组先入列，去重时优先保留虚拟组
        for group in groups {
            options.append(TargetOption(
                id: group.targetID, name: group.name,
                latencyMs: group.currentLatencyMs
                    ?? nodes.first { $0.id == group.currentID }?.latencyMs,
                detail: "虚拟节点 · \(group.strategyLabel ?? GroupStrategy.label(for: group.strategy))"))
        }
        for group in shunt?.deviceGroups ?? [] {
            options.append(TargetOption(id: "group:\(group.id)",
                                        name: group.name, detail: "设备组"))
        }
        options += nodes.map {
            TargetOption(id: $0.id, name: $0.name, latencyMs: $0.latencyMs)
        }
        var seen = Set<String>()
        return options.filter { seen.insert($0.id).inserted }
    }

    /// 有待保存草稿时下拉刷新不覆盖草稿：服务端数据照常更新
    /// （状态条/设备组/预设），规则与兜底仍显示草稿，baseline 不动。
    /// 计数为零的残留草稿（保存成功但刷新失败时采用的新基线）直接清掉，
    /// 让新鲜服务端数据接管。返回是否拉取成功。
    @discardableResult
    func refreshShunt(using client: APIClient) async -> Bool {
        if draftRules != nil && draftChangeCount == 0 {
            clearDraft()
        }
        isLoading = true
        defer { isLoading = false }
        var ok = false
        do {
            async let sh = client.shunt()
            async let n = client.nodes()
            shunt = try await sh
            nodes = mergeLatency(try await n)
            errorMessage = nil
            ok = true
        } catch {
            errorMessage = error.localizedDescription
        }
        dns = try? await client.dns()
        // 旧接口没有 summary 时，状态条流量总计靠 /api/traffic 兜底
        traffic = try? await client.traffic()
        // 虚拟节点进出站选择器；旧后端没有该接口时保持空
        if let fresh = try? await client.groups() {
            groups = fresh
        }
        return ok
    }

    func refreshLog(using client: APIClient) async {
        isLoading = true
        defer { isLoading = false }
        do {
            logLines = try await client.log(lines: 200)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func refreshDetail(using client: APIClient) async {
        detailLoading = true
        defer { detailLoading = false }
        do {
            detail = try await client.detail()
            detailError = nil
        } catch {
            detailError = error.localizedDescription
        }
    }

    // MARK: - 操作

    func toggle(enable: Bool, using client: APIClient) async {
        busyMessage = enable ? "正在开启…" : "正在关闭…"
        defer { busyMessage = nil }
        do {
            try await client.toggle(enable: enable)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await refreshHome(using: client)
            showToast(enable ? "已开启" : "已关闭")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshHome(using: client)
        }
    }

    func switchTo(_ node: Node, using client: APIClient) async {
        busyMessage = "正在切换节点…"
        defer { busyMessage = nil }
        do {
            try await client.switchNode(id: node.id)
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await refreshHome(using: client)
            showToast("已切换到 \(node.name)")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func ping(_ node: Node, using client: APIClient) async {
        busyMessage = "正在测速 \(node.name)…"
        defer { busyMessage = nil }
        do {
            let resp = try await client.ping(id: node.id)
            if let ms = resp.latencyMs {
                latencyCache[node.id] = ms
            }
            if let ms = resp.latencyMs,
               let idx = nodes.firstIndex(where: { $0.id == node.id }) {
                let old = nodes[idx]
                nodes[idx] = Node(id: old.id, name: old.name, latencyMs: ms, current: old.current)
                showToast("\(node.name)：\(ms) ms")
            } else {
                await refreshNodes(using: client)
                showToast("测速完成")
            }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func pingAll(using client: APIClient) async {
        busyMessage = "正在全部测速，可能要等一会儿…"
        defer { busyMessage = nil }
        do {
            let resp = try await client.pingAll()
            if let updated = resp.nodes, !updated.isEmpty {
                for node in updated {
                    if let ms = node.latencyMs { latencyCache[node.id] = ms }
                }
                nodes = mergeLatency(updated)
            } else {
                await refreshNodes(using: client)
            }
            showToast("全部测速完成")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func restart(using client: APIClient) async {
        busyMessage = "正在重启插件…"
        defer { busyMessage = nil }
        do {
            try await client.restart()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await refreshHome(using: client)
            showToast("重启完成")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func subscribe(using client: APIClient) async {
        busyMessage = "正在更新订阅…"
        defer { busyMessage = nil }
        do {
            try await client.subscribe()
            await refreshHome(using: client)
            showToast("订阅已更新")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 分流草稿改动（全部只改本地，不发请求）

    func draftToggle(rule: ShuntRule, enabled: Bool) {
        guard !isDraftBusy, ensureDraft(), var rules = draftRules,
              let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[idx].enabled = enabled
        draftRules = rules
        normalizeDraft()
    }

    func draftSetTarget(rule: ShuntRule, nodeID: String, nodeName: String) {
        guard !isDraftBusy, ensureDraft(), var rules = draftRules,
              let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        let old = rules[idx].target
        rules[idx].target = ShuntTarget(
            id: nodeID, name: nodeName, kind: old.kind,
            latencyMs: old.id == nodeID ? old.latencyMs : nil,
            uplink: old.id == nodeID ? old.uplink : nil,
            downlink: old.id == nodeID ? old.downlink : nil)
        draftRules = rules
        normalizeDraft()
    }

    /// 编辑页保存 = 加入草稿。返回 nil 表示成功（本地操作不会失败，
    /// 保留签名让编辑页的错误弹框逻辑不变）。
    func draftAddRule(_ draft: ShuntRuleDraft, targetName: String) -> String? {
        guard !isDraftBusy, ensureDraft() else { return "分流数据还没加载好，稍后再试" }
        let rule = ShuntRule(
            id: "local-\(UUID().uuidString)",
            name: draft.name,
            enabled: true,
            scope: draft.scope ?? "remaining",
            order: draftRules?.count ?? 0,
            matchType: draft.matchType,
            presetID: draft.presetID,
            presetLabel: draft.presetLabel,
            presetSite: draft.presetSite,
            presetIP: draft.presetIP,
            customDomains: draft.customDomains,
            customIPs: draft.customIPs,
            protocols: draft.protocols,
            network: draft.network,
            port: draft.port,
            target: ShuntTarget(id: draft.targetID, name: targetName))
        draftRules?.append(rule)
        normalizeDraft()
        return nil
    }

    func draftUpdateRule(rule: ShuntRule, draft: ShuntRuleDraft, targetName: String) -> String? {
        guard !isDraftBusy, ensureDraft(), var rules = draftRules,
              let idx = rules.firstIndex(where: { $0.id == rule.id }) else {
            return "这条规则不在当前草稿里，刷新后再试"
        }
        var updated = rules[idx]
        updated.name = draft.name
        updated.matchType = draft.matchType
        updated.presetID = draft.presetID
        updated.presetLabel = draft.presetLabel
        updated.presetSite = draft.presetSite
        updated.presetIP = draft.presetIP
        updated.customDomains = draft.customDomains
        updated.customIPs = draft.customIPs
        updated.protocols = draft.protocols
        updated.network = draft.network
        updated.port = draft.port
        let oldTarget = updated.target
        updated.target = ShuntTarget(
            id: draft.targetID, name: targetName, kind: oldTarget.kind,
            latencyMs: oldTarget.id == draft.targetID ? oldTarget.latencyMs : nil,
            uplink: oldTarget.id == draft.targetID ? oldTarget.uplink : nil,
            downlink: oldTarget.id == draft.targetID ? oldTarget.downlink : nil)
        rules[idx] = updated
        draftRules = rules
        normalizeDraft()
        return nil
    }

    func draftDeleteRule(_ rule: ShuntRule) {
        guard !isDraftBusy, ensureDraft() else { return }
        draftRules?.removeAll { $0.id == rule.id }
        normalizeDraft()
    }

    func draftCopyRule(_ rule: ShuntRule) {
        guard !isDraftBusy, ensureDraft(), var rules = draftRules,
              let idx = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        let original = rules[idx]
        let copy = original.duplicated(id: "local-\(UUID().uuidString)",
                                       name: "\(original.name) 副本")
        rules.insert(copy, at: idx + 1)
        draftRules = rules
        normalizeDraft()
    }

    func draftReorderRules(_ reordered: [ShuntRule]) {
        guard !isDraftBusy, !reordered.isEmpty, ensureDraft() else { return }
        draftRules = reordered.enumerated().map { index, rule in
            var rule = rule
            rule.order = index
            return rule
        }
        normalizeDraft()
    }

    func draftSetFallback(nodeID: String, nodeName: String) {
        guard !isDraftBusy, ensureDraft() else { return }
        let old = displayFallback
        draftFallback = ShuntTarget(
            id: nodeID, name: nodeName, kind: old?.kind ?? "",
            latencyMs: old?.id == nodeID ? old?.latencyMs : nil,
            uplink: old?.id == nodeID ? old?.uplink : nil,
            downlink: old?.id == nodeID ? old?.downlink : nil)
        normalizeDraft()
    }

    /// 放弃草稿，恢复服务端状态
    func discardDraft() {
        guard !isDraftBusy else { return }
        clearDraft()
    }

    /// 保存并应用：一次批量 POST /api/shunt/apply。
    /// 规则类默认热重载；草稿含需重启项时全程显示「正在重启插件…」；
    /// 接口实际返回 apply=restart 而保存前按热重载预期时，补一段重启文案再打勾。
    /// 失败弹错误原文、草稿保留；成功打勾后刷新，悬浮条消失。
    func applyDraft(using client: APIClient) async {
        guard applyPhase == .idle, let draft = draftRules, draftChangeCount > 0 else { return }
        let predictedRestart = draftNeedsRestart
        let fallbackID = draftFallback?.id ?? shunt?.fallback?.id ?? "main"
        applyError = nil
        applyStartedAt = Date()
        applyPhase = .applying(restart: predictedRestart)
        do {
            let resp = try await client.shuntApply(rules: draft, fallbackTargetID: fallbackID)
            let mode = resp.apply ?? (predictedRestart ? "restart" : "hot")
            if mode == "restart" && !predictedRestart {
                applyPhase = .restarting
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            let message: String
            switch mode {
            case "restart": message = applyDoneMessage("已应用（全重启）", startedAt: applyStartedAt)
            case "none": message = applyDoneMessage("已保存", startedAt: applyStartedAt)
            default: message = applyDoneMessage("热重载完成", startedAt: applyStartedAt)
            }
            applyPhase = .succeeded(message)
            // 打勾展示期间刷新服务端数据（新规则拿到真实 id、流量更新）；
            // 刷新成功清草稿由新鲜数据接管，失败则把草稿采用为新基线
            // （计数归零、显示不回退，下次刷新成功时自动清掉）。
            if await refreshShunt(using: client) {
                clearDraft()
            } else {
                baselineRules = draftRules
                baselineFallbackID = draftFallback?.id ?? baselineFallbackID
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
            applyPhase = .idle
        } catch {
            applyPhase = .idle
            applyError = error.localizedDescription
        }
    }

    // MARK: - 分流检测

    func checkDomain(_ raw: String, using client: APIClient) async {
        let domain = Self.normalizeDomain(raw)
        guard !domain.isEmpty else {
            checkError = "请输入域名"
            return
        }
        isCheckingDomain = true
        defer { isCheckingDomain = false }
        checkError = nil
        do {
            checkResult = try await client.shuntCheck(domain: domain)
            checkHistory.removeAll { $0 == domain }
            checkHistory.insert(domain, at: 0)
            checkHistory = Array(checkHistory.prefix(8))
            UserDefaults.standard.set(checkHistory, forKey: "shuntCheckHistory")
        } catch {
            checkError = error.localizedDescription
        }
    }

    func clearCheckHistory() {
        checkHistory = []
        UserDefaults.standard.removeObject(forKey: "shuntCheckHistory")
    }

    /// 输入容错：粘贴整条 URL 也能查（去 scheme / 路径 / 端口，转小写）
    private static func normalizeDomain(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = text.range(of: "://") {
            text = String(text[range.upperBound...])
        }
        for separator in ["/", "?", "#"] {
            if let range = text.range(of: separator) {
                text = String(text[..<range.lowerBound])
            }
        }
        if let range = text.range(of: ":") {
            text = String(text[..<range.lowerBound])
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    // MARK: - 附加功能设置

    func refreshRemoteSettings(using client: APIClient) async {
        remoteSettingsLoading = true
        defer { remoteSettingsLoading = false }
        do {
            adoptRemoteSettings(try await client.remoteSettings())
            remoteSettingsError = nil
        } catch {
            remoteSettingsError = error.localizedDescription
        }
    }

    /// 采用服务端设置列表，但正在提交的项保留本地乐观值，防刷新覆盖
    private func adoptRemoteSettings(_ fresh: [RemoteSetting]) {
        var merged = fresh
        for key in updatingSettings.keys {
            if let local = remoteSettings.first(where: { $0.key == key }),
               let idx = merged.firstIndex(where: { $0.key == key }) {
                merged[idx].value = local.value
            }
        }
        remoteSettings = merged
    }

    /// 改动即提交：先本地乐观更新，行内按 apply_kind 显示热重载/重启动画，
    /// 成功 toast 如实区分 apply 模式并静默拉一次对齐服务端规范值；
    /// 失败回滚本地值并 toast 错误原文。
    func updateRemoteSetting(_ setting: RemoteSetting, value: SettingValue,
                             using client: APIClient) async {
        guard updatingSettings[setting.key] == nil else { return }
        let previous = setting.value
        setLocalSettingValue(key: setting.key, value: value)
        updatingSettings[setting.key] = setting.applyKind
        defer { updatingSettings[setting.key] = nil }
        do {
            let resp = try await client.updateRemoteSetting(key: setting.key,
                                                            value: value.jsonValue)
            let mode = resp.apply ?? setting.applyKind
            switch mode {
            case "restart":
                showToast("「\(setting.label)」已生效（全重启）")
            case "none":
                showToast("「\(setting.label)」已保存")
            default:
                showToast("「\(setting.label)」已生效（热重载）")
            }
            // 本项已完成，先摘掉提交中标记，静默拉取才能对齐服务端规范值
            updatingSettings[setting.key] = nil
            if let fresh = try? await client.remoteSettings() {
                adoptRemoteSettings(fresh)
            }
        } catch {
            setLocalSettingValue(key: setting.key, value: previous)
            showToast(error.localizedDescription, isError: true)
        }
    }

    private func setLocalSettingValue(key: String, value: SettingValue) {
        if let idx = remoteSettings.firstIndex(where: { $0.key == key }) {
            remoteSettings[idx].value = value
        }
    }
}
