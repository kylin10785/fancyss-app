import SwiftUI

/// 分流页：仿 fancyss 3.7.0 高级分流页
/// 顶部状态条 → 设备分流组 → 剩余主机（gate + 规则列表）→ 兜底 → DNS。
/// 整页用 List：规则行左滑删除/复制、编辑模式拖动排序、下拉刷新。
struct ShuntView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var editMode: EditMode = .inactive
    @State private var editingRule: ShuntRule?
    @State private var addingRule = false
    @State private var ruleToDelete: ShuntRule?
    @State private var showFallbackPicker = false

    private var rules: [ShuntRule] { vm.shunt?.rules ?? [] }

    var body: some View {
        NavigationStack {
            List {
                if let error = vm.errorMessage {
                    ErrorBanner(message: error)
                        .cardRow()
                }
                statusSection
                deviceGroupsSection
                remainingSection
                fallbackSection
                dnsSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .environment(\.editMode, $editMode)
            .navigationTitle("分流")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode.isEditing ? "完成" : "排序") {
                        withAnimation {
                            editMode = editMode.isEditing ? .inactive : .active
                        }
                    }
                    .disabled(rules.count < 2)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        addingRule = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(vm.busyMessage != nil || vm.shunt == nil)
                    .accessibilityLabel("添加规则")
                    Button {
                        Task { await vm.refreshShunt(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新")
                }
            }
            .refreshable { await vm.refreshShunt(using: settings.client) }
            .task { await vm.refreshShunt(using: settings.client) }
            .sheet(item: $editingRule) { rule in
                RuleEditorView(
                    rule: rule,
                    presets: vm.shunt?.presets ?? [],
                    options: targetOptions()
                ) { draft in
                    await vm.shuntUpdateRule(rule: rule, draft: draft, using: settings.client)
                }
            }
            .sheet(isPresented: $addingRule) {
                RuleEditorView(
                    rule: nil,
                    presets: vm.shunt?.presets ?? [],
                    options: targetOptions()
                ) { draft in
                    await vm.shuntAddRule(draft, using: settings.client)
                }
            }
            .sheet(isPresented: $showFallbackPicker) {
                NodePickerView(
                    title: "兜底节点",
                    options: targetOptions(),
                    currentID: vm.shunt?.fallback?.id
                ) { nodeID, nodeName in
                    showFallbackPicker = false
                    Task {
                        await vm.shuntSetFallback(nodeID: nodeID,
                                                  nodeName: nodeName, using: settings.client)
                    }
                }
            }
            .confirmationDialog(
                "删除这条规则？",
                isPresented: Binding(
                    get: { ruleToDelete != nil },
                    set: { if !$0 { ruleToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let rule = ruleToDelete {
                    Button("删除「\(rule.name)」", role: .destructive) {
                        ruleToDelete = nil
                        Task { await vm.shuntDeleteRule(rule, using: settings.client) }
                    }
                }
                Button("取消", role: .cancel) { ruleToDelete = nil }
            } message: {
                Text("删除后不可恢复，命中的流量会走后面的规则或兜底")
            }
        }
    }

    // MARK: - 出站选项（直连 / 主节点 / 设备组 / 节点）

    private func targetOptions() -> [TargetOption] {
        var options: [TargetOption] = [
            TargetOption(id: "direct", name: "直连"),
            TargetOption(id: "main", name: "主节点"),
        ]
        for group in vm.shunt?.deviceGroups ?? [] {
            options.append(TargetOption(id: "group:\(group.id)",
                                        name: "\(group.name)（设备组）"))
        }
        options += vm.nodes.map {
            TargetOption(id: $0.id, name: $0.name, latencyMs: $0.latencyMs)
        }
        var seen = Set<String>()
        return options.filter { seen.insert($0.id).inserted }
    }

    // MARK: - 顶部状态条

    @ViewBuilder
    private var statusSection: some View {
        Section {
            HStack(spacing: 12) {
                statBlock(
                    title: "流量总计",
                    value: formatBytes(totalTrafficValue),
                    sub: trafficSubText
                )
                statBlock(
                    title: "Xray 内存",
                    value: xrayMemoryText,
                    sub: nil
                )
                statBlock(
                    title: "IPv6 代理",
                    value: ipv6Text,
                    sub: nil,
                    valueColor: vm.shunt?.summary?.ipv6Proxy == true ? .fancyAccent : .secondary
                )
            }
            .padding(14)
            .glassCard(cornerRadius: 14)
            .cardRow()
        }
    }

    private var totalTrafficValue: Int64? {
        if let value = vm.shunt?.summary?.totalTrafficValue { return value }
        // 旧接口没有 summary 时用 /api/traffic 兜底
        guard vm.traffic?.upBytes != nil || vm.traffic?.downBytes != nil else { return nil }
        return (vm.traffic?.upBytes ?? 0) + (vm.traffic?.downBytes ?? 0)
    }

    private var trafficSubText: String? {
        guard let summary = vm.shunt?.summary,
              summary.totalUplink != nil || summary.totalDownlink != nil else { return nil }
        return "↑\(formatBytes(summary.totalUplink)) ↓\(formatBytes(summary.totalDownlink))"
    }

    private var xrayMemoryText: String {
        if let text = vm.shunt?.summary?.xrayMemoryText, !text.isEmpty { return text }
        return formatBytes(vm.shunt?.summary?.xrayMemoryBytes)
    }

    private var ipv6Text: String {
        guard let summary = vm.shunt?.summary else { return "—" }
        return summary.ipv6Proxy ? "已就绪" : "未开"
    }

    private func statBlock(title: String, value: String, sub: String?,
                           valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.bold())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let sub {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 设备分流组

    @ViewBuilder
    private var deviceGroupsSection: some View {
        if let groups = vm.shunt?.deviceGroups, !groups.isEmpty {
            Section {
                ForEach(groups) { group in
                    deviceGroupCard(group)
                        .cardRow()
                }
            } header: {
                sectionHeader("设备分流组")
            }
        }
    }

    private func deviceGroupCard(_ group: DeviceGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .foregroundStyle(Color.fancyAccent)
                Text(group.name)
                    .font(.headline)
                    .lineLimit(1)
                if !group.matchLabel.isEmpty {
                    pill(group.matchLabel, color: .fancyAccent)
                }
                Spacer()
                if !group.enabled {
                    pill("已停用", color: .orange)
                }
            }
            HStack(spacing: 8) {
                Text("\(group.memberCount) 台设备")
                if !group.modeLabel.isEmpty {
                    Text("·")
                    Text(group.modeLabel)
                }
                if let target = group.defaultTarget {
                    Text("·")
                    Text("默认 → \(target.displayName)")
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            ForEach(group.members) { member in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(member.displayName)
                            .font(.subheadline)
                            .lineLimit(1)
                        if !member.detailText.isEmpty {
                            Text(member.detailText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if !member.matchMode.isEmpty {
                        pill(member.matchMode, color: .gray)
                    }
                    if !member.ipv6Mode.isEmpty {
                        pill(member.ipv6Mode, color: .gray)
                    }
                }
                .opacity(member.enabled ? 1 : 0.5)
            }

            if !group.rules.isEmpty {
                Divider()
                ForEach(Array(group.rules.enumerated()), id: \.element.id) { index, rule in
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(Color.fancyAccent)
                            .frame(width: 20, height: 20)
                            .background(Color.fancyAccent.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(rule.name)
                                .font(.subheadline)
                                .lineLimit(1)
                            Text("\(rule.matchSummary) → \(rule.target.displayName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        targetStats(rule.target)
                        if !rule.enabled {
                            Image(systemName: "pause.circle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    .opacity(rule.enabled ? 1 : 0.55)
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 14)
        .opacity(group.enabled ? 1 : 0.6)
    }

    // MARK: - 剩余主机 + 规则列表

    @ViewBuilder
    private var remainingSection: some View {
        Section {
            remainingHeaderCard
                .cardRow()

            if rules.isEmpty {
                if !vm.isLoading {
                    Text("暂无规则，点下方「添加规则」新建一条")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                        .cardRow()
                }
            } else {
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    ruleRow(index: index, rule: rule)
                        .cardRow()
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                ruleToDelete = rule
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                guard vm.busyMessage == nil else { return }
                                Task { await vm.shuntCopyRule(rule, using: settings.client) }
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            .tint(.fancyAccent)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                guard vm.busyMessage == nil else { return }
                                Task {
                                    await vm.shuntToggle(rule: rule, enabled: !rule.enabled,
                                                         using: settings.client)
                                }
                            } label: {
                                Label(rule.enabled ? "暂停" : "启用",
                                      systemImage: rule.enabled ? "pause.circle" : "play.circle")
                            }
                            .tint(.orange)
                        }
                }
                .onMove { source, destination in
                    var reordered = rules
                    reordered.move(fromOffsets: source, toOffset: destination)
                    Task { await vm.shuntReorderRules(reordered, using: settings.client) }
                }
            }

            Button {
                addingRule = true
            } label: {
                Label("添加规则", systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .glassButton(prominent: true)
            .disabled(vm.busyMessage != nil || vm.shunt == nil)
            .cardRow()
        }
    }

    private var remainingHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("剩余主机")
                    .font(.headline)
                pill("Xray 分流", color: .fancyAccent)
                pill("\(vm.shunt?.remaining?.ruleCount ?? rules.count) 条规则", color: .gray)
                Spacer()
                Text("兜底 \(vm.shunt?.fallback?.displayName ?? "主节点")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if let remaining = vm.shunt?.remaining {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        gateTag(icon: "arrow.triangle.branch", text: remaining.aclModeText)
                        if let gate = remaining.gate {
                            if gate.ingressText != remaining.aclModeText {
                                gateTag(icon: "door.left.hand.open", text: gate.ingressText)
                            }
                            gateTag(icon: "number", text: gate.portsText)
                        }
                    }
                    if let gate = remaining.gate, !gate.customPorts.isEmpty {
                        gateTag(icon: "slider.horizontal.3",
                                text: "自定义端口 \(gate.customPorts)")
                    }
                    if let gate = remaining.gate {
                        HStack(spacing: 16) {
                            checkItem("UDP 代理", checked: gate.udp)
                            checkItem("拦截 UDP 443", checked: gate.quicBlock)
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 14)
    }

    private func gateTag(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func checkItem(_ title: String, checked: Bool) -> some View {
        Label(title, systemImage: checked ? "checkmark.square.fill" : "square")
            .font(.caption)
            .foregroundStyle(checked ? Color.fancyAccent : Color.secondary)
    }

    private func ruleRow(index: Int, rule: ShuntRule) -> some View {
        HStack(spacing: 10) {
            Button {
                editingRule = rule
            } label: {
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.subheadline.bold())
                        .foregroundStyle(Color.fancyAccent)
                        .frame(width: 28, height: 28)
                        .background(Color.fancyAccent.opacity(0.15), in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(rule.name)
                                .font(.body.weight(.semibold))
                                .lineLimit(1)
                            if !rule.enabled {
                                pill("已暂停", color: .orange)
                            }
                        }
                        Text(matchDetailText(rule))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.caption2)
                                .foregroundStyle(Color.fancyAccent)
                            Text(rule.target.displayName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.fancyAccent)
                                .lineLimit(1)
                            targetStats(rule.target)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(editMode.isEditing)

            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { newValue in
                    Task { await vm.shuntToggle(rule: rule, enabled: newValue, using: settings.client) }
                }
            ))
            .labelsHidden()
            .tint(.fancyAccent)
            .disabled(vm.busyMessage != nil || editMode.isEditing)
        }
        .padding(14)
        .glassCard(cornerRadius: 14)
        .opacity(rule.enabled ? 1 : 0.55)
    }

    private func matchDetailText(_ rule: ShuntRule) -> String {
        var parts = [rule.matchSummary, rule.networkLabel]
        if !rule.port.isEmpty { parts.append("端口 \(rule.port)") }
        if !rule.protocols.isEmpty { parts.append(rule.protocols.joined(separator: "/")) }
        return parts.joined(separator: " · ")
    }

    /// 出站上下行流量 + 延迟（接口没给就不显示）
    @ViewBuilder
    private func targetStats(_ target: ShuntTarget) -> some View {
        if target.uplink != nil || target.downlink != nil {
            Text("↑\(formatBytes(target.uplink)) ↓\(formatBytes(target.downlink))")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        if let ms = target.latencyMs {
            Text("\(ms) ms")
                .font(.caption.bold())
                .foregroundStyle(latencyColor(ms))
                .lineLimit(1)
        }
    }

    // MARK: - 兜底

    @ViewBuilder
    private var fallbackSection: some View {
        Section {
            Button {
                showFallbackPicker = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.branch")
                        .foregroundStyle(Color.fancyAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("剩余流量")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(vm.shunt?.fallback?.displayName ?? "—")
                            .font(.body.weight(.semibold))
                            .lineLimit(1)
                    }
                    Spacer()
                    if let fallback = vm.shunt?.fallback {
                        targetStats(fallback)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .glassCard(cornerRadius: 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vm.busyMessage != nil || vm.shunt == nil)
            .cardRow()
        } header: {
            sectionHeader("兜底")
        }
    }

    // MARK: - DNS

    @ViewBuilder
    private var dnsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                if let mode = vm.dns?.mode {
                    dnsRow(label: "模式", values: [mode])
                }
                dnsRow(label: "国内 DNS", values: vm.dns?.chinaDNS ?? [])
                dnsRow(label: "可信 DNS", values: vm.dns?.trustDNS ?? [])
                if vm.dns == nil {
                    Text("DNS 信息暂不可用")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("DNS")
        }
    }

    private func dnsRow(label: String, values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            if values.isEmpty {
                Text("—").font(.subheadline)
            } else {
                ForEach(values, id: \.self) { value in
                    Text(value)
                        .font(.subheadline.monospaced())
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 小组件

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .lineLimit(1)
    }
}

private extension View {
    /// List 里放自绘卡片：去掉系统行背景/分隔线，统一边距
    func cardRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

// MARK: - 出站选择器（兜底用）

struct NodePickerView: View {
    let title: String
    let options: [TargetOption]
    let currentID: String?
    let onPick: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(options) { option in
                    pickRow(option)
                }
                if options.isEmpty {
                    Text("暂无可选出站，先去节点页刷新")
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(.fancyAccent)
    }

    private func pickRow(_ option: TargetOption) -> some View {
        Button {
            onPick(option.id, option.name)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: option.id == currentID ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(option.id == currentID ? Color.fancyAccent : Color.gray)
                Text(option.name)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                if let latencyMs = option.latencyMs {
                    Text("\(latencyMs) ms")
                        .font(.subheadline)
                        .foregroundStyle(latencyColor(latencyMs))
                }
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.fancyCard)
    }
}
