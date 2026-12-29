import SwiftUI
import UIKit

// MARK: - 分享链接本地解析预览
//
// 接口只有 POST /api/nodes/add {links:"多行"}，没有解析预览接口，
// 预览在本地做：认协议头 + 提取备注名（#fragment / vmess 的 ps），
// 真正能不能导入以接口返回为准。

struct ParsedLink: Identifiable {
    let link: String
    let scheme: String
    let name: String
    var id: String { link }

    var schemeLabel: String {
        switch scheme {
        case "ss": return "Shadowsocks"
        case "ssr": return "ShadowsocksR"
        case "vmess": return "VMess"
        case "vless": return "VLESS"
        case "trojan": return "Trojan"
        case "hysteria", "hysteria2", "hy2": return "Hysteria2"
        case "tuic": return "TUIC"
        case "socks", "socks5": return "SOCKS"
        case "http", "https": return "HTTP"
        case "wireguard", "wg": return "WireGuard"
        default: return scheme.isEmpty ? "未知协议" : scheme
        }
    }

    static func parseAll(_ text: String) -> [ParsedLink] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map(parse)
    }

    static func parse(_ link: String) -> ParsedLink {
        let scheme: String
        if let range = link.range(of: "://") {
            scheme = String(link[..<range.lowerBound]).lowercased()
        } else {
            scheme = ""
        }
        var name = ""
        if let hashRange = link.range(of: "#", options: .backwards) {
            let fragment = String(link[hashRange.upperBound...])
            name = fragment.removingPercentEncoding ?? fragment
        }
        if name.isEmpty && scheme == "vmess" {
            name = vmessName(link) ?? ""
        }
        if name.isEmpty {
            name = hostPart(link) ?? "未命名节点"
        }
        return ParsedLink(link: link, scheme: scheme, name: name)
    }

    /// vmess://<base64 JSON>，备注在 ps 字段
    private static func vmessName(_ link: String) -> String? {
        var payload = String(link.dropFirst("vmess://".count))
        if let hashRange = payload.range(of: "#") {
            payload = String(payload[..<hashRange.lowerBound])
        }
        guard let data = base64Decode(payload),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ps = obj["ps"] as? String, !ps.isEmpty else { return nil }
        return ps
    }

    private static func base64Decode(_ text: String) -> Data? {
        var normalized = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let remainder = normalized.count % 4
        if remainder > 0 {
            normalized += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: normalized)
    }

    /// 兜底展示 host:port（去掉 userinfo 和路径）
    private static func hostPart(_ link: String) -> String? {
        guard let range = link.range(of: "://") else { return nil }
        var rest = String(link[range.upperBound...])
        if let atRange = rest.range(of: "@", options: .backwards) {
            rest = String(rest[atRange.upperBound...])
        }
        for separator in ["/", "?", "#"] {
            if let sepRange = rest.range(of: separator) {
                rest = String(rest[..<sepRange.lowerBound])
            }
        }
        return rest.isEmpty ? nil : rest
    }
}

// MARK: - 添加节点

