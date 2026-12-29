import SwiftUI

struct NodesView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @State private var pendingNode: Node?
    @State private var addingNode = false
    @State private var nodeToDelete: Node?
    /// 删除被引用（409）：展示引用列表，确认后强制删除
    @State private var deleteConflict: DeleteConflictState?
    @State private var deletingID: String?
    /// 管理卡跳转目标：用 Button + navigationDestination，不用 List 里的
    /// NavigationLink（系统 chevron 会被 List 放在自绘卡片外、卡宽也被压缩）
    @State private var manageDestination: ManageDestination?

    private enum ManageDestination: Hashable {
        case subscriptions
        case groups
    }

    private struct DeleteConflictState: Identifiable {
        let node: Node
        let conflict: ReferenceConflict
        var id: String { node.id }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error = vm.errorMessage {
                    ErrorBanner(message: error)
                        .cardRow()
                }
                manageSection
                nodesSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("节点")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        addingNode = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加节点")
                    Button {
                        Task { await vm.refreshNodes(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新")
                }
            }
            .refreshable { await vm.refreshNodes(using: settings.client) }
            .task { await vm.refreshNodes(using: settings.client) }
            .navigationDestination(item: $manageDestination) { destination in
                switch destination {
                case .subscriptions:
                    SubscriptionsView(settings: settings, vm: vm)
                case .groups:
                    GroupsView(settings: settings, vm: vm)
                }
            }
            .sheet(isPresented: $addingNode) {
                AddNodeView(settings: settings, vm: vm)
            }
            .confirmationDialog(
                "切换到该节点？",
                isPresented: Binding(
                    get: { pendingNode != nil },
                    set: { if !$0 { pendingNode = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let node = pendingNode {
                    Button("切换到 \(node.name)") {
                        pendingNode = nil
                        Task { await vm.switchTo(node, using: settings.client) }
                    }
                }
                Button("取消", role: .cancel) { pendingNode = nil }
            }
            .confirmationDialog(
                "删除这个节点？",
                isPresented: Binding(
                    get: { nodeToDelete != nil },
                    set: { if !$0 { nodeToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let node = nodeToDelete {
                    Button("删除「\(node.name)」", role: .destructive) {
                        nodeToDelete = nil
                        Task { await delete(node, force: false) }
                    }
                }
                Button("取消", role: .cancel) { nodeToDelete = nil }
            } message: {
                Text(nodeToDelete?.current == true
                     ? "这是当前使用的主节点，删除后需要重新选一个。"
                     : "删除后不可恢复；订阅下次更新时可能重新导入。")
            }
            .confirmationDialog(
                "节点仍被引用",
                isPresented: Binding(
                    get: { deleteConflict != nil },
                    set: { if !$0 { deleteConflict = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let state = deleteConflict {
                    Button("强制删除「\(state.node.name)」", role: .destructive) {
                        deleteConflict = nil
                        Task { await delete(state.node, force: true) }
                    }
                }
                Button("取消", role: .cancel) { deleteConflict = nil }
            } message: {
                Text(conflictMessage)
            }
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

    // MARK: - 管理入口

    @ViewBuilder
    private var manageSection: some View {
        Section {
            Button {
                addingNode = true
            } label: {
                manageRow(icon: "plus.circle.fill", title: "添加节点",
                          subtitle: "粘贴分享链接导入")
            }
            .buttonStyle(.plain)
            .cardRow()
            Button {
                manageDestination = .subscriptions
            } label: {
                manageRow(icon: "arrow.down.circle.fill", title: "订阅管理",
                          subtitle: vm.subscriptions.isEmpty
                            ? "增删订阅、排除关键词、更新"
                            : "\(vm.subscriptions.count) 个订阅")
            }
            .buttonStyle(.plain)
            .cardRow()
            Button {
                manageDestination = .groups
            } label: {
                manageRow(icon: "square.stack.3d.up.fill", title: "虚拟节点",
                          subtitle: vm.groups.isEmpty
                            ? "策略组：自动容灾 / 最低延迟等"
                            : "\(vm.groups.count) 个策略组")
            }
            .buttonStyle(.plain)
            .cardRow()
        } header: {
            sectionHeader("管理")
        }
    }

    private func manageRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(Color.fancyAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 14)
        .contentShape(Rectangle())
    }

    // MARK: - 节点列表

    @ViewBuilder
    private var nodesSection: some View {
        Section {
            HStack {
                Text("\(vm.nodes.count) 个节点")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await vm.pingAll(using: settings.client) }
                } label: {
                    Label("全部测速", systemImage: "bolt.horizontal")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.fancyAccent)
                .disabled(vm.busyMessage != nil || vm.nodes.isEmpty)
            }
            .cardRow()

            if vm.nodes.isEmpty && !vm.isLoading {
                Text("暂无节点，点上方「添加节点」粘贴分享链接，或去订阅管理更新")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 32)
                    .cardRow()
            }

            ForEach(vm.nodes) { node in
                nodeRow(node)
                    .cardRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            nodeToDelete = node
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                        .disabled(deletingID != nil)
                    }
            }
        } header: {
            sectionHeader("全部节点")
        }
    }

    private func nodeRow(_ node: Node) -> some View {
        HStack(spacing: 10) {
            Image(systemName: node.current ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(node.current ? Color.fancyAccent : Color.gray)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.body)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if node.current {
                    Text("当前使用")
                        .font(.caption2)
                        .foregroundStyle(Color.fancyAccent)
                }
            }
            Spacer(minLength: 8)
            if deletingID == node.id {
                ProgressView().controlSize(.small)
            } else {
                Text(node.latencyMs.map { "\($0) ms" } ?? "—")
                    .font(.subheadline)
                    .foregroundStyle(latencyColor(node.latencyMs))
                    .fixedSize()
                Button {
                    Task { await vm.ping(node, using: settings.client) }
                } label: {
                    Image(systemName: "bolt")
                        .padding(6)
                }
                .buttonStyle(.borderless)
                .disabled(vm.busyMessage != nil)
                .accessibilityLabel("测速 \(node.name)")
            }
        }
        .padding(14)
        .glassCard(
            cornerRadius: 12,
            tint: node.current ? Color.fancyAccent.opacity(0.35) : Color.fancyCard.opacity(0.45),
            fallback: node.current ? Color.fancyAccent.opacity(0.14) : Color.fancyCard
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(node.current ? Color.fancyAccent.opacity(0.6) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if !node.current && vm.busyMessage == nil && deletingID == nil {
                pendingNode = node
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
    }

    // MARK: - 删除（409 引用确认后强制删）

    private func delete(_ node: Node, force: Bool) async {
        deletingID = node.id
        defer { deletingID = nil }
        do {
            if let conflict = try await settings.client.deleteNode(id: node.id,
                                                                   force: force) {
                // 仍被引用：弹引用列表让用户确认强制删除
                deleteConflict = DeleteConflictState(node: node, conflict: conflict)
                return
            }
            vm.nodes.removeAll { $0.id == node.id }
            await vm.refreshNodes(using: settings.client)
            vm.showToast("已删除「\(node.name)」")
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
        }
    }
}
