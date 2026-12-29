import SwiftUI
import UIKit

/// 分流页 v1.4.3：照 fancyss 插件「高级分流」双栏版式重做。
/// 左匹配规则、右出站、中间彩色虚线连接（两边方块收窄、字体小一号，
/// 虚线尽量长），左侧一条竖虚线总线串起全部规则。
/// 手机画面小做减法：去掉顶部状态卡 / 流量条 / 分流检测 / DNS 区，
/// 拖拽排序为自定义手势（禁用 List onMove 的整行快照）：长按规则盒
/// 抬起浮层跟随手指，其他行实时让位，松手写入草稿；
/// 只留设备分流条 → 剩余主机 gate → 规则↔出站 → 兜底 → 添加规则。
/// 卡片/按钮走液态玻璃（Glass.swift）：深色天选青辉光、浅色浅玻璃。
/// 改动仍先进入待保存草稿，底部悬浮条一次批量提交。
struct ShuntView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @Environment(\.colorScheme) private var colorScheme
    @State private var editMode: EditMode = .inactive
    @State private var editingRule: ShuntRule?
    @State private var addingRule = false
    @State private var ruleToDelete: ShuntRule?
    @State private var showFallbackPicker = false
    @State private var expandedDeviceGroups: Set<String> = []
    // 自定义拖拽排序（不用 List onMove：长按会抬起整行白底快照）
    @State private var dragOrder: [ShuntRule]?
    @State private var draggingID: String?
    @State private var dragTranslation: CGFloat = 0
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var dragStartFrame: CGRect?

    private var rules: [ShuntRule] { dragOrder ?? vm.displayRules }
    private var isDark: Bool { colorScheme == .dark }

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
            .scrollContentBackground(.hidden)
            .coordinateSpace(name: "shuntList")
            .scrollDisabled(draggingID != nil)
            .overlay(alignment: .topLeading) { dragFloatingBox }
            .onPreferenceChange(RowFrameKey.self) { rowFrames = $0 }
            .background(pageBackground.ignoresSafeArea())
            .environment(\.editMode, $editMode)
            .navigationTitle("高级分流")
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

    /// 深色：近黑青底 + 顶部青色辉光；浅色：浅灰青底
    private var pageBackground: some View {
        ZStack {
            Color.fancyBackground
            if isDark {
                RadialGradient(
                    colors: [Color.fancyAccent.opacity(0.16), .clear],
                    center: .top, startRadius: 0, endRadius: 420
                )
            }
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
                       tint: Color.fancyAccent.opacity(isDark ? 0.14 : 0.10),
                       fallback: Color.fancyCard)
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
                        .font(.subheadline.weight(.semibold))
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
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
                            .foregroundStyle(.secondary)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassCard(cornerRadius: 12,
                   tint: Color.fancyAccent.opacity(isDark ? 0.08 : 0.05),
                   fallback: Color.fancyCard)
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
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 16)
                        .plainRow()
                }
            } else {
                columnHeaders
                    .plainRow()
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    ruleWireRow(index: index, rule: rule, isLast: false)
                        .plainRow()
                        .background(GeometryReader { geo in
                            Color.clear.preference(
                                key: RowFrameKey.self,
                                value: [rule.id: geo.frame(in: .named("shuntList"))])
                        })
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
                .moveDisabled(true)
                fallbackWireRow
                    .plainRow()
            }

            Button {
                addingRule = true
            } label: {
                Label("添加规则", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.fancyAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .glassCard(cornerRadius: 12,
                       tint: Color.fancyAccent.opacity(isDark ? 0.16 : 0.12),
                       fallback: Color.fancyAccent.opacity(0.15))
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
                         ? Color.fancyAccent : Color.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassCapsule(tint: Color.fancyAccent.opacity(
            highlighted || checked == true ? (isDark ? 0.18 : 0.14) : 0.05))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var columnHeaders: some View {
        HStack(spacing: 0) {
            Text("Xray 匹配规则")
                .frame(width: 118, alignment: .leading)
                .padding(.leading, 18)
            Spacer(minLength: 0)
            Text("Xray 出站")
                .frame(width: 136, alignment: .trailing)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.top, 2)
    }

    // MARK: - 双栏行：左规则盒 — 彩色虚线 — 右出站盒，左侧竖虚线总线

    private func ruleWireRow(index: Int, rule: ShuntRule, isLast: Bool) -> some View {
        let color = rule.enabled ? wireColor(index) : Color.gray
        let isDragging = draggingID == rule.id
        return HStack(spacing: 0) {
            busColumn(color: color, isLast: isLast)
            // 被拖的规则盒原位留虚线占位，浮层单独跟随手指
            Group {
                if isDragging {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(color.opacity(0.5),
                                      style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .frame(height: 52)
                } else {
                    ruleBox(index: index, rule: rule, color: color)
                }
            }
            .frame(width: 118)
            .contentShape(Rectangle())
            .gesture(dragGesture(for: rule))
            wire(color: color)
            outboundBox(target: rule.target, color: color,
                        badge: nil, dimmed: !rule.enabled)
                .frame(width: 136)
        }
        .opacity(rule.enabled ? 1 : 0.55)
    }

    // MARK: - 自定义拖拽排序（只抬规则方块）

    /// 浮层：被拖规则盒的副本，定位在原行位置 + 手指位移
    @ViewBuilder
    private var dragFloatingBox: some View {
        if let id = draggingID,
           let index = rules.firstIndex(where: { $0.id == id }),
           let frame = dragStartFrame {
            let rule = rules[index]
            let color = rule.enabled ? wireColor(index) : Color.gray
            ruleBox(index: index, rule: rule, color: color)
                .frame(width: 118)
                .scaleEffect(1.04)
                .shadow(color: color.opacity(0.45), radius: 10, y: 4)
                .offset(x: frame.minX + 18,
                        y: frame.minY + (frame.height - 52) / 2 + dragTranslation)
                .allowsHitTesting(false)
        }
    }

    private func dragGesture(for rule: ShuntRule) -> some Gesture {
        // 排序模式直接拖；普通模式长按 0.3s 后拖（点按编辑/滑动操作不受影响）
        let press = LongPressGesture(minimumDuration: editMode.isEditing ? 0.05 : 0.3)
        let drag = DragGesture(minimumDistance: 0, coordinateSpace: .named("shuntList"))
        return press.sequenced(before: drag)
            .onChanged { value in
                guard case .second(true, let dragValue?) = value else { return }
                if draggingID == nil {
                    guard rules.count > 1, !vm.isDraftBusy else { return }
                    draggingID = rule.id
                    dragStartFrame = rowFrames[rule.id]
                    dragOrder = rules
                    dragTranslation = 0
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
                guard draggingID == rule.id else { return }
                dragTranslation = dragValue.translation.height
                updateDragTarget(ruleID: rule.id)
            }
            .onEnded { _ in
                guard draggingID == rule.id else { return }
                if let order = dragOrder,
                   order.map(\.id) != vm.displayRules.map(\.id) {
                    vm.draftReorderRules(order)
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    draggingID = nil
                    dragStartFrame = nil
                    dragOrder = nil
                    dragTranslation = 0
                }
            }
    }

    /// 拖动中心越过相邻行中心时，预览顺序实时让位
    private func updateDragTarget(ruleID: String) {
        guard var order = dragOrder,
              let from = order.firstIndex(where: { $0.id == ruleID }),
              let frame = dragStartFrame else { return }
        let centerY = frame.midY + dragTranslation
        var target = from
        for (i, r) in order.enumerated() where r.id != ruleID {
            guard let f = rowFrames[r.id] else { continue }
            if i < from, centerY < f.midY { target = min(target, i) }
            if i > from, centerY > f.midY { target = max(target, i) }
        }
        guard target != from else { return }
        let moved = order.remove(at: from)
        order.insert(moved, at: target)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            dragOrder = order
        }
    }

    private var fallbackWireRow: some View {
        let color = Color(red: 1.00, green: 0.83, blue: 0.48)
        return HStack(spacing: 0) {
            busColumn(color: color, isLast: true)
            HStack(spacing: 5) {
                Image(systemName: "shippingbox")
                    .font(.caption2)
                Text("剩余流量")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .frame(width: 118, height: 44, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(color.opacity(0.55),
                                  style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            wire(color: color)
            Button {
                showFallbackPicker = true
            } label: {
                outboundBox(target: vm.displayFallback, color: color,
                            badge: "兜底", dimmed: false)
            }
            .buttonStyle(.plain)
            .disabled(vm.isDraftBusy || vm.shunt == nil)
            .frame(width: 136)
        }
        .opacity(editMode.isEditing ? 0.35 : 1)
        .animation(.easeInOut(duration: 0.2), value: editMode.isEditing)
    }

    /// 左侧竖虚线总线：圆点对齐行中心，虚线上下贯通相邻行
    private func busColumn(color: Color, isLast: Bool) -> some View {
        ZStack {
            VStack(spacing: 0) {
                DashedLine(vertical: true)
                    .stroke(Color.fancyAccent.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                    .frame(width: 1.2)
                    .frame(maxHeight: .infinity)
                if isLast {
                    Color.clear.frame(height: 22)
                } else {
                    DashedLine(vertical: true)
                        .stroke(Color.fancyAccent.opacity(0.45),
                                style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                        .frame(width: 1.2)
                        .frame(maxHeight: .infinity)
                }
            }
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .shadow(color: color.opacity(isDark ? 0.9 : 0.4), radius: 4)
        }
        .frame(width: 18, height: 58)
    }

    /// 中间彩色虚线：两端圆点，尽量长（方块已收窄）
    private func wire(color: Color) -> some View {
        ZStack {
            DashedLine(vertical: false)
                .stroke(color.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
                .frame(height: 1.6)
                .shadow(color: color.opacity(isDark ? 0.8 : 0.3), radius: 3)
            HStack {
                Circle().fill(color).frame(width: 5, height: 5)
                Spacer()
                Circle().fill(color).frame(width: 5, height: 5)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 3)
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(editMode.isEditing || vm.isDraftBusy)

            HStack(spacing: 10) {
                if rule.isLocalNew {
                    pill("未保存", color: .orange)
                }
                Spacer(minLength: 0)
                if editMode.isEditing {
                    Image(systemName: "line.3.horizontal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
            .disabled(vm.isDraftBusy || editMode.isEditing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(height: 52)
        .glassCard(cornerRadius: 10,
                   tint: color.opacity(isDark ? 0.12 : 0.08),
                   fallback: Color.fancyCard)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(color.opacity(isDark ? 0.45 : 0.35), lineWidth: 1)
        )
        .shadow(color: color.opacity(isDark ? 0.30 : 0.10), radius: 6)
    }

    private func opButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 右盒：出站名（可两行全显不省略）+ 流量/延迟一行
    private func outboundBox(target: ShuntTarget?, color: Color,
                             badge: String?, dimmed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                    .padding(.top, 4)
                    .shadow(color: color.opacity(isDark ? 0.9 : 0.4), radius: 3)
                Text(target?.displayName ?? "—")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 5) {
                if let target, target.uplink != nil || target.downlink != nil {
                    Text("↑\(formatBytesCompact(target.uplink)) ↓\(formatBytesCompact(target.downlink))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(color.opacity(0.16), in: Capsule())
                        .fixedSize()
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
            .padding(.leading, 10)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(minHeight: 52, alignment: .leading)
        .glassCard(cornerRadius: 10,
                   tint: color.opacity(isDark ? 0.12 : 0.08),
                   fallback: Color.fancyCard)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(color.opacity(isDark ? 0.45 : 0.35), lineWidth: 1)
        )
        .shadow(color: color.opacity(isDark ? 0.30 : 0.10), radius: 6)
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
                .foregroundStyle(.primary)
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

/// 规则行在 List 坐标系中的位置（拖拽浮层定位/让位判定）
struct RowFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect],
                       nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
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
