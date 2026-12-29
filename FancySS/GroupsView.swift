import SwiftUI

/// 虚拟节点（策略组）列表：新建/编辑/左滑删除。
/// 保存即提交到路由器，行内/页内动画按接口 apply 区分热重载与重启。
struct GroupsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var isLoading = false
    @State private var loadError: String?
    @State private var editing: NodeGroup?
    @State private var adding = false
    @State private var toDelete: NodeGroup?
    @State private var deleteConflict: DeleteConflictState?
    @State private var deletingID: String?

    private struct DeleteConflictState: Identifiable {
        let group: NodeGroup
        let conflict: ReferenceConflict
        var id: String { group.id }
    }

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
            if isLoading && vm.groups.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载虚拟节点…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
                .cardRow()
            }
            if !isLoading && loadError == nil && vm.groups.isEmpty {
                VStack(spacing: 8) {
                    Text("暂无虚拟节点")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("把几个节点组成策略组（自动容灾/最低延迟等），\n再在分流规则或兜底里选它作出站。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 32)
                .cardRow()
            }
            ForEach(vm.groups) { group in
                groupRow(group)
                    .cardRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            toDelete = group
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .disabled(deletingID != nil)
                        Button {
                            editing = group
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
        .navigationTitle("虚拟节点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    adding = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建虚拟节点")
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $editing) { group in
            GroupEditorView(settings: settings, vm: vm, group: group)
        }
        .sheet(isPresented: $adding) {
            GroupEditorView(settings: settings, vm: vm, group: nil)
        }
        .confirmationDialog(
            "删除这个虚拟节点？",
            isPresented: Binding(
                get: { toDelete != nil },
                set: { if !$0 { toDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let group = toDelete {
                Button("删除「\(group.name)」", role: .destructive) {
                    toDelete = nil
                    Task { await delete(group, force: false) }
                }
            }
            Button("取消", role: .cancel) { toDelete = nil }
        } message: {
            Text("引用它的分流规则/兜底会受影响；如仍被引用，路由器会提示。")
        }
        .confirmationDialog(
            "虚拟节点仍被引用",
            isPresented: Binding(
                get: { deleteConflict != nil },
                set: { if !$0 { deleteConflict = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let state = deleteConflict {
                Button("强制删除「\(state.group.name)」", role: .destructive) {
                    deleteConflict = nil
                    Task { await delete(state.group, force: true) }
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
        lines.append("强制删除后，引用它的规则/兜底将改走默认出站（以路由器处理为准）。")
        return lines.joined(separator: "\n\n")
    }

    private func groupRow(_ group: NodeGroup) -> some View {
        Button {
            editing = group
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .foregroundStyle(Color.fancyAccent)
                    Text(group.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if deletingID == group.id {
                        ProgressView().controlSize(.small)
                    } else {
                        TagPill(text: group.strategyLabel ?? GroupStrategy.label(for: group.strategy))
                    }
                }
                FlowLayout(spacing: 8, lineSpacing: 6) {
                    TagPill(text: "\(group.memberCount) 个成员", color: .gray)
                    if let healthy = group.healthyCount {
                        TagPill(text: "健康 \(healthy)/\(group.memberCount)",
                                color: healthy > 0 ? .fancyAccent : .orange)
                    }
                    if let current = currentMemberText(group) {
                        TagPill(text: "当前 → \(current)", color: .fancyAccent)
                    }
                    if group.isMain {
                        TagPill(text: "主节点", color: .orange)
                    }
                }
                if !group.memberIDs.isEmpty {
                    Text(memberNamesText(group))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 当前成员：优先接口给的名字，其次按 id 在节点列表里找
    private func currentMemberText(_ group: NodeGroup) -> String? {
        if let name = group.currentName, !name.isEmpty { return name }
        if let id = group.currentID,
           let node = vm.nodes.first(where: { $0.id == id }) {
            return node.name
        }
        return nil
    }

    private func memberNamesText(_ group: NodeGroup) -> String {
        group.memberIDs.map { id in
            group.members.first(where: { $0.id == id })?.name
                ?? vm.nodes.first(where: { $0.id == id })?.name ?? id
        }.joined(separator: "、")
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await vm.loadGroups(using: settings.client)
            if vm.nodes.isEmpty, let fresh = try? await settings.client.nodes() {
                vm.nodes = fresh
            }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func delete(_ group: NodeGroup, force: Bool) async {
        deletingID = group.id
        defer { deletingID = nil }
        do {
            if let conflict = try await settings.client.deleteGroup(id: group.id,
                                                                     force: force) {
                deleteConflict = DeleteConflictState(group: group, conflict: conflict)
                return
            }
            vm.groups.removeAll { $0.id == group.id }
            await load()
            vm.showToast("已删除「\(group.name)」")
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - 虚拟节点新建 / 编辑

struct GroupEditorView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    /// nil = 新建
    let group: NodeGroup?
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var strategy: String
    @State private var selectedIDs: Set<String>
    /// manual 策略选定的成员 id（空 = 保存时取第一个成员）
    @State private var manualMemberID: String
    @State private var searchText = ""
    @State private var isSaving = false
    @State private var savingText: String?
    @State private var errorMessage: String?

    init(settings: SettingsStore, vm: AppViewModel, group: NodeGroup?) {
        _settings = ObservedObject(wrappedValue: settings)
        _vm = ObservedObject(wrappedValue: vm)
        self.group = group
        _name = State(initialValue: group?.name ?? "")
        _strategy = State(initialValue: group?.strategy ?? GroupStrategy.leastLoad.rawValue)
        _selectedIDs = State(initialValue: Set(group?.memberIDs ?? []))
        _manualMemberID = State(initialValue: group?.selectedMemberID ?? "")
    }

    /// manual 可选成员：已勾选的节点（按节点列表顺序）+ 未知成员
    private var manualOptions: [TargetOption] {
        var options = vm.nodes
            .filter { selectedIDs.contains($0.id) }
            .map { TargetOption(id: $0.id, name: $0.name) }
        for id in orphanIDs {
            let name = group?.members.first(where: { $0.id == id })?.name
            options.append(TargetOption(
                id: id, name: (name?.isEmpty == false) ? (name ?? id) : id))
        }
        return options
    }

    private var filteredNodes: [Node] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return vm.nodes }
        return vm.nodes.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// 已选但不在节点列表里的成员（节点已删等），保留展示免得保存时丢掉
    private var orphanIDs: [String] {
        selectedIDs.filter { id in !vm.nodes.contains(where: { $0.id == id }) }
            .sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("例如：香港自动", text: $name)
                        .autocorrectionDisabled()
                }

                Section {
                    // 接口策略值不在已知五种里时补一项，保存时原样带回不丢
                    if GroupStrategy(rawValue: strategy) == nil {
                        strategyRow(rawValue: strategy,
                                    label: GroupStrategy.label(for: strategy),
                                    detail: "当前策略（接口返回值）")
                    }
                    ForEach(GroupStrategy.allCases) { item in
                        strategyRow(rawValue: item.rawValue,
                                    label: item.label, detail: item.detail)
                    }
                } header: {
                    Text("策略")
                }

                if strategy == GroupStrategy.manual.rawValue {
                    Section {
                        Picker("选定成员", selection: $manualMemberID) {
                            Text("第一个成员").tag("")
                            ForEach(manualOptions) { option in
                                Text(option.name).tag(option.id)
                            }
                        }
                    } header: {
                        Text("手动选择")
                    } footer: {
                        Text("固定走选定的成员；成员在下方勾选后这里才能选。")
                    }
                }

                if let group, let current = currentText(group) {
                    Section {
                        LabeledContent("当前成员", value: current)
                    }
                }

                Section {
                    if vm.nodes.count > 8 {
                        TextField("搜索节点", text: $searchText)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                    ForEach(orphanIDs, id: \.self) { id in
                        memberRow(id: id, name: "未知节点（\(id)）", latencyMs: nil)
                    }
                    ForEach(filteredNodes) { node in
                        memberRow(id: node.id, name: node.name,
                                  latencyMs: node.latencyMs)
                    }
                    if vm.nodes.isEmpty {
                        Text("节点列表为空，先去节点页刷新或添加节点")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    HStack(spacing: 8) {
                        Text("成员")
                        TagPill(text: "已选 \(selectedIDs.count)", color: .gray)
                    }
                    .textCase(nil)
                } footer: {
                    Text("至少选一个成员。保存后立即提交到路由器，热重载或重启以接口返回为准。")
                }

                if let savingText {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(savingText).font(.footnote)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .disabled(isSaving)
            .navigationTitle(group == nil ? "新建虚拟节点" : "编辑虚拟节点")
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
            .task {
                // 成员多选需要节点列表，进页时静默补拉一次
                if vm.nodes.isEmpty {
                    await vm.refreshNodes(using: settings.client)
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

    private func currentText(_ group: NodeGroup) -> String? {
        if let name = group.currentName, !name.isEmpty { return name }
        if let id = group.currentID,
           let node = vm.nodes.first(where: { $0.id == id }) {
            return node.name
        }
        return nil
    }

    private func strategyRow(rawValue: String, label: String, detail: String) -> some View {
        Button {
            strategy = rawValue
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: strategy == rawValue
                      ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(strategy == rawValue
                                     ? Color.fancyAccent : Color.gray)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func memberRow(id: String, name: String, latencyMs: Int?) -> some View {
        let selected = selectedIDs.contains(id)
        return Button {
            if selected {
                selectedIDs.remove(id)
            } else {
                selectedIDs.insert(id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.fancyAccent : Color.gray)
                Text(name)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let latencyMs {
                    Text("\(latencyMs) ms")
                        .font(.subheadline)
                        .foregroundStyle(latencyColor(latencyMs))
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() async {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        if trimmedName.isEmpty {
            errorMessage = "名称不能为空"
            return
        }
        if selectedIDs.isEmpty {
            errorMessage = "至少选择一个成员节点"
            return
        }
        // 成员顺序：按节点列表顺序，未知成员排最后（自动容灾/轮询的顺序有意义）
        let ordered = vm.nodes.map(\.id).filter { selectedIDs.contains($0) }
            + orphanIDs
        let manualSelected = strategy == GroupStrategy.manual.rawValue
            ? (ordered.contains(manualMemberID) ? manualMemberID : ordered.first)
            : nil
        let saving = NodeGroup(
            id: group?.id ?? "local-\(UUID().uuidString)",
            groupID: group?.groupID ?? "",
            name: trimmedName,
            strategy: strategy,
            members: group?.members ?? [],
            memberIDs: ordered,
            selectedMemberID: manualSelected,
            activeMemberID: group?.activeMemberID,
            activeMemberName: group?.activeMemberName,
            activeDelayMs: group?.activeDelayMs,
            healthyCount: group?.healthyCount,
            isMain: group?.isMain ?? false)
        isSaving = true
        savingText = "正在保存…"
        defer {
            isSaving = false
            savingText = nil
        }
        do {
            let resp = try await settings.client.saveGroup(saving)
            // 按接口 apply 区分动画文案：重启类多停留一会儿再关页
            switch resp.apply {
            case "restart":
                savingText = "正在重启插件…"
                try? await Task.sleep(nanoseconds: 800_000_000)
                vm.showToast("虚拟节点已保存（全重启）")
            case "none":
                vm.showToast("虚拟节点已保存")
            default:
                savingText = "正在热重载…"
                try? await Task.sleep(nanoseconds: 400_000_000)
                vm.showToast("虚拟节点已保存（热重载）")
            }
            try? await vm.loadGroups(using: settings.client)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
