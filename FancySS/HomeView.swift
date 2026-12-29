import SwiftUI

struct HomeView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @State private var confirmRestart = false
    @State private var confirmSubscribe = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusCard
                    if let error = vm.errorMessage {
                        ErrorBanner(message: error)
                    }
                    trafficCard
                    detailLink
                    actionsCard
                }
                .padding(16)
            }
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("FancySS")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.refreshHome(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable { await vm.refreshHome(using: settings.client) }
            .task { await vm.refreshHome(using: settings.client) }
            .confirmationDialog("重启 fancyss 插件？", isPresented: $confirmRestart, titleVisibility: .visible) {
                Button("重启", role: .destructive) {
                    Task { await vm.restart(using: settings.client) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("重启期间代理会短暂中断")
            }
            .confirmationDialog("更新订阅？", isPresented: $confirmSubscribe, titleVisibility: .visible) {
                Button("更新") {
                    Task { await vm.subscribe(using: settings.client) }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(vm.status?.running == true ? Color.fancyAccent : Color.gray)
                            .frame(width: 10, height: 10)
                        Text(vm.status?.running == true ? "运行中" : "已停止")
                            .font(.headline)
                        if vm.isLoading {
                            ProgressView().controlSize(.small)
                        }
                    }
                    if let mode = vm.status?.mode {
                        Text(mode)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { vm.status?.running ?? false },
                    set: { newValue in
                        Task { await vm.toggle(enable: newValue, using: settings.client) }
                    }
                ))
                .labelsHidden()
                .tint(.fancyAccent)
                .disabled(vm.status == nil || vm.busyMessage != nil)
            }

            if let current = vm.status?.currentNode {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前节点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(current.name)
                        .font(.title3.bold())
                        .lineLimit(1)
                }
            }

            HStack(spacing: 10) {
                latencyPill(title: "国外", ms: vm.status?.latency?.foreignMs)
                latencyPill(title: "国外 IPv6", ms: vm.status?.latency?.foreign6Ms)
                latencyPill(title: "国内", ms: vm.status?.latency?.domesticMs)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 16)
    }

    private func latencyPill(title: String, ms: Int?) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(ms.map { "\($0) ms" } ?? "—")
                .font(.subheadline.bold())
                .foregroundStyle(latencyColor(ms))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }

    private var trafficCard: some View {
        HStack(spacing: 10) {
            VStack(spacing: 2) {
                Label("上行", systemImage: "arrow.up")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(formatBytes(vm.traffic?.upBytes))
                    .font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 2) {
                Label("下行", systemImage: "arrow.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(formatBytes(vm.traffic?.downBytes))
                    .font(.subheadline.bold())
            }
            .frame(maxWidth: .infinity)
        }
        .padding(14)
        .glassCard(cornerRadius: 16)
    }

    private var detailLink: some View {
        NavigationLink {
            DetailView(settings: settings, vm: vm)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "list.bullet.clipboard")
                    .foregroundStyle(Color.fancyAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("详细状态")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("诊断检查 · 进程端口 · 版本与运行时长")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .glassCard(cornerRadius: 16)
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var actionsCard: some View {
        VStack(spacing: 10) {
            Button {
                confirmRestart = true
            } label: {
                Label("重启插件", systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            Button {
                confirmSubscribe = true
            } label: {
                Label("更新订阅", systemImage: "arrow.down.circle")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
        }
        .glassButton()
        .disabled(vm.busyMessage != nil)
    }
}
