import SwiftUI
import UIKit

/// 分流页 v1.6.0：强制深色辉光风（照 GPT 渲染图），照 fancyss 插件「高级分流」双栏版式重做。
/// 左匹配规则、右出站、中间彩色虚线连接（两边方块收窄、字体小一号，
/// 虚线尽量长），左侧一条竖虚线总线串起全部规则。
/// 手机画面小做减法：去掉顶部状态卡 / 流量条 / 分流检测 / DNS 区，
/// 画布双栏照插件 FlowBoard：左规则、右去重出站各一列独立排，
/// 虚线连规则→其出站（顺序不一致斜叉），两边手柄拖动线实时跟随，
/// 规则换序入草稿，出站换序只改展示顺序；
/// 只留设备分流条 → 剩余主机 gate → 规则↔出站 → 兜底 → 添加规则。
/// 卡片/按钮走液态玻璃（Glass.swift）：深色天选青辉光、浅色浅玻璃。
/// 改动仍先进入待保存草稿，底部悬浮条一次批量提交。
struct ShuntView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var editingRule: ShuntRule?
    @State private var addingRule = false
    @State private var ruleToDelete: ShuntRule?
    @State private var showFallbackPicker = false
    @State private var expandedDeviceGroups: Set<String> = []
    // 画布双栏（照 fancyss FlowBoard）：左规则列可拖换序入草稿，
    // 右出站列去重固定排、也可拖（只改展示顺序，存本地），
    // 中间虚线连规则→其出站，顺序不一致时斜叉。
    @State private var outboundOrder: [String] =
        UserDefaults.standard.stringArray(forKey: "shuntOutboundOrder") ?? []
    @State private var dragRuleID: String?
    @State private var dragRuleOffset: CGFloat = 0
    @State private var previewRuleIDs: [String]?
    @State private var dragOutboundKey: String?
    @State private var dragOutboundOffset: CGFloat = 0
    @State private var previewOutboundKeys: [String]?
    @State private var dragOutboundBase: Int = 0

    private var rules: [ShuntRule] {
        guard let ids = previewRuleIDs else { return vm.displayRules }
        let byID = Dictionary(vm.displayRules.map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }
    /// 分流页强制深色辉光风（照 GPT 渲染图），不受外观模式影响：
    /// 浅色模式下也不再是白底浅玻璃。其他页不动。
    private var isDark: Bool { true }
    private var ink: Color { Color.white.opacity(0.94) }
    private var sub: Color { Color(red: 0.58, green: 0.74, blue: 0.70) }
    private var darkCard: Color { Color(red: 0.03, green: 0.09, blue: 0.085) }

    /// 每条规则一条线色（插件同款：青/蓝/紫/金循环）
    private static let wireColors: [Color] = [
        Color(red: 0.18, green: 0.90, blue: 0.78), // 青
        Color(red: 0.34, green: 0.66, blue: 1.00), // 蓝
        Color(red: 0.71, green: 0.55, blue: 1.00), // 紫
        Color(red: 1.00, green: 0.83, blue: 0.48), // 金
        Color(red: 1.00, green: 0.55, blue: 0.72), // 粉
    ]

    private func wireColor(_ index: Int) -> Color {
        Self.wireColors[index % Self.wireColors.count]
    }

    var body: some View {
        NavigationStack {
            List {
                if let error = vm.errorMessage {
                    ErrorBanner(message: error)
                        .plainRow()
                }
                deviceGroupsSection
                remainingSection
            }
            .listStyle(.plain)
            .scrollDisabled(dragRuleID != nil || dragOutboundKey != nil)
            .scrollContentBackground(.hidden)
            .background(pageBackground.ignoresSafeArea())
            .navigationTitle("高级分流")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(Color(red: 0.02, green: 0.07, blue: 0.065),
                               for: .navigationBar)
            .toolbar {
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
            .onChange(of: vm.applyPhase) { _, phase in
                if case .succeeded = phase {
                    // 应用后右列按新规则顺序重排，线回水平
                    outboundOrder = Self.dedupKeys(vm.displayRules,
                                                   fallback: vm.displayFallback)
                    UserDefaults.standard.set(outboundOrder,
                                              forKey: "shuntOutboundOrder")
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

    /// 近黑青底 + 顶部青色径向辉光（GPT 渲染图同款），强制深色
    private var pageBackground: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.02, green: 0.08, blue: 0.075),
                         Color(red: 0.01, green: 0.04, blue: 0.04)],
                startPoint: .top, endPoint: .bottom)
            RadialGradient(
                colors: [Color.fancyAccent.opacity(0.30), .clear],
                center: .top, startRadius: 0, endRadius: 460)
            RadialGradient(
                colors: [Color(red: 0.35, green: 0.45, blue: 1.0).opacity(0.10),
                         .clear],
                center: .bottomTrailing, startRadius: 0, endRadius: 420)
        }
    }

    // MARK: - 待保存悬浮条

    @ViewBuilder
    private var draftBar: some View {
        if vm.applyPhase != .idle || vm.draftChangeCount > 0 {
            HStack(spacing: 12) {
                switch vm.applyPhase {
                case .applying(let restart):
                    ProgressView().controlSize(.small)
                    Text(restart ? "正在重启插件…" : "正在热重载…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ink)
                    ApplyElapsedText(start: vm.applyStartedAt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(sub)
                    Spacer(minLength: 0)
                case .restarting:
                    ProgressView().controlSize(.small)
                    Text("正在重启插件…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ink)
                    ApplyElapsedText(start: vm.applyStartedAt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(sub)
                    Spacer(minLength: 0)
                case .succeeded(let message):
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.fancyAccent)
                        .symbolEffect(.bounce, value: vm.applyPhase)
                        .transition(.scale.combined(with: .opacity))
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Spacer(minLength: 0)
                case .idle:
                    Button("放弃") {
                        withAnimation { vm.discardDraft() }
                    }
                    .font(.subheadline)
                    .foregroundStyle(sub)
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
                       tint: Color(red: 0.02, green: 0.10, blue: 0.09).opacity(0.88),
                       fallback: darkCard)
            .shadow(color: Color.fancyAccent.opacity(isDark ? 0.35 : 0.15),
                    radius: 14, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func targetOptions() -> [TargetOption] {
        vm.targetOptions()
    }

    private func targetName(for id: String) -> String {
        targetOptions().first { $0.id == id }?.name ?? id
    }

    // MARK: - 设备分流条（紧凑一行，点开看成员）

    @ViewBuilder
    private var deviceGroupsSection: some View {
        if let groups = vm.shunt?.deviceGroups, !groups.isEmpty {
            Section {
                ForEach(groups) { group in
                    deviceGroupBar(group)
                        .plainRow()
                }
            } header: {
                sectionHeader("设备分流", badge: "\(groups.count) 组")
            }
        }
    }

    private func deviceGroupBar(_ group: DeviceGroup) -> some View {
        // mode 0 = 不通过代理：default_target 只是残留配置，不展示
        let isBypass = group.modeLabel == "不通过代理"
            || (group.mode == 0 && group.modeLabel.isEmpty)
        let expanded = expandedDeviceGroups.contains(group.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if expanded {
                        expandedDeviceGroups.remove(group.id)
                    } else {
                        expandedDeviceGroups.insert(group.id)
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "laptopcomputer")
                        .font(.footnote)
                        .foregroundStyle(Color.fancyAccent)
                    Text(group.name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                    if !group.matchLabel.isEmpty {
                        pill(group.matchLabel, color: .orange)
                    }
                    if !group.enabled {
                        pill("已停用", color: .orange)
                    }
                    Spacer(minLength: 6)
                    Text(isBypass ? "不通过代理"
                         : (group.modeLabel.isEmpty ? "\(group.memberCount) 台设备"
                            : group.modeLabel))
                        .font(.caption)
                        .foregroundStyle(sub)
                        .lineLimit(1)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(sub)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                ForEach(group.members) { member in
                    // 成员行只留名字+地址：匹配方式是组级说明（标题行
                    // 「仅匹配 IPv4」标签），每行重复太啰嗦
                    HStack(spacing: 8) {
                        Text(member.displayName)
                            .font(.caption)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Spacer(minLength: 8)
                        Text(member.detailText)
                            .font(.caption2.monospaced())
                            .foregroundStyle(sub)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .opacity(member.enabled ? 1 : 0.5)
                }
                if !isBypass, let target = group.defaultTarget {
                    Text("默认出站 → \(target.displayName)")
                        .font(.caption)
                        .foregroundStyle(Color.fancyAccent)
                }
                ForEach(Array(group.rules.enumerated()), id: \.element.id) { index, rule in
                    HStack(spacing: 6) {
                        Text("\(index + 1)")
                            .font(.caption2.bold())
                            .foregroundStyle(Color.fancyAccent)
                        Text(rule.name)
                            .font(.caption)
                            .lineLimit(1)
                        Text("→ \(rule.target.displayName)")
                            .font(.caption)
                            .foregroundStyle(Color.fancyAccent)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if !rule.enabled {
                            Image(systemName: "pause.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .opacity(rule.enabled ? 1 : 0.55)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(cornerRadius: 12,
                   tint: Color(red: 0.02, green: 0.08, blue: 0.075).opacity(0.85),
                   fallback: darkCard)
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(Color.fancyAccent.opacity(0.28), lineWidth: 1))
        .shadow(color: Color.fancyAccent.opacity(0.18), radius: 8)
        .opacity(group.enabled ? 1 : 0.6)
    }

    // MARK: - 剩余主机 + 双栏规则

    @ViewBuilder
    private var remainingSection: some View {
        Section {
            remainingHeader
                .plainRow()

            if rules.isEmpty {
                if !vm.isLoading {
                    Text("暂无规则，点下方「添加规则」新建一条")
                        .font(.footnote)
                        .foregroundStyle(sub)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                        .plainRow()
                }
            } else {
                columnHeaders
                    .plainRow()
                board
                    .plainRow()
            }

            Button {
                addingRule = true
            } label: {
                Label("添加规则", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fancyAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .glassCard(cornerRadius: 12,
                       tint: Color(red: 0.0, green: 0.30, blue: 0.26).opacity(0.85),
                       fallback: darkCard)
            .overlay(RoundedRectangle(cornerRadius: 12)
                .stroke(Color.fancyAccent.opacity(0.40), lineWidth: 1))
            .shadow(color: Color.fancyAccent.opacity(0.25), radius: 8)
            .disabled(vm.isDraftBusy || vm.shunt == nil)
            .plainRow()
        } header: {
            sectionHeader("剩余主机", badge: "\(rules.count) 条规则")
        }
    }

    /// 剩余主机头：gate 标签换行完整显示（横滑时右侧标签会被裁一半）
    private var remainingHeader: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            if let remaining = vm.shunt?.remaining {
                gateChip(remaining.aclModeText, highlighted: true)
                if let gate = remaining.gate {
                    if gate.ingressText != remaining.aclModeText {
                        gateChip(gate.ingressText)
                    }
                    gateChip(gate.portsText)
                    gateChip("UDP 代理", checked: gate.udp)
                    gateChip("拦截 UDP 443", checked: gate.quicBlock)
                    if !gate.customPorts.isEmpty {
                        gateChip("自定义端口 \(gate.customPorts)")
                    }
                }
            }
            if vm.draftChangeCount > 0 {
                pill("待保存 \(vm.draftChangeCount) 处", color: .orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    private func gateChip(_ text: String, highlighted: Bool = false,
                          checked: Bool? = nil) -> some View {
        HStack(spacing: 4) {
            if let checked {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
            }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(highlighted || checked == true
                         ? Color.fancyAccent : sub)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassCapsule(tint: highlighted || checked == true
                      ? Color(red: 0.0, green: 0.32, blue: 0.28).opacity(0.9) : darkCard.opacity(0.9))
        .overlay(Capsule().stroke(
            Color.fancyAccent.opacity(highlighted || checked == true ? 0.45 : 0.18),
            lineWidth: 1))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var columnHeaders: some View {
        HStack(spacing: 0) {
            Text("Xray 匹配规则")
                .frame(width: 112, alignment: .leading)
                .padding(.leading, 18)
            Spacer(minLength: 0)
            Text("Xray 出站")
                .frame(width: 142, alignment: .trailing)
        }
        .font(.caption2)
        .foregroundStyle(sub)
        .padding(.top, 2)
    }

    // MARK: - 画布双栏：左规则 / 右出站（去重）/ 中间斜虚线
    // 照 fancyss FlowBoard：右列按 outbound_order 排（本地存展示顺序），
    // 线连规则右缘→其出站左缘，颜色按出站；两边都能拖，线实时跟随。

    private static let rowH: CGFloat = 56
    private static let boxH: CGFloat = 50

    private struct Outbound: Identifiable {
        let key: String
        let target: ShuntTarget?
        let isDefault: Bool
        var id: String { key }
    }

    private static func dedupKeys(_ rules: [ShuntRule],
                                  fallback: ShuntTarget?) -> [String] {
        var seen: [String] = []
        for rule in rules where !seen.contains(rule.target.id) {
            seen.append(rule.target.id)
        }
        if let fallback, !seen.contains(fallback.id) {
            seen.append(fallback.id)
        }
        return seen
    }

    /// 右列出站：已存顺序优先，新出站按规则出现序补尾，兜底在列内标徽标
    private var outbounds: [Outbound] {
        var byKey: [String: ShuntTarget] = [:]
        for rule in vm.displayRules where byKey[rule.target.id] == nil {
            byKey[rule.target.id] = rule.target
        }
        if let fb = vm.displayFallback { byKey[fb.id] = fb }
        let natural = Self.dedupKeys(vm.displayRules, fallback: vm.displayFallback)
        var keys = (previewOutboundKeys ?? outboundOrder).filter { byKey[$0] != nil }
        for key in natural where !keys.contains(key) { keys.append(key) }
        return keys.map {
            Outbound(key: $0, target: byKey[$0],
                     isDefault: $0 == vm.displayFallback?.id)
        }
    }

    /// 颜色按出站（插件同款：直连绿/屏蔽红/虚拟紫/节点色板循环）
    private func outboundColor(_ outbound: Outbound, index: Int) -> Color {
        switch outbound.key {
        case "direct": return Color(red: 0.20, green: 0.83, blue: 0.60)
        case "block": return Color(red: 0.98, green: 0.45, blue: 0.53)
        default:
            if outbound.key.hasPrefix("group:") {
                return Color(red: 0.65, green: 0.55, blue: 0.98)
            }
            return wireColor(index)
        }
    }

    private func color(forRule rule: ShuntRule) -> Color {
        let list = outbounds
        if let idx = list.firstIndex(where: { $0.key == rule.target.id }) {
            return outboundColor(list[idx], index: idx)
        }
        return .gray
    }

    private var board: some View {
        let leftCount = rules.count + 1 // + 剩余流量
        let rightCount = max(outbounds.count, 1)
        let height = CGFloat(max(leftCount, rightCount)) * Self.rowH
        return GeometryReader { geo in
            let leftX: CGFloat = 18
            let leftW: CGFloat = 112
            let rightW: CGFloat = 142
            let rightX = geo.size.width - rightW
            ZStack(alignment: .topLeading) {
                wireCanvas(leftX: leftX + leftW, rightX: rightX, height: height)
                busLine(height: height)
                // 左列规则
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    let dragging = dragRuleID == rule.id
                    ruleBox(index: index, rule: rule, color: color(forRule: rule))
                        .frame(width: leftW)
                        .offset(x: leftX,
                                y: CGFloat(index) * Self.rowH
                                    + (dragging ? dragRuleOffset : 0))
                        .zIndex(dragging ? 3 : 1)
                        .shadow(color: dragging ? Color.black.opacity(0.18) : .clear,
                                radius: 8, y: 3)
                        // 无长按菜单：长按盒身直接拖（编辑/复制/暂停/删除
                        // 走盒内小图标），菜单会拦截长按导致拖不动
                        .highPriorityGesture(longPressDrag { dy, ended in
                            dragRule(id: rule.id, dy: dy, ended: ended)
                        })
                }
                // 左列兜底（固定最下）
                fallbackLeftBox
                    .frame(width: leftW)
                    .offset(x: leftX, y: CGFloat(rules.count) * Self.rowH)
                // 右列出站
                ForEach(Array(outbounds.enumerated()), id: \.element.id) { index, outbound in
                    let dragging = dragOutboundKey == outbound.key
                    outboundBox(target: outbound.target,
                                color: outboundColor(outbound, index: index),
                                badge: outbound.isDefault ? "兜底" : nil,
                                dimmed: false,
                                onBadgeTap: outbound.isDefault ? {
                                    if !vm.isDraftBusy {
                                        showFallbackPicker = true
                                    }
                                } : nil,
                                onGripDrag: { dy, ended in
                                    dragOutbound(key: outbound.key,
                                                 dy: dy, ended: ended)
                                })
                        .frame(width: rightW)
                        // 整盒不挂 tap：tap 与长按拖拽竞争会吞长按/
                        // 拖完误触选节点。选兜底节点改点「兜底」徽标。
                        .highPriorityGesture(longPressDrag { dy, ended in
                            dragOutbound(key: outbound.key, dy: dy, ended: ended)
                        })
                        .offset(x: rightX,
                                y: CGFloat(index) * Self.rowH
                                    + (dragging ? dragOutboundOffset : 0))
                        .zIndex(dragging ? 3 : 1)
                        .shadow(color: dragging ? Color.black.opacity(0.18) : .clear,
                                radius: 8, y: 3)
                }
            }
        }
        .frame(height: height)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.025))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.fancyAccent.opacity(0.20), lineWidth: 1))
        )
        .shadow(color: Color.fancyAccent.opacity(0.12), radius: 10)
        .animation(.spring(response: 0.3, dampingFraction: 0.85),
                   value: previewRuleIDs)
        .animation(.spring(response: 0.3, dampingFraction: 0.85),
                   value: previewOutboundKeys)
    }

    /// 拖动手柄（插件 ⋮⋮ 同款）：按住直接拖，只抬方块，线跟随。
    /// 高优先级手势抢过 List 滚动，否则竖拖被列表滚走、拖不动。
    private func grip(height: CGFloat = ShuntView.boxH,
                      onDrag: @escaping (CGFloat, Bool) -> Void) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.caption2)
            .foregroundStyle(sub)
            .frame(width: 20, height: max(height, 20))
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { onDrag($0.translation.height, false) }
                    .onEnded { onDrag($0.translation.height, true) }
            )
    }

    /// 盒身长按拖：长按 0.3s 抬起后跟随手指。快点按时
    /// 长按手势失败，盒内按钮/点盒编辑照常触发。
    private func longPressDrag(
        _ onDrag: @escaping (CGFloat, Bool) -> Void
    ) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                if case .second(true, let drag) = value, let drag {
                    onDrag(drag.translation.height, false)
                }
            }
            .onEnded { value in
                if case .second(true, let drag) = value {
                    onDrag(drag?.translation.height ?? 0, true)
                }
            }
    }

    private func dragRule(id: String, dy: CGFloat, ended: Bool) {
        guard rules.count > 1, !vm.isDraftBusy else { return }
        if ended, dragRuleID == nil { return } // 长按抬起但没拖动
        if dragRuleID == nil {
            dragRuleID = id
            previewRuleIDs = vm.displayRules.map(\.id)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        // 按位移算目标位，预览让位
        guard var ids = previewRuleIDs,
              let from = ids.firstIndex(of: id) else { return }
        let base = vm.displayRules.firstIndex(where: { $0.id == id }) ?? from
        let target = min(max(base + Int((dy / Self.rowH).rounded()), 0),
                         ids.count - 1)
        if target != from {
            ids.remove(at: from)
            ids.insert(id, at: target)
            previewRuleIDs = ids
        }
        // 每帧都扣除已让位行高：只在换位那帧扣、下一帧 offset 被
        // 原始 dy 覆盖，方块就会跳一整行（右侧乱跳的根源）
        dragRuleOffset = dy - CGFloat(target - base) * Self.rowH
        if ended {
            let order = rules
            dragRuleID = nil
            dragRuleOffset = 0
            previewRuleIDs = nil
            if order.map(\.id) != vm.displayRules.map(\.id) {
                vm.draftReorderRules(order)
            }
        }
    }

    private func dragOutbound(key: String, dy: CGFloat, ended: Bool) {
        guard outbounds.count > 1 else { return }
        if ended, dragOutboundKey == nil { return }
        if dragOutboundKey == nil {
            dragOutboundKey = key
            previewOutboundKeys = outbounds.map(\.key)
            dragOutboundBase = outbounds.firstIndex(where: { $0.key == key }) ?? 0
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        guard var keys = previewOutboundKeys,
              let from = keys.firstIndex(of: key) else { return }
        let base = dragOutboundBase
        let target = min(max(base + Int((dy / Self.rowH).rounded()), 0),
                         keys.count - 1)
        if target != from {
            keys.remove(at: from)
            keys.insert(key, at: target)
            previewOutboundKeys = keys
        }
        // 每帧扣除已让位行高，否则换位后下一帧跳一整行
        dragOutboundOffset = dy - CGFloat(target - base) * Self.rowH
        if ended {
            outboundOrder = previewOutboundKeys ?? outboundOrder
            UserDefaults.standard.set(outboundOrder, forKey: "shuntOutboundOrder")
            dragOutboundKey = nil
            dragOutboundOffset = 0
            previewOutboundKeys = nil
        }
    }

    /// 中间虚线层：规则右缘中心 → 其出站左缘中心，斜线自然叉
    private func wireCanvas(leftX: CGFloat, rightX: CGFloat,
                            height: CGFloat) -> some View {
        Canvas { ctx, _ in
            let list = outbounds
            func centerY(_ index: Int) -> CGFloat {
                CGFloat(index) * Self.rowH + Self.boxH / 2
            }
            func draw(from: CGPoint, to: CGPoint, color: Color) {
                var path = Path()
                path.move(to: from)
                let bend = max(24, (to.x - from.x) * 0.45)
                path.addCurve(to: to,
                              control1: CGPoint(x: from.x + bend, y: from.y),
                              control2: CGPoint(x: to.x - bend, y: to.y))
                ctx.stroke(path, with: .color(color.opacity(0.28)),
                           style: StrokeStyle(lineWidth: 4.5, dash: [4, 3]))
                ctx.stroke(path, with: .color(color.opacity(0.95)),
                           style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
                for point in [from, to] {
                    ctx.fill(Path(ellipseIn: CGRect(x: point.x - 2.5,
                                                    y: point.y - 2.5,
                                                    width: 5, height: 5)),
                             with: .color(color))
                }
            }
            for (index, rule) in rules.enumerated() {
                guard let outIndex = list.firstIndex(
                    where: { $0.key == rule.target.id }) else { continue }
                let color = rule.enabled
                    ? outboundColor(list[outIndex], index: outIndex) : Color.gray
                let fromY = centerY(index)
                    + (dragRuleID == rule.id ? dragRuleOffset : 0)
                let toY = centerY(outIndex)
                    + (dragOutboundKey == rule.target.id
                       ? dragOutboundOffset : 0)
                draw(from: CGPoint(x: leftX + 3, y: fromY),
                     to: CGPoint(x: rightX - 3, y: toY), color: color)
            }
            // 剩余流量 → 兜底出站
            if let fb = vm.displayFallback,
               let outIndex = list.firstIndex(where: { $0.key == fb.id }) {
                let color = Color(red: 1.00, green: 0.83, blue: 0.48)
                let toY = centerY(outIndex)
                    + (dragOutboundKey == fb.id ? dragOutboundOffset : 0)
                draw(from: CGPoint(x: leftX + 3, y: centerY(rules.count)),
                     to: CGPoint(x: rightX - 3, y: toY), color: color)
            }
        }
        .frame(height: height)
    }

    /// 左侧竖虚线总线
    private func busLine(height: CGFloat) -> some View {
        Canvas { ctx, _ in
            var path = Path()
            path.move(to: CGPoint(x: 9, y: Self.boxH / 2))
            path.addLine(to: CGPoint(x: 9,
                                     y: CGFloat(rules.count) * Self.rowH
                                        + Self.boxH / 2))
            ctx.stroke(path,
                       with: .color(Color.fancyAccent.opacity(0.45)),
                       style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            for index in 0...rules.count {
                let y = CGFloat(index) * Self.rowH + Self.boxH / 2
                ctx.fill(Path(ellipseIn: CGRect(x: 6, y: y - 3,
                                                width: 6, height: 6)),
                         with: .color(Color.fancyAccent))
            }
        }
        .frame(height: height)
    }

    private var fallbackLeftBox: some View {
        let color = Color(red: 1.00, green: 0.83, blue: 0.48)
        return HStack(spacing: 5) {
            Image(systemName: "shippingbox").font(.caption2)
            Text("剩余流量")
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .frame(height: Self.boxH, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(color.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(color.opacity(0.65),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        )
        .shadow(color: color.opacity(0.30), radius: 6)
    }

    /// 左盒：序号 + 规则名 + 复制/暂停/删除小图标，点盒进编辑
    private func ruleBox(index: Int, rule: ShuntRule, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                editingRule = rule
            } label: {
                HStack(spacing: 5) {
                    Text("\(index + 1)")
                        .font(.caption2.bold())
                        .foregroundStyle(color)
                        .frame(width: 16, height: 16)
                        .background(color.opacity(0.18),
                                    in: RoundedRectangle(cornerRadius: 4))
                    Text(rule.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vm.isDraftBusy)

            HStack(spacing: 5) {
                if rule.isLocalNew {
                    pill("未保存", color: .orange)
                }
                Spacer(minLength: 0)
                grip(height: 16) { dy, ended in
                    dragRule(id: rule.id, dy: dy, ended: ended)
                }
                opButton("doc.on.doc") {
                    withAnimation { vm.draftCopyRule(rule) }
                }
                opButton(rule.enabled ? "pause" : "play") {
                    withAnimation {
                        vm.draftToggle(rule: rule, enabled: !rule.enabled)
                    }
                }
                opButton("trash") { ruleToDelete = rule }
            }
            .disabled(vm.isDraftBusy)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
        .frame(height: Self.boxH)
        .glassCard(cornerRadius: 10,
                   tint: Color(red: 0.02, green: 0.08, blue: 0.075).opacity(0.85),
                   fallback: darkCard)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(color.opacity(0.60), lineWidth: 1)
        )
        .shadow(color: color.opacity(0.40), radius: 7)
    }

    private func opButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(sub)
                .frame(width: 20, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 右盒：出站名（可两行全显不省略）+ 流量/延迟一行
    private func outboundBox(target: ShuntTarget?, color: Color,
                             badge: String?, dimmed: Bool,
                             onBadgeTap: (() -> Void)? = nil,
                             onGripDrag: ((CGFloat, Bool) -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                    .padding(.top, 4)
                    .shadow(color: color.opacity(isDark ? 0.9 : 0.4), radius: 3)
                Text(target?.displayName ?? "—")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                // 手柄内嵌流量行（原 overlay 压住流量文字导致截断）
                if let onGripDrag {
                    grip(height: 14, onDrag: onGripDrag)
                        .frame(width: 16)
                }
                if let target, target.uplink != nil || target.downlink != nil {
                    Text("↑\(formatBytesCompact(target.uplink)) ↓\(formatBytesCompact(target.downlink))")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                }
                Spacer(minLength: 0)
                if let badge {
                    Button { onBadgeTap?() } label: {
                        Text(badge)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(color.opacity(0.16), in: Capsule())
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                    .disabled(onBadgeTap == nil)
                } else if let ms = target?.latencyMs {
                    Text("\(ms)ms")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(latencyColor(ms))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(latencyColor(ms).opacity(0.14), in: Capsule())
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(height: Self.boxH, alignment: .leading)
        .glassCard(cornerRadius: 10,
                   tint: Color(red: 0.02, green: 0.08, blue: 0.075).opacity(0.85),
                   fallback: darkCard)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(color.opacity(0.60), lineWidth: 1)
        )
        .shadow(color: color.opacity(0.40), radius: 7)
        // 整盒命中：右盒没有按钮，文字外的空白区默认不接收触摸，
        // 长按落在空白处直接穿透失效（左盒有按钮所以没事）
        .contentShape(Rectangle())
    }

    // MARK: - 小组件

    private func sectionHeader(_ title: String, badge: String? = nil) -> some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.fancyAccent)
                .frame(width: 3, height: 15)
                .shadow(color: Color.fancyAccent.opacity(isDark ? 0.8 : 0.3),
                        radius: 4)
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
            if let badge {
                pill(badge, color: .fancyAccent)
            }
            Spacer()
        }
        .textCase(nil)
        .padding(.top, 6)
    }

    private func pill(_ text: String, color: Color) -> some View {
        TagPill(text: text, color: color)
    }
}

/// 虚线（横/竖）
struct DashedLine: Shape {
    var vertical: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if vertical {
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
        return path
    }
}

extension View {
    /// plain List 里放自绘行：去背景/分隔线，紧凑边距让虚线尽量长
    fileprivate func plainRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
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
