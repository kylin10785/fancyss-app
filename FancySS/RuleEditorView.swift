import SwiftUI

/// 规则新建 / 编辑页。保存 = 加入待保存草稿（回分流页点「保存并应用」才生效）；
/// 校验失败时弹提示，页面不关闭。
struct RuleEditorView: View {
    /// nil = 新建
    let rule: ShuntRule?
    let presets: [ShuntPreset]
    let options: [TargetOption]
    /// 返回 nil 表示成功；返回字符串为错误原文
    let onSave: (ShuntRuleDraft) async -> String?

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var matchType: String
    @State private var presetID: String
    @State private var domainsText: String
    @State private var ipsText: String
    @State private var selectedProtocols: Set<String>
    @State private var network: String
    @State private var port: String
    @State private var targetID: String
    @State private var isSaving = false
    @State private var errorMessage: String?
    /// 展开的预设分组（默认只展开选中项所在组）
    @State private var expandedGroups: Set<String>

    private let knownProtocols = ["http", "tls", "bittorrent"]

    init(rule: ShuntRule?, presets: [ShuntPreset], options: [TargetOption],
         onSave: @escaping (ShuntRuleDraft) async -> String?) {
        self.rule = rule
        self.presets = presets
        self.options = options
        self.onSave = onSave
        _name = State(initialValue: rule?.name ?? "")
        _matchType = State(initialValue: rule?.matchType ?? (presets.isEmpty ? "custom" : "preset"))
        _presetID = State(initialValue: rule?.presetID ?? presets.first?.id ?? "")
        _domainsText = State(initialValue: (rule?.customDomains ?? []).joined(separator: "\n"))
        _ipsText = State(initialValue: (rule?.customIPs ?? []).joined(separator: "\n"))
        _selectedProtocols = State(initialValue: Set(rule?.protocols ?? []))
        _network = State(initialValue: rule?.network ?? "tcp,udp")
        _port = State(initialValue: rule?.port ?? "")
        let defaultTarget = options.contains { $0.id == "main" }
            ? "main"
            : (options.first?.id ?? "direct")
        _targetID = State(initialValue: rule?.target.id ?? defaultTarget)
        let initialPresetID = rule?.presetID ?? presets.first?.id ?? ""
        _expandedGroups = State(initialValue: [Self.presetCategory(for: initialPresetID)])
    }

    // MARK: - 预设分组（接口无类别字段，按 id 归类，名称关键词兜底）

    private static let categoryOrder = [
        "AI", "流媒体", "社交通讯", "游戏", "开发与服务", "金融支付", "国内直连", "扩展规则", "其他",
    ]

    private static func presetCategory(for id: String) -> String {
        switch id {
        case "ai", "openai", "claude", "gemini":
            return "AI"
        case "media", "youtube", "netflix", "disney", "max", "primevideo",
             "appletv", "spotify", "tiktok", "bilibili", "bahamut":
            return "流媒体"
        case "telegram", "twitter", "discord", "social-media":
            return "社交通讯"
        case "games", "pubg":
            return "游戏"
        case "github", "google", "apple", "microsoft", "cloudflare",
             "scholar", "trackerslist", "networktest", "connectivity-check":
            return "开发与服务"
        case "bybit", "cryptocurrency", "paypal":
            return "金融支付"
        case "google-cn", "apple-cn", "microsoft-cn", "games-cn", "chnlist":
            return "国内直连"
        case "proxy", "gfw":
            return "扩展规则"
        default:
            let lower = id.lowercased()
            if lower.hasSuffix("-cn") || lower.contains("china") { return "国内直连" }
            if lower.contains("game") { return "游戏" }
            if lower.contains("media") || lower.contains("video") { return "流媒体" }
            return "其他"
        }
    }

