import SwiftUI

struct NodesView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @State private var pendingNode: Node?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let error = vm.errorMessage {
                        ErrorBanner(message: error)
                    }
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
                        .disabled(vm.busyMessage != nil || vm.nodes.isEmpty)
                    }

                    if vm.nodes.isEmpty && !vm.isLoading {
                        Text("暂无节点，下拉刷新试试")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 32)
                    }

                    ForEach(vm.nodes) { node in
                        nodeRow(node)
                    }
                }
                .padding(16)
            }
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("节点")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.refreshNodes(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable { await vm.refreshNodes(using: settings.client) }
            .task { await vm.refreshNodes(using: settings.client) }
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
        }
    }

    private func nodeRow(_ node: Node) -> some View {
        HStack(spacing: 10) {
            Image(systemName: node.current ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(node.current ? Color.fancyAccent : Color.gray)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.body)
                    .lineLimit(1)
                if node.current {
                    Text("当前使用")
                        .font(.caption2)
                        .foregroundStyle(Color.fancyAccent)
                }
            }
            Spacer()
            Text(node.latencyMs.map { "\($0) ms" } ?? "—")
                .font(.subheadline)
                .foregroundStyle(latencyColor(node.latencyMs))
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
            if !node.current && vm.busyMessage == nil {
                pendingNode = node
            }
        }
    }
}
