import SwiftUI

/// 日志页：插件日志 / Xray 实时日志 / ChinaDNS 实时日志三段切换。
/// 实时日志可开关（带 TTL 自动关）、滚动查看、自动刷新、清空。
struct LogView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    enum LogTab: String, CaseIterable, Identifiable {
        case plugin = "plugin"
        case xray = "xray"
        case chinadns = "chinadns"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .plugin: return "插件"
            case .xray: return "Xray"
            case .chinadns: return "ChinaDNS"
            }
        }
        var isLive: Bool { self != .plugin }
    }

    @State private var tab: LogTab = .plugin
    // 实时日志状态（按当前 tab 从接口同步）
    @State private var liveLines: [String] = []
    @State private var liveEnabled = false
    @State private var liveKnown = false
    @State private var liveLevel: String?
    @State private var liveSizeBytes: Int64?
    /// 增量读游标：下次从 liveOffset 继续，liveTotal 变化时重置重读
    @State private var liveOffset = 0
    @State private var liveTotal: Int?
    @State private var ttlMin = 15
    @State private var ttlOptions = [5, 10, 15, 30]
    @State private var expiresText: String?
    @State private var autoRefresh = true
    @State private var isToggling = false
    @State private var liveError: String?
    @State private var confirmClear = false

    private var displayLines: [String] {
        tab == .plugin ? vm.logLines : liveLines
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("日志类型", selection: $tab) {
                    ForEach(LogTab.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)

                if tab.isLive {
                    liveControlCard
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }

                if tab == .plugin, let error = vm.errorMessage {
                    ErrorBanner(message: error)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                if tab.isLive, let liveError {
                    ErrorBanner(message: liveError)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }

                logScrollView
            }
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("日志")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await refreshCurrent() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新")
                }
            }
            .refreshable { await refreshCurrent() }
            .task(id: tab) {
                resetLiveState()
                await refreshCurrent()
            }
            // 实时日志自动刷新：开启且停留在本页时每 3 秒拉一次
            .task(id: autoRefreshKey) {
                guard tab.isLive, autoRefresh, liveEnabled else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if Task.isCancelled { return }
                    await loadLive(silent: true)
                }
            }
            .confirmationDialog(
                "清空\(tab.label)日志？",
                isPresented: $confirmClear,
                titleVisibility: .visible
            ) {
                Button("清空", role: .destructive) {
                    Task { await clearLive() }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var autoRefreshKey: String {
        "\(tab.rawValue)|\(autoRefresh)|\(liveEnabled)"
    }

    // MARK: - 实时日志控制卡

    private var liveControlCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(tab.label) 实时日志")
                        .font(.body.weight(.semibold))
                    Text(liveStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isToggling {
                    ProgressView().controlSize(.small)
                }
                Toggle("", isOn: Binding(
                    get: { liveEnabled },
                    set: { newValue in
                        Task { await toggleLive(enable: newValue) }
                    }
                ))
                .labelsHidden()
                .tint(.fancyAccent)
                .disabled(isToggling)
            }
            HStack(spacing: 12) {
                Text("自动关闭")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Picker("自动关闭", selection: $ttlMin) {
                    ForEach(ttlOptions, id: \.self) { minutes in
                        Text("\(minutes) 分钟").tag(minutes)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .disabled(isToggling)
                Spacer(minLength: 0)
                Toggle("自动刷新", isOn: $autoRefresh)
                    .font(.subheadline)
                    .tint(.fancyAccent)
                    .fixedSize()
            }
            HStack(spacing: 12) {
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("清空日志", systemImage: "trash")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)
                .disabled(liveLines.isEmpty)
                Spacer(minLength: 0)
                Text("\(liveLines.count) 行")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 14)
        .onChange(of: ttlMin) { _, _ in
            // 已开启时改 TTL = 按新时长重新开启（延长/缩短自动关闭时间）
            if liveEnabled && !isToggling {
                Task { await toggleLive(enable: true) }
            }
        }
    }

    private var liveStatusText: String {
        if !liveKnown {
            return "正在读取状态…"
        }
        if liveEnabled {
            let size = liveSizeBytes.map { " · \(formatBytes($0))" } ?? ""
            if let expiresText {
                return "记录中 · \(expiresText) 自动关闭\(size)"
            }
            return "记录中 · \(ttlMin) 分钟后自动关闭\(size)"
        }
        return "未开启，开启后开始记录（到期自动关闭，不占闪存）"
    }

    // MARK: - 日志滚动区

    private var logScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if displayLines.isEmpty && !vm.isLoading {
                        Text(emptyText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 32)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    ForEach(Array(displayLines.enumerated()), id: \.offset) { index, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.primary.opacity(0.85))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id("\(tab.rawValue)-\(index)")
                    }
                }
                .padding(12)
            }
            .onChange(of: displayLines.count) { _, count in
                if count > 0 {
                    withAnimation {
                        proxy.scrollTo("\(tab.rawValue)-\(count - 1)", anchor: .bottom)
                    }
                }
            }
            .onChange(of: tab) { _, _ in
                let count = displayLines.count
                if count > 0 {
                    proxy.scrollTo("\(tab.rawValue)-\(count - 1)", anchor: .bottom)
                }
            }
        }
    }

    private var emptyText: String {
        switch tab {
        case .plugin:
            return "暂无日志，下拉刷新试试"
        case .xray, .chinadns:
            return liveEnabled
                ? "暂无\(tab.label)日志，产生流量后这里会滚动更新"
                : "实时日志未开启，打开上方开关开始记录"
        }
    }

    // MARK: - 数据

    private func refreshCurrent() async {
        if tab == .plugin {
            await vm.refreshLog(using: settings.client)
        } else {
            await loadLive(silent: false, reset: true)
        }
    }

    private func resetLiveState() {
        liveLines = []
        liveEnabled = false
        liveKnown = false
        liveLevel = nil
        liveSizeBytes = nil
        liveOffset = 0
        liveTotal = nil
        expiresText = nil
        liveError = nil
    }

    /// 先拉 status（开关/剩余时间/TTL 档位），再增量读日志：
    /// reset 或 total 变小（清空/截断）时从头读，否则从 next_offset 续读追加；
    /// 窗口滑动（total 不变但尾行变了）同样重读
    private func loadLive(silent: Bool, reset: Bool = false) async {
        let target = tab.rawValue
        do {
            let status = try await settings.client.liveLogStatus()
            guard tab.rawValue == target else { return }
            if !status.ttlOptionsMin.isEmpty {
                ttlOptions = status.ttlOptionsMin
                if !ttlOptions.contains(ttlMin) {
                    ttlMin = ttlOptions.contains(15) ? 15 : (ttlOptions.first ?? 15)
                }
            }
            if let targetStatus = status.status(for: target) {
                liveEnabled = targetStatus.enabled
                liveLevel = targetStatus.level
                liveSizeBytes = targetStatus.sizeBytes
                if let remaining = targetStatus.remainingSec, remaining > 0 {
                    expiresText = "约 \(formatUptime(remaining))后"
                } else {
                    expiresText = nil
                }
            }
            liveKnown = true

            let incremental = !reset && liveTotal != nil
            let resp = try await settings.client.liveLogRead(
                target: target, lines: 500,
                offset: incremental ? liveOffset : 0)
            guard tab.rawValue == target else { return }
            if incremental, let knownTotal = liveTotal, resp.total < knownTotal {
                // total 变小：日志被清空/截断，丢弃增量结果从头重读
                let fresh = try await settings.client.liveLogRead(
                    target: target, lines: 500, offset: 0)
                guard tab.rawValue == target else { return }
                liveLines = fresh.lines
                liveOffset = fresh.nextOffset
                liveTotal = fresh.total
                liveError = nil
                return
            }
            if incremental, resp.offset == liveOffset {
                if resp.lines.isEmpty, resp.total > 0, liveOffset >= resp.total,
                   let lastLine = liveLines.last {
                    // 窗口已满时 total 不再增长、新行靠滑动进入：
                    // 核对尾行，变了就从头重读，避免增量游标失效后看不到新日志
                    let tail = try await settings.client.liveLogRead(
                        target: target, lines: 1, offset: resp.total - 1)
                    guard tab.rawValue == target else { return }
                    if tail.lines.last != lastLine {
                        let fresh = try await settings.client.liveLogRead(
                            target: target, lines: 500, offset: 0)
                        guard tab.rawValue == target else { return }
                        liveLines = fresh.lines
                        liveOffset = fresh.nextOffset
                        liveTotal = fresh.total
                        liveError = nil
                        return
                    }
                }
                liveLines += resp.lines
                if liveLines.count > 2000 {
                    liveLines.removeFirst(liveLines.count - 2000)
                }
            } else {
                liveLines = resp.lines
            }
            liveOffset = resp.nextOffset
            liveTotal = resp.total
            liveError = nil
        } catch {
            guard tab.rawValue == target else { return }
            liveKnown = true
            if !silent {
                liveError = error.localizedDescription
            }
        }
    }

    private func toggleLive(enable: Bool) async {
        guard !isToggling else { return }
        isToggling = true
        defer { isToggling = false }
        let target = tab.rawValue
        do {
            if enable {
                _ = try await settings.client.liveLogEnable(
                    target: target, level: liveLevel, ttlMin: ttlMin)
            } else {
                _ = try await settings.client.liveLogDisable(target: target)
            }
            guard tab.rawValue == target else { return }
            liveEnabled = enable
            liveKnown = true
            liveError = nil
            vm.showToast(enable
                         ? "\(tab.label) 实时日志已开启（\(ttlMin) 分钟后自动关闭）"
                         : "\(tab.label) 实时日志已关闭")
            await loadLive(silent: true, reset: enable)
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
            await loadLive(silent: true)
        }
    }

    private func clearLive() async {
        let target = tab.rawValue
        do {
            _ = try await settings.client.liveLogClear(target: target)
            guard tab.rawValue == target else { return }
            liveLines = []
            liveOffset = 0
            liveTotal = nil
            vm.showToast("日志已清空")
            await loadLive(silent: true, reset: true)
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
        }
    }

}