    private var presetGroups: [(category: String, items: [ShuntPreset])] {
        var grouped: [String: [ShuntPreset]] = [:]
        for preset in presets {
            grouped[Self.presetCategory(for: preset.id), default: []].append(preset)
        }
        return Self.categoryOrder.compactMap { category in
            guard let items = grouped[category], !items.isEmpty else { return nil }
            return (category: category, items: items)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                nameSection
                matchTypeSection
                if matchType == "preset" {
                    presetSection
                } else {
                    customSection
                }
                protocolSection
                networkSection
                targetSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .disabled(isSaving)
            .navigationTitle(rule == nil ? "添加规则" : "编辑规则")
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
                        Button("加入待保存") {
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

    // MARK: - 分区

    private var nameSection: some View {
        Section {
            TextField("例如：流媒体", text: $name)
                .autocorrectionDisabled()
        } header: {
            Text("规则名称")
        } footer: {
            Text("保存后先进入待保存草稿，回到分流页点「保存并应用」才生效。")
        }
    }

    private var matchTypeSection: some View {
        Section("匹配方式") {
            Picker("匹配方式", selection: $matchType) {
                Text("预设").tag("preset")
                Text("自定义").tag("custom")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var presetSection: some View {
        Section {
            // 当前规则的预设不在接口列表里时，补一行免得保存时丢掉
            if !presetID.isEmpty, !presets.contains(where: { $0.id == presetID }) {
                presetRow(
                    id: presetID,
                    label: rule?.presetLabel ?? presetID,
                    detail: "当前规则的预设（接口预设列表里没有）",
                    site: rule?.presetSite ?? [],
                    ip: rule?.presetIP ?? []
                )
            }
            ForEach(presetGroups, id: \.category) { group in
                DisclosureGroup(isExpanded: groupBinding(group.category)) {
                    ForEach(group.items) { preset in
                        presetRow(id: preset.id, label: preset.label,
                                  detail: preset.detail,
                                  site: preset.site, ip: preset.ip)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(group.category)
                            .font(.body.weight(.semibold))
                        Text("\(group.items.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let selected = group.items.first(where: { $0.id == presetID }) {
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Color.fancyAccent)
                                .font(.caption)
                            Text(selected.label)
                                .font(.caption)
                                .foregroundStyle(Color.fancyAccent)
                                .lineLimit(1)
                        }
                    }
                }
            }
            if presets.isEmpty && presetID.isEmpty {
                Text("接口未返回预设列表，可以切到「自定义」填写域名/IP")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("选择预设")
        }
    }

    private func groupBinding(_ category: String) -> Binding<Bool> {
        Binding(
            get: { expandedGroups.contains(category) },
            set: { expanded in
                if expanded {
                    expandedGroups.insert(category)
                } else {
                    expandedGroups.remove(category)
                }
            }
        )
    }

    private func presetRow(id: String, label: String, detail: String,
                           site: [String], ip: [String]) -> some View {
        Button {
            presetID = id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: id == presetID ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(id == presetID ? Color.fancyAccent : Color.gray)
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !site.isEmpty {
                        Text("站点：\(tagSummary(site))")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    if !ip.isEmpty {
                        Text("IP：\(tagSummary(ip))")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tagSummary(_ items: [String]) -> String {
        let head = items.prefix(6).joined(separator: "、")
        return items.count > 6 ? "\(head) 等 \(items.count) 条" : head
    }

    private var customSection: some View {
        Group {
            Section {
                TextEditor(text: $domainsText)
                    .frame(minHeight: 100)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: {
                Text("自定义域名")
            } footer: {
                Text("每行一条，例如 domain:example.com、geosite:google，也可以直接写域名")
            }
            Section {
                TextEditor(text: $ipsText)
                    .frame(minHeight: 72)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .keyboardType(.numbersAndPunctuation)
            } header: {
                Text("自定义 IP")
            } footer: {
                Text("每行一条，支持 CIDR，例如 1.2.3.0/24、geoip:cn")
            }
        }
    }

    private var protocolSection: some View {
        Section {
            HStack(spacing: 8) {
                ForEach(allProtocols, id: \.self) { proto in
                    protocolChip(proto)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        } header: {
            Text("协议")
        } footer: {
            Text("不选表示不限协议")
        }
    }

    private var allProtocols: [String] {
        knownProtocols + selectedProtocols
            .filter { !knownProtocols.contains($0) }
            .sorted()
    }

    private func protocolChip(_ proto: String) -> some View {
        let selected = selectedProtocols.contains(proto)
        return Button {
            if selected {
                selectedProtocols.remove(proto)
            } else {
                selectedProtocols.insert(proto)
            }
        } label: {
            HStack(spacing: 4) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption2.bold())
                }
                Text(proto)
                    .font(.subheadline)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(selected ? Color.black : Color.primary)
            .background(selected ? Color.fancyAccent : Color.gray.opacity(0.25),
                        in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var networkSection: some View {
        Section {
            Picker("网络", selection: $network) {
                Text("TCP").tag("tcp")
                Text("UDP").tag("udp")
                Text("TCP+UDP").tag("tcp,udp")
            }
            .pickerStyle(.segmented)
            HStack {
                Text("端口")
                Spacer()
                TextField("留空 = 全部端口", text: $port)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        } header: {
            Text("网络 / 端口")
        } footer: {
            Text("端口支持单端口、范围和逗号分隔，例如 443、1000-2000、80,443")
        }
    }

    private var targetSection: some View {
        Section("出站") {
            // 当前出站不在选项里（例如已删节点、未知设备组）时补一行
            if !options.contains(where: { $0.id == targetID }) {
                targetRow(TargetOption(id: targetID,
                                       name: rule?.target.displayName ?? targetID,
                                       latencyMs: rule?.target.latencyMs))
            }
            ForEach(options) { option in
                targetRow(option)
            }
        }
    }

    private func targetRow(_ option: TargetOption) -> some View {
        Button {
            targetID = option.id
        } label: {
            HStack(spacing: 10) {
                Image(systemName: option.id == targetID ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(option.id == targetID ? Color.fancyAccent : Color.gray)
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.name)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = option.detail {
                        Text(detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let latencyMs = option.latencyMs {
                    Text("\(latencyMs) ms")
                        .font(.subheadline)
                        .foregroundStyle(latencyColor(latencyMs))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 保存

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            errorMessage = "规则名称不能为空"
            return
        }
        let domains = Self.splitList(domainsText)
        let ips = Self.splitList(ipsText)
        if matchType == "preset" && presetID.isEmpty {
            errorMessage = "请选择一个预设，或切到「自定义」填写域名/IP"
            return
        }
        if matchType == "custom" && domains.isEmpty && ips.isEmpty {
            errorMessage = "自定义域名和 IP 至少填一项"
            return
        }
        let trimmedPort = port.trimmingCharacters(in: .whitespaces)
        if !trimmedPort.isEmpty,
           trimmedPort.range(of: "^[0-9,\\-]+$", options: .regularExpression) == nil {
            errorMessage = "端口格式不对：只能是数字、逗号和连字符，例如 443 或 1000-2000"
            return
        }
        if targetID.isEmpty {
            errorMessage = "请选择出站"
            return
        }

        let orderedProtocols = knownProtocols.filter { selectedProtocols.contains($0) }
            + selectedProtocols.filter { !knownProtocols.contains($0) }.sorted()
        let selectedPreset = presets.first { $0.id == presetID }
        let draft = ShuntRuleDraft(
            name: trimmedName,
            matchType: matchType,
            presetID: matchType == "preset" ? presetID : nil,
            customDomains: domains,
            customIPs: ips,
            protocols: orderedProtocols,
            network: network,
            port: trimmedPort,
            targetID: targetID,
            scope: nil,
            presetLabel: matchType == "preset"
                ? (selectedPreset?.label ?? rule?.presetLabel) : nil,
            presetSite: selectedPreset?.site ?? rule?.presetSite ?? [],
            presetIP: selectedPreset?.ip ?? rule?.presetIP ?? []
        )

        isSaving = true
        let failure = await onSave(draft)
        isSaving = false
        if let failure {
            errorMessage = failure
        } else {
            dismiss()
        }
    }

    /// 多行文本 → 列表（兼容逗号/分号分隔的粘贴）
    private static func splitList(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "\n\r,;，； \t"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
