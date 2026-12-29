import SwiftUI

/// 详细状态页（GET /api/detail）：概览 / 诊断 checks / 进程端口 / DNS。
/// 接口字段全部容错解码，缺失的项不显示或显示「接口未返回」。
struct DetailView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    var body: some View {
        List {
            if let error = vm.detailError, vm.detail == nil {
                ErrorBanner(message: error)
                    .cardRow()
                Button("重试") {
                    Task { await vm.refreshDetail(using: settings.client) }
                }
                .cardRow()
            }
            if vm.detail == nil && vm.detailError == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载详细状态…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
                .cardRow()
            }
            if let detail = vm.detail {
                overviewSection(detail)
                checksSection(detail)
                portsSection(detail)
                dnsSection(detail)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.fancyBackground.ignoresSafeArea())
        .navigationTitle("详细状态")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await vm.refreshDetail(using: settings.client) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(vm.detailLoading)
                .accessibilityLabel("刷新")
            }
        }
        .refreshable { await vm.refreshDetail(using: settings.client) }
        .task { await vm.refreshDetail(using: settings.client) }
    }

    // MARK: - 概览

    @ViewBuilder
    private func overviewSection(_ detail: DetailResponse) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                infoRow("插件版本", detail.version)
                infoRow("模式", detail.mode)
                infoRow("状态", detail.running ? "运行中" : "已停止",
                        valueColor: detail.running ? .fancyAccent : .secondary)
                infoRow("运行时长", detail.uptimeSec.map { formatUptime($0) })
                infoRow("Xray 版本", detail.xray?.version)
                infoRow("Xray PID", detail.xray?.pid.map(String.init))
                infoRow("Xray 内存", xrayMemoryText(detail))
                infoRow("节点", nodesText(detail))
                infoRow("分流规则", detail.shunt?.ruleCount.map { "\($0) 条" })
                infoRow("设备分流组", detail.shunt?.deviceGroupCount.map { "\($0) 组" })
                infoRow("兜底出站", detail.shunt?.fallbackName, isLast: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("概览")
        }
    }

    private func xrayMemoryText(_ detail: DetailResponse) -> String? {
        if let text = detail.xray?.memoryText, !text.isEmpty { return text }
        if let kb = detail.xray?.memoryRSSKB { return formatBytes(kb * 1024) }
        return nil
    }

    private func nodesText(_ detail: DetailResponse) -> String? {
        guard let nodes = detail.nodes else { return nil }
        var parts: [String] = []
        if let total = nodes.total { parts.append("共 \(total) 个") }
        if let current = nodes.currentName, !current.isEmpty {
            parts.append("当前 \(current)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 概览行：值缺失时整行不显示（isLast 控制分隔线，缺失行不影响视觉）
    @ViewBuilder
    private func infoRow(_ label: String, _ value: String?,
                         valueColor: Color = .primary, isLast: Bool = false) -> some View {
        if let value, !value.isEmpty {
            HStack(spacing: 12) {
                Text(label)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 12)
                Text(value)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(valueColor)
                    .multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 8)
            if !isLast {
                Divider()
            }
        }
    }

    // MARK: - 诊断

    @ViewBuilder
    private func checksSection(_ detail: DetailResponse) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                if detail.checks.isEmpty {
                    Text("接口未返回诊断项")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                } else {
                    ForEach(Array(detail.checks.enumerated()), id: \.element.id) { index, check in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: check.ok
                                  ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(check.ok ? Color.fancyAccent : Color.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.name)
                                    .font(.subheadline.weight(.medium))
                                if !check.detail.isEmpty {
                                    Text(check.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 8)
                        if index < detail.checks.count - 1 {
                            Divider()
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("诊断")
        }
    }

    // MARK: - 进程 / 端口

    @ViewBuilder
    private func portsSection(_ detail: DetailResponse) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                if detail.ports.isEmpty {
                    Text("接口未返回端口信息")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                } else {
                    ForEach(Array(detail.ports.enumerated()), id: \.element.id) { index, port in
                        HStack(spacing: 10) {
                            Text(port.proto.isEmpty ? "\(port.port)" : "\(port.port)/\(port.proto)")
                                .font(.subheadline.monospaced().weight(.medium))
                                .frame(minWidth: 92, alignment: .leading)
                            Text(port.process.isEmpty ? "—" : port.process)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(port.listening ? "监听中" : "未监听")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(port.listening ? Color.fancyAccent : Color.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((port.listening ? Color.fancyAccent : Color.orange)
                                    .opacity(0.15), in: Capsule())
                        }
                        .padding(.vertical, 8)
                        if index < detail.ports.count - 1 {
                            Divider()
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("进程 / 端口")
        }
    }

    // MARK: - DNS

    @ViewBuilder
    private func dnsSection(_ detail: DetailResponse) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                if let dns = detail.dns {
                    if let mode = dns.mode, !mode.isEmpty {
                        dnsRow(label: "模式", values: [mode])
                    }
                    dnsRow(label: "国内 DNS", values: dns.china)
                    dnsRow(label: "可信 DNS", values: dns.trust)
                } else {
                    Text("接口未返回 DNS 信息")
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

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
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