struct AddNodeView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var isSubmitting = false
    @State private var progressText: String?
    @State private var errorMessage: String?

    private var parsed: [ParsedLink] { ParsedLink.parseAll(text) }
    private var validCount: Int { parsed.filter { !$0.scheme.isEmpty }.count }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 120)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        if let pasted = UIPasteboard.general.string {
                            text = pasted
                        }
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("分享链接")
                } footer: {
                    Text("支持 ss / vmess / vless / trojan / hysteria2 等分享链接，一行一条，可一次粘贴多条整批导入。")
                }

                if !parsed.isEmpty {
                    Section("解析预览（\(validCount) 条可导入）") {
                        ForEach(parsed) { item in
                            HStack(spacing: 10) {
                                Image(systemName: item.scheme.isEmpty
                                      ? "exclamationmark.triangle.fill"
                                      : "checkmark.circle.fill")
                                    .foregroundStyle(item.scheme.isEmpty
                                                     ? Color.orange : Color.fancyAccent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.name)
                                        .font(.subheadline)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(item.scheme.isEmpty
                                         ? "认不出协议，导入时后端会报错并指明第几行"
                                         : item.schemeLabel)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }

                if let progressText {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(progressText).font(.footnote)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("添加节点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isSubmitting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("导入") {
                            Task { await submit() }
                        }
                        .fontWeight(.semibold)
                        .disabled(parsed.isEmpty)
                    }
                }
            }
            .alert(
                "导入结果",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .tint(.fancyAccent)
    }

    /// 全部行一次 POST /api/nodes/add {links}；失败时后端 400 指明第几行，
    /// 错误原文直接弹给用户改
    private func submit() async {
        let links = parsed.map(\.link).joined(separator: "\n")
        guard !links.isEmpty else { return }
        isSubmitting = true
        progressText = "正在导入 \(parsed.count) 条链接…"
        defer {
            isSubmitting = false
            progressText = nil
        }
        do {
            let resp = try await settings.client.addNodes(links: links)
            await vm.refreshNodes(using: settings.client)
            vm.showToast(resp.addedCount == 1
                         ? "节点已添加"
                         : "已添加 \(resp.addedCount) 个节点")
            dismiss()
        } catch {
            await vm.refreshNodes(using: settings.client)
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - 订阅管理

struct SubscriptionsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var isLoading = false
    @State private var loadError: String?
    @State private var editing: Subscription?
    @State private var adding = false
    @State private var toDelete: Subscription?
    @State private var deleteConflict: DeleteConflictState?

    private struct DeleteConflictState: Identifiable {
        let sub: Subscription
        let conflict: ReferenceConflict
        var id: String { sub.id }
    }
    /// 正在更新的订阅 id（"all" 表示更新全部）
    @State private var updatingIDs: Set<String> = []

    var body: some View {
        List {
            if let loadError {
                ErrorBanner(message: loadError)
                    .cardRow()
                Button("重试") {
                    Task { await load() }
                }
                .cardRow()
            }
            if isLoading && vm.subscriptions.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载订阅…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
                .cardRow()
            }
            if !isLoading && loadError == nil && vm.subscriptions.isEmpty {
                Text("暂无订阅，点右上角 + 添加")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 32)
                    .cardRow()
            }
            ForEach(vm.subscriptions) { sub in
                subscriptionRow(sub)
                    .cardRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            toDelete = sub
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        Button {
                            editing = sub
                        } label: {
                            Label("编辑", systemImage: "pencil")
                        }
                        .tint(.fancyAccent)
                    }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.fancyBackground.ignoresSafeArea())
        .navigationTitle("订阅管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await update(id: nil) }
                } label: {
                    if updatingIDs.contains("all") {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("更新全部", systemImage: "arrow.down.circle")
                            .font(.subheadline)
                    }
                }
                .disabled(!updatingIDs.isEmpty || vm.subscriptions.isEmpty)
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("添加订阅")
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $editing) { sub in
            SubscriptionEditorView(settings: settings, vm: vm, subscription: sub)
        }
        .sheet(isPresented: $adding) {
            SubscriptionEditorView(settings: settings, vm: vm, subscription: nil)
        }
        .confirmationDialog(
            "删除这个订阅？",
            isPresented: Binding(
                get: { toDelete != nil },
                set: { if !$0 { toDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let sub = toDelete {
                Button("删除订阅和它的节点", role: .destructive) {
                    toDelete = nil
                    Task { await delete(sub, removeNodes: true, force: false) }
                }
                Button("只删订阅，保留节点") {
                    toDelete = nil
                    Task { await delete(sub, removeNodes: false, force: false) }
                }
            }
            Button("取消", role: .cancel) { toDelete = nil }
        } message: {
            Text("「删除订阅和它的节点」会连同该订阅导入的节点一起删；节点仍被分流/虚拟组引用时会先提示确认。")
        }
        .confirmationDialog(
            "订阅节点仍被引用",
            isPresented: Binding(
                get: { deleteConflict != nil },
                set: { if !$0 { deleteConflict = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let state = deleteConflict {
                Button("强制删除「\(state.sub.name)」", role: .destructive) {
                    deleteConflict = nil
                    Task { await delete(state.sub, removeNodes: true, force: true) }
                }
            }
            Button("取消", role: .cancel) { deleteConflict = nil }
        } message: {
            Text(conflictMessage)
        }
    }

    private var conflictMessage: String {
        guard let state = deleteConflict else { return "" }
        var lines: [String] = []
        if let message = state.conflict.message, !message.isEmpty {
            lines.append(message)
        }
        if !state.conflict.references.isEmpty {
            lines.append("引用位置：\n"
                + state.conflict.references.map { "· \($0.label)" }
                    .joined(separator: "\n"))
        }
        lines.append("强制删除后，引用它的规则/虚拟组将回退主节点。")
        return lines.joined(separator: "\n\n")
    }

    private func subscriptionRow(_ sub: Subscription) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sub.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(sub.urlMasked ?? sub.url)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { sub.enabled },
                    set: { newValue in
                        Task { await toggleEnabled(sub, enabled: newValue) }
                    }
                ))
                .labelsHidden()
                .tint(.fancyAccent)
                .disabled(updatingIDs.contains(sub.id))
            }
            FlowLayout(spacing: 8, lineSpacing: 6) {
                if let count = sub.nodeCount {
                    TagPill(text: "\(count) 个节点", color: .gray)
                }
                if let updated = formatTimestamp(sub.updatedAt) {
                    TagPill(text: "更新于 \(updated)", color: .gray)
                }
                if !sub.exclude.isEmpty {
                    TagPill(text: "已设排除规则", color: .orange)
                }
                if let lastError = sub.lastError {
                    TagPill(text: "上次更新失败：\(lastError)", color: .red)
                }
                if !sub.enabled {
                    TagPill(text: "已停用", color: .orange)
                }
            }
            HStack(spacing: 12) {
                Button {
                    Task { await update(id: sub.id) }
                } label: {
                    if updatingIDs.contains(sub.id) {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("更新中…")
                        }
                        .font(.subheadline)
                    } else {
                        Label("更新", systemImage: "arrow.down.circle")
                            .font(.subheadline)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fancyAccent)
                .disabled(!updatingIDs.isEmpty)
                Button {
                    editing = sub
                } label: {
                    Label("编辑", systemImage: "pencil")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 14)
        .opacity(sub.enabled ? 1 : 0.6)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await vm.loadSubscriptions(using: settings.client)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func toggleEnabled(_ sub: Subscription, enabled: Bool) async {
        var updated = sub
        updated.enabled = enabled
        // 先本地乐观更新，失败回滚并提示
        if let idx = vm.subscriptions.firstIndex(where: { $0.id == sub.id }) {
            vm.subscriptions[idx].enabled = enabled
        }
        do {
            _ = try await settings.client.saveSubscription(updated)
            vm.showToast(enabled ? "订阅已启用" : "订阅已停用")
            await load()
        } catch {
            if let idx = vm.subscriptions.firstIndex(where: { $0.id == sub.id }) {
                vm.subscriptions[idx].enabled = sub.enabled
            }
            vm.showToast(error.localizedDescription, isError: true)
        }
    }

    private func update(id: String?) async {
        let key = id ?? "all"
        guard updatingIDs.isEmpty else { return }
        updatingIDs.insert(key)
        defer { updatingIDs.remove(key) }
        do {
            let resp = try await settings.client.updateSubscription(id: id)
            if let subs = resp.subscriptions {
                vm.subscriptions = subs
            }
            await load()
            await vm.refreshNodes(using: settings.client)
            vm.showToast(id == nil ? "全部订阅已更新" : "订阅已更新")
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
        }
    }

    private func delete(_ sub: Subscription, removeNodes: Bool, force: Bool) async {
        do {
            if let conflict = try await settings.client.deleteSubscription(
                id: sub.id, removeNodes: removeNodes, force: force) {
                deleteConflict = DeleteConflictState(sub: sub, conflict: conflict)
                return
            }
            vm.subscriptions.removeAll { $0.id == sub.id }
            await load()
            await vm.refreshNodes(using: settings.client)
            vm.showToast(removeNodes ? "订阅和节点已删除" : "订阅已删除，节点已保留")
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - 订阅新建 / 编辑

struct SubscriptionEditorView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    /// nil = 新建
    let subscription: Subscription?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var url: String
    @State private var enabled: Bool
    @State private var excludeText: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(settings: SettingsStore, vm: AppViewModel, subscription: Subscription?) {
        _settings = ObservedObject(wrappedValue: settings)
        _vm = ObservedObject(wrappedValue: vm)
        self.subscription = subscription
        _name = State(initialValue: subscription?.name ?? "")
        _url = State(initialValue: subscription?.url ?? "")
        _enabled = State(initialValue: subscription?.enabled ?? true)
        _excludeText = State(initialValue: subscription?.exclude ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：机场订阅", text: $name)
                        .autocorrectionDisabled()
                }
                Section {
                    TextField("https://…", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                    Button {
                        if let pasted = UIPasteboard.general.string {
                            url = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("订阅地址")
                }
                Section {
                    Toggle("启用", isOn: $enabled)
                        .tint(.fancyAccent)
                }
                Section {
                    TextEditor(text: $excludeText)
                        .frame(minHeight: 80)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } header: {
                    Text("排除规则")
                } footer: {
                    Text("节点名匹配此规则时不导入，例如：过期|剩余流量|官网。原样保存到路由器，留空表示不排除。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .disabled(isSaving)
            .navigationTitle(subscription == nil ? "添加订阅" : "编辑订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("保存") {
                            Task { await save() }
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .alert(
                "无法保存",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .tint(.fancyAccent)
    }

    private func save() async {
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedURL.isEmpty {
            errorMessage = "订阅地址不能为空"
            return
        }
        let sub = Subscription(
            id: subscription?.id ?? "local-\(UUID().uuidString)",
            name: name.trimmingCharacters(in: .whitespaces).isEmpty
                ? "未命名订阅" : name.trimmingCharacters(in: .whitespaces),
            url: trimmedURL,
            urlMasked: subscription?.urlMasked,
            enabled: enabled,
            exclude: excludeText.trimmingCharacters(in: .whitespacesAndNewlines),
            include: subscription?.include ?? "",
            nodeCount: subscription?.nodeCount,
            updatedAt: subscription?.updatedAt,
            lastError: subscription?.lastError)
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await settings.client.saveSubscription(sub)
            try? await vm.loadSubscriptions(using: settings.client)
            vm.showToast("订阅已保存")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
