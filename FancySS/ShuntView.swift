import SwiftUI

/// 节点选择用途：改某条规则目标，或改兜底
enum NodePickPurpose: Identifiable {
    case rule(ShuntRule)
    case fallback

    var id: String {
        switch self {
        case .rule(let rule): return "rule-\(rule.id)"
        case .fallback: return "fallback"
        }
    }

    var title: String {
        switch self {
        case .rule(let rule): return "「\(rule.name)」的目标"
        case .fallback: return "兜底节点"
        }
    }

    var currentID: String? {
        switch self {
        case .rule(let rule): return rule.target.id
        case .fallback: return nil
        }
    }
}

struct ShuntView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @State private var pickPurpose: NodePickPurpose?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let error = vm.errorMessage {
                        ErrorBanner(message: error)
                    }
                    rulesSection
                    fallbackSection
                    dnsSection
                }
                .padding(16)
            }
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("分流")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.refreshShunt(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable { await vm.refreshShunt(using: settings.client) }
            .task { await vm.refreshShunt(using: settings.client) }
            .sheet(item: $pickPurpose) { purpose in
                NodePickerView(
                    title: purpose.title,
                    nodes: vm.nodes,
                    currentID: purpose.currentID ?? vm.shunt?.fallback?.id,
                    includeDirect: {
                        if case .rule = purpose { return true }
                        return false
                    }()
                ) { nodeID, nodeName in
                    pickPurpose = nil
                    Task {
                        switch purpose {
                        case .rule(let rule):
                            await vm.shuntSetTarget(rule: rule, nodeID: nodeID,
                                                    nodeName: nodeName, using: settings.client)
                        case .fallback:
                            await vm.shuntSetFallback(nodeID: nodeID,
                                                      nodeName: nodeName, using: settings.client)
                        }
                    }
                }
            }
        }
    }

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("分流规则")
                .font(.headline)

            if let rules = vm.shunt?.rules, !rules.isEmpty {
                ForEach(rules) { rule in
                    ruleRow(rule)
                }
            } else if !vm.isLoading {
                Text("暂无规则，下拉刷新试试")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
            }
        }
    }

    private func ruleRow(_ rule: ShuntRule) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(rule.name)
                    .font(.body)
                    .lineLimit(1)
                Button {
                    pickPurpose = .rule(rule)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.caption)
                        Text(rule.target.name.isEmpty ? rule.target.id : rule.target.name)
                            .font(.subheadline)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(Color.fancyAccent)
                }
                .buttonStyle(.plain)
                .disabled(vm.busyMessage != nil)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { rule.enabled },
                set: { newValue in
                    Task { await vm.shuntToggle(rule: rule, enabled: newValue, using: settings.client) }
                }
            ))
            .labelsHidden()
            .tint(.fancyAccent)
            .disabled(vm.busyMessage != nil)
        }
        .padding(14)
        .background(Color.fancyCard, in: RoundedRectangle(cornerRadius: 12))
        .opacity(rule.enabled ? 1 : 0.55)
    }

    private var fallbackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("兜底（剩余流量）")
                .font(.headline)
            Button {
                pickPurpose = .fallback
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.branch")
                        .foregroundStyle(Color.fancyAccent)
                    Text(vm.shunt?.fallback?.name ?? "—")
                        .font(.body)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color.fancyCard, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(vm.busyMessage != nil || vm.shunt == nil)
        }
    }

    private var dnsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DNS")
                .font(.headline)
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
            .background(Color.fancyCard, in: RoundedRectangle(cornerRadius: 12))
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
}

struct NodePickerView: View {
    let title: String
    let nodes: [Node]
    let currentID: String?
    let includeDirect: Bool
    let onPick: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if includeDirect {
                    pickRow(id: "direct", name: "直连", latencyMs: nil)
                }
                ForEach(nodes) { node in
                    pickRow(id: node.id, name: node.name, latencyMs: node.latencyMs)
                }
                if nodes.isEmpty {
                    Text("暂无节点，先去节点页刷新")
                        .foregroundStyle(.secondary)
                }
            }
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

    private func pickRow(id: String, name: String, latencyMs: Int?) -> some View {
        Button {
            onPick(id, name)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: id == currentID ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(id == currentID ? Color.fancyAccent : Color.gray)
                Text(name)
                    .lineLimit(1)
                Spacer()
                if let latencyMs {
                    Text("\(latencyMs) ms")
                        .font(.subheadline)
                        .foregroundStyle(latencyColor(latencyMs))
                }
            }
        }
        .buttonStyle(.plain)
    }
}
