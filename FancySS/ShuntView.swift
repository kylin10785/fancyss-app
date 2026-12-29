import SwiftUI

/// 分流页：仿 fancyss 3.7.0 高级分流页
/// 顶部状态条 → 设备分流组 → 剩余主机（gate + 规则列表）→ 兜底 → 分流检测 → DNS。
/// 整页用 List：规则行左滑删除/复制、编辑模式拖动排序、下拉刷新。
/// 所有改动先进入本地待保存草稿，底部悬浮条「保存并应用」一次批量提交；
/// 有草稿时下拉刷新不覆盖草稿。
struct ShuntView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var editMode: EditMode = .inactive
    @State private var editingRule: ShuntRule?
    @State private var addingRule = false
    @State private var ruleToDelete: ShuntRule?
    @State private var showFallbackPicker = false
    @State private var checkInput = ""

    private var rules: [ShuntRule] { vm.displayRules }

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
                checkSection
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
                    .disabled(vm.isDraftBusy || vm.shunt == nil)
                    .accessibilityLabel("添加规则")
                    Button {
                        Task { await vm.refreshShunt(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新")
                }
            }
            .safeAreaInset(edge: .bottom) { draftBar }
            .animation(.spring(response: 0.35, dampingFraction: 0.85),
                       value: vm.draftChangeCount)
            .animation(.spring(response: 0.35, dampingFraction: 0.85),
                       value: vm.applyPhase)
            .refreshable { await vm.refreshShunt(using: settings.client) }
            .task { await vm.refreshShunt(using: settings.client) }
            .sheet(item: $editingRule) { rule in
                RuleEditorView(
                    rule: rule,
                    presets: vm.shunt?.presets ?? [],
                    options: targetOptions()
                ) { draft in
                    vm.draftUpdateRule(rule: rule, draft: draft,
                                       targetName: targetName(for: draft.targetID))
                }
            }
            .sheet(isPresented: $addingRule) {
                RuleEditorView(
                    rule: nil,
                    presets: vm.shunt?.presets ?? [],
                    options: targetOptions()
                ) { draft in
                    vm.draftAddRule(draft, targetName: targetName(for: draft.targetID))
                }
            }
            .sheet(isPresented: $showFallbackPicker) {
                NodePickerView(
                    title: "兜底节点",
                    options: targetOptions(),
                    currentID: vm.displayFallback?.id
                ) { nodeID, nodeName in
                    showFallbackPicker = false
                    withAnimation {
                        vm.draftSetFallback(nodeID: nodeID, nodeName: nodeName)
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
                        withAnimation { vm.draftDeleteRule(rule) }
                    }
                }
                Button("取消", role: .cancel) { ruleToDelete = nil }
            } message: {
                Text("删除先进入待保存草稿，保存并应用后生效；保存前点「放弃」可恢复。生效后命中的流量会走后面的规则或兜底。")
            }
            .alert(
                "保存失败",
                isPresented: Binding(
                    get: { vm.applyError != nil },
                    set: { if !$0 { vm.applyError = nil } }
                )
            ) {
                Button("好", role: .cancel) {}
            } message: {
                Text("\(vm.applyError ?? "")\n\n改动已保留在待保存草稿中，可以改好后重新保存。")
            }
        }
    }

    // MARK: - 待保存悬浮条

    /// 有草稿改动或保存动画进行中时显示：
    /// 待保存（放弃 / 保存并应用·保存并重启）→ 转圈（热重载/重启）→ 打勾 → 消失
    @ViewBuilder
    private var draftBar: some View {
        if vm.applyPhase != .idle || vm.draftChangeCount > 0 {
            HStack(spacing: 12) {
                switch vm.applyPhase {
                case .applying(let restart):
                    ProgressView().controlSize(.small)
                    Text(restart ? "正在重启插件…" : "正在热重载…")
                        .font(.subheadline.weight(.medium))
                    ApplyElapsedText(start: vm.applyStartedAt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                case .restarting:
                    ProgressView().controlSize(.small)
                    Text("正在重启插件…")
                        .font(.subheadline.weight(.medium))
                    ApplyElapsedText(start: vm.applyStartedAt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                case .succeeded(let message):
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.fancyAccent)
                        .symbolEffect(.bounce, value: vm.applyPhase)
                        .transition(.scale.combined(with: .opacity))
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                case .idle:
                    Button("放弃") {
                        withAnimation { vm.discardDraft() }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button {
                        Task { await vm.applyDraft(using: settings.client) }
                    } label: {
                        Text(vm.draftNeedsRestart
                             ? "保存并重启（\(vm.draftChangeCount) 处改动）"
                             : "保存并应用（\(vm.draftChangeCount) 处改动）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .contentTransition(.numericText())
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Color.fancyAccent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 20,
                       tint: Color.fancyCard.opacity(0.65),
                       fallback: Color.fancyCard)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - 出站选项（直连 / 主节点 / 设备组 / 节点）

    private func targetOptions() -> [TargetOption] {
        vm.targetOptions()
    }

    private func targetName(for id: String) -> String {
        targetOptions().first { $0.id == id }?.name ?? id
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
        return "↑\(formatBytesCompact(summary.totalUplink)) ↓\(formatBytesCompact(summary.totalDownlink))"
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
        // mode 0 = 不通过代理：default_target 只是残留配置（如 R6），
        // 设备实际不走代理，不展示「默认 → …」以免误导
        let isBypass = group.modeLabel == "不通过代理"
            || (group.mode == 0 && group.modeLabel.isEmpty)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .foregroundStyle(Color.fancyAccent)
                Text(group.name)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !group.matchLabel.isEmpty {
                    pill(group.matchLabel, color: .fancyAccent)
                }
                Spacer()
                if !group.enabled {
                    pill("已停用", color: .orange)
                }
            }
            // 流式排布：默认出站名完整显示，放不下换行不截断
            FlowLayout(spacing: 6, lineSpacing: 4) {
                Text("\(group.memberCount) 台设备")
                if !group.modeLabel.isEmpty {
                    Text("· \(group.modeLabel)")
                }
                if !isBypass, let target = group.defaultTarget {
                    Text("· 默认 → \(target.displayName)")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            ForEach(group.members) { member in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(member.displayName)
                            .font(.subheadline)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if !member.detailText.isEmpty {
                            Text(member.detailText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer()
                    // 可读文案（按 IP 匹配 / IPv6 不代理），不展示 ip/skip 代码
                    if let label = member.matchModeLabel {
                        pill(label, color: .gray)
                    }
                    if let label = member.ipv6ModeLabel {
                        pill(label, color: .gray)
                    }
                }
                .opacity(member.enabled ? 1 : 0.5)
            }

            if !group.rules.isEmpty {
                Divider()
                ForEach(Array(group.rules.enumerated()), id: \.element.id) { index, rule in
                    HStack(alignment: .top, spacing: 8) {
                        Text("\(index + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(Color.fancyAccent)
                            .frame(width: 20, height: 20)
                            .background(Color.fancyAccent.opacity(0.15), in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(rule.name)
                                .font(.subheadline)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(rule.matchSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            targetLine(rule.target)
                        }
                        Spacer(minLength: 0)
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
                            .disabled(vm.isDraftBusy)
                            Button {
                                withAnimation { vm.draftCopyRule(rule) }
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                            }
                            .tint(.fancyAccent)
                            .disabled(vm.isDraftBusy)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button {
                                withAnimation {
                                    vm.draftToggle(rule: rule, enabled: !rule.enabled)
                                }
                            } label: {
                                Label(rule.enabled ? "暂停" : "启用",
                                      systemImage: rule.enabled ? "pause.circle" : "play.circle")
                            }
                            .tint(.orange)
                            .disabled(vm.isDraftBusy)
                        }
                }
                .onMove { source, destination in
                    var reordered = rules
                    reordered.move(fromOffsets: source, toOffset: destination)
                    vm.draftReorderRules(reordered)
                }
            }

            // 添加规则：固定高度 50、文字垂直居中，玻璃卡背景 + accent tint
            // （不用 glassProminent，它会把按钮撑成巨大胶囊且文字偏下）
            Button {
                addingRule = true
            } label: {
                Label("添加规则", systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.fancyAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
            .glassCard(cornerRadius: 14,
                       tint: Color.fancyAccent.opacity(0.18),
                       fallback: Color.fancyAccent.opacity(0.15))
            .disabled(vm.isDraftBusy || vm.shunt == nil)
            .cardRow()
        }
    }

    private var remainingHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 第一行：标题 + 标签（固定横排）
            HStack(spacing: 8) {
                Text("剩余主机")
                    .font(.headline)
                pill("Xray 分流", color: .fancyAccent)
                pill("\(rules.count) 条规则", color: .gray)
                if vm.draftChangeCount > 0 {
                    pill("待保存 \(vm.draftChangeCount) 处", color: .orange)
                }
                Spacer(minLength: 0)
            }
            // 第二行：兜底出站名完整显示（可换行，不截断）
            HStack(alignment: .top, spacing: 6) {
                Text("兜底")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Text(vm.displayFallback?.displayName ?? "主节点")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.fancyAccent)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            if let remaining = vm.shunt?.remaining {
                // gate 两行：第一行模式/入口/端口，第二行 UDP/QUIC。
                // 用 FlowLayout 而不是定宽 HStack：放不下自动换行，
                // 标签文字永不被压缩丢弃（1.3.1 真机只剩图标/勾）。
                VStack(alignment: .leading, spacing: 8) {
                    FlowLayout(spacing: 14, lineSpacing: 6) {
                        gateTag(icon: "arrow.triangle.branch", text: remaining.aclModeText)
                        if let gate = remaining.gate {
                            if gate.ingressText != remaining.aclModeText {
                                gateTag(icon: "door.left.hand.open", text: gate.ingressText)
                            }
                            gateTag(icon: "number", text: gate.portsText)
                        }
                    }
                    if let gate = remaining.gate {
                        FlowLayout(spacing: 16, lineSpacing: 6) {
                            checkItem("UDP 代理", checked: gate.udp)
                            checkItem("拦截 UDP 443", checked: gate.quicBlock)
                            if !gate.customPorts.isEmpty {
                                gateTag(icon: "slider.horizontal.3",
                                        text: "自定义端口 \(gate.customPorts)")
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 14)
    }

    // 不用 Label：Label 在受限宽度的横排里会自适应丢弃标题、只留图标
    // （叠加 lineLimit/minimumScaleFactor/fixedSize 后真机复现：高度正常、
    // 图标和勾都在、文字整段不见；同卡的普通 Text 都正常）。
    // 显式 Image + Text，文字按理想宽度完整显示。
    private func gateTag(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func checkItem(_ title: String, checked: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
            Text(title)
        }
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
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                            if !rule.enabled {
                                pill("已暂停", color: .orange)
                            }
                            if rule.isLocalNew {
                                pill("未保存", color: .orange)
                            }
                        }
                        Text(matchDetailText(rule))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        targetLine(rule.target)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(editMode.isEditing || vm.isDraftBusy)

            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { newValue in
                    withAnimation { vm.draftToggle(rule: rule, enabled: newValue) }
                }
            ))
            .labelsHidden()
            .tint(.fancyAccent)
            .disabled(vm.isDraftBusy || editMode.isEditing)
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

    /// 出站行（两行布局）：第一行出站名完整显示（可换行、永不截断），
    /// 第二行流量 + 延迟，不再和出站名抢同一行宽度
    private func targetLine(_ target: ShuntTarget) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.caption2)
                    .foregroundStyle(Color.fancyAccent)
                    .padding(.top, 3)
                Text(target.displayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.fancyAccent)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            if target.uplink != nil || target.downlink != nil || target.latencyMs != nil {
                HStack(spacing: 10) {
                    targetStats(target)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 18)
            }
        }
    }

    /// 出站上下行流量（紧凑格式）+ 延迟（接口没给就不显示）
    @ViewBuilder
    private func targetStats(_ target: ShuntTarget) -> some View {
        if target.uplink != nil || target.downlink != nil {
            Text("↑\(formatBytesCompact(target.uplink)) ↓\(formatBytesCompact(target.downlink))")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        if let ms = target.latencyMs {
            Text("\(ms) ms")
                .font(.caption.bold())
                .foregroundStyle(latencyColor(ms))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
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
                        // 兜底节点名完整显示（可换行），流量/延迟移第二行
                        Text(vm.displayFallback?.displayName ?? "—")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let fallback = vm.displayFallback,
                           fallback.uplink != nil || fallback.downlink != nil
                            || fallback.latencyMs != nil {
                            HStack(spacing: 10) {
                                targetStats(fallback)
                            }
                        }
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .glassCard(cornerRadius: 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vm.isDraftBusy || vm.shunt == nil)
            .cardRow()
        } header: {
            sectionHeader("兜底")
        }
    }

    // MARK: - 分流检测

    @ViewBuilder
    private var checkSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("输入域名，如 www.google.com", text: $checkInput)
                        .font(.subheadline)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { runCheck() }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10))
                    Button {
                        runCheck()
                    } label: {
                        if vm.isCheckingDomain {
                            ProgressView().controlSize(.small)
                                .frame(width: 52, height: 40)
                        } else {
                            Text("检测")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.black)
                                .frame(width: 52, height: 40)
                        }
                    }
                    .buttonStyle(.plain)
                    .background(Color.fancyAccent, in: RoundedRectangle(cornerRadius: 10))
                    .disabled(vm.isCheckingDomain
                              || checkInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let error = vm.checkError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                if let result = vm.checkResult {
                    Divider()
                    checkResultRows(result)
                }

                if !vm.checkHistory.isEmpty {
                    Divider()
                    HStack(spacing: 6) {
                        Text("最近")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("清除") { vm.clearCheckHistory() }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .buttonStyle(.plain)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.checkHistory, id: \.self) { domain in
                                Button(domain) {
                                    checkInput = domain
                                    runCheck()
                                }
                                .font(.caption)
                                .foregroundStyle(Color.fancyAccent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.fancyAccent.opacity(0.12), in: Capsule())
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("分流检测")
        }
    }

    private func runCheck() {
        let input = checkInput
        Task { await vm.checkDomain(input, using: settings.client) }
    }

    @ViewBuilder
    private func checkResultRows(_ result: ShuntCheckResponse) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            checkRow(label: "域名", value: result.domain.isEmpty ? checkInput : result.domain)
            if let matched = result.matched {
                checkRow(label: "命中规则",
                         value: matched.ruleName.isEmpty ? "规则 \(matched.ruleID)" : matched.ruleName)
            } else {
                checkRow(label: "命中规则", value: "未命中（走兜底）")
            }
            if let target = result.target {
                checkRow(label: "出站", value: target.displayName, accent: true)
            }
            if !result.via.isEmpty {
                checkRow(label: "路径", value: result.via)
            }
            if !result.note.isEmpty {
                checkRow(label: "说明", value: result.note)
            }
        }
    }

    private func checkRow(label: String, value: String, accent: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(accent ? .semibold : .regular))
                .foregroundStyle(accent ? Color.fancyAccent : Color.primary)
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
        TagPill(text: text, color: color)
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
        .tint(.fancyAccent)
    }

    private func pickRow(_ option: TargetOption) -> some View {
        Button {
            onPick(option.id, option.name)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: option.id == currentID ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(option.id == currentID ? Color.fancyAccent : Color.gray)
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
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.fancyCard)
    }
}
