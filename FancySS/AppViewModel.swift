import Foundation

@MainActor
final class AppViewModel: ObservableObject {
    @Published var status: StatusResponse?
    @Published var nodes: [Node] = []
    @Published var shunt: ShuntResponse?
    @Published var dns: DNSResponse?
    @Published var logLines: [String] = []
    @Published var traffic: TrafficResponse?

    @Published var isLoading = false
    @Published var busyMessage: String?
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var toastIsError = false

    private var toastTask: Task<Void, Never>?

    /// 本地测速结果缓存：切 Tab / 刷新节点列表时保留，不被接口旧值覆盖
    private var latencyCache: [String: Int] = [:]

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
    }

    func refreshShunt(using client: APIClient) async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let sh = client.shunt()
            async let n = client.nodes()
            shunt = try await sh
            nodes = mergeLatency(try await n)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        dns = try? await client.dns()
        // 旧接口没有 summary 时，状态条流量总计靠 /api/traffic 兜底
        traffic = try? await client.traffic()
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

    // MARK: - 分流控制

    func shuntSetTarget(rule: ShuntRule, nodeID: String, nodeName: String, using client: APIClient) async {
        busyMessage = "正在修改规则…"
        defer { busyMessage = nil }
        do {
            try await client.shuntSetTarget(ruleID: rule.id, nodeID: nodeID)
            await refreshShunt(using: client)
            showToast("「\(rule.name)」→ \(nodeName)")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshShunt(using: client)
        }
    }

    func shuntToggle(rule: ShuntRule, enabled: Bool, using client: APIClient) async {
        // 先本地翻转开关，避免等接口回来开关自己弹回去；失败靠刷新还原
        if var current = shunt, let idx = current.rules.firstIndex(where: { $0.id == rule.id }) {
            current.rules[idx].enabled = enabled
            shunt = current
        }
        do {
            try await client.shuntToggle(ruleID: rule.id, enabled: enabled)
            await refreshShunt(using: client)
            showToast("「\(rule.name)」已\(enabled ? "启用" : "停用")")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshShunt(using: client)
        }
    }

    // MARK: - 分流规则 CRUD（v1.1.0）

    /// 新增规则。成功返回 nil；失败返回错误原文（编辑页弹框且不关闭），同时 toast。
    func shuntAddRule(_ draft: ShuntRuleDraft, using client: APIClient) async -> String? {
        busyMessage = "正在添加规则…"
        defer { busyMessage = nil }
        do {
            try await client.shuntAddRule(draft)
            await refreshShunt(using: client)
            showToast("已添加规则「\(draft.name)」")
            return nil
        } catch {
            showToast(error.localizedDescription, isError: true)
            return error.localizedDescription
        }
    }

    /// 修改规则。成功返回 nil；失败返回错误原文（编辑页弹框且不关闭），同时 toast。
    func shuntUpdateRule(rule: ShuntRule, draft: ShuntRuleDraft, using client: APIClient) async -> String? {
        busyMessage = "正在保存规则…"
        defer { busyMessage = nil }
        do {
            try await client.shuntUpdateRule(ruleID: rule.id, draft: draft)
            await refreshShunt(using: client)
            showToast("已保存「\(draft.name)」")
            return nil
        } catch {
            showToast(error.localizedDescription, isError: true)
            return error.localizedDescription
        }
    }

    func shuntDeleteRule(_ rule: ShuntRule, using client: APIClient) async {
        busyMessage = "正在删除规则…"
        defer { busyMessage = nil }
        do {
            try await client.shuntDeleteRule(ruleID: rule.id)
            await refreshShunt(using: client)
            showToast("已删除「\(rule.name)」")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshShunt(using: client)
        }
    }

    func shuntCopyRule(_ rule: ShuntRule, using client: APIClient) async {
        busyMessage = "正在复制规则…"
        defer { busyMessage = nil }
        do {
            try await client.shuntCopyRule(ruleID: rule.id)
            await refreshShunt(using: client)
            showToast("已复制「\(rule.name)」")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshShunt(using: client)
        }
    }

    /// 拖动排序松手后调用：先本地按新顺序显示，再调接口；失败刷新还原。
    func shuntReorderRules(_ reordered: [ShuntRule], using client: APIClient) async {
        guard !reordered.isEmpty else { return }
        if var current = shunt {
            current.rules = reordered
            shunt = current
        }
        let scope = reordered.first?.scope ?? "remaining"
        do {
            try await client.shuntReorderRules(scope: scope, ruleIDs: reordered.map(\.id))
            await refreshShunt(using: client)
            showToast("顺序已保存")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshShunt(using: client)
        }
    }

    func shuntSetFallback(nodeID: String, nodeName: String, using client: APIClient) async {
        busyMessage = "正在修改兜底节点…"
        defer { busyMessage = nil }
        do {
            try await client.shuntSetFallback(nodeID: nodeID)
            await refreshShunt(using: client)
            await refreshHome(using: client)
            showToast("兜底节点 → \(nodeName)")
        } catch {
            showToast(error.localizedDescription, isError: true)
            await refreshShunt(using: client)
        }
    }
}
