import SwiftUI

/// 更新管理：插件版本（只提示手动升级）、规则更新（可一键+进度轮询）、内核版本。
struct UpdateView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var check: UpdateCheckResponse?
    @State private var isChecking = false
    @State private var checkError: String?
    /// 规则更新进行中（含轮询状态）
    @State private var rulesUpdating = false
    @State private var rulesStatusText: String?
    @State private var confirmRulesUpdate = false

    var body: some View {
        List {
            if let checkError, check == nil {
                ErrorBanner(message: checkError)
                    .cardRow()
                Button("重试") {
                    Task { await loadCheck() }
                }
                .cardRow()
            }
            if isChecking && check == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在检查更新…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
                .cardRow()
            }
            if check != nil || !isChecking {
                pluginSection
                rulesSection
                kernelSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.fancyBackground.ignoresSafeArea())
        .navigationTitle("更新管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await loadCheck() }
                } label: {
                    if isChecking {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isChecking || rulesUpdating)
                .accessibilityLabel("重新检查")
            }
        }
        .refreshable { await loadCheck() }
        .task {
            await loadCheck()
            await resumeRulesPollingIfNeeded()
        }
        .confirmationDialog(
            "更新分流规则？",
            isPresented: $confirmRulesUpdate,
            titleVisibility: .visible
        ) {
            Button("更新规则") {
                Task { await updateRules() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("从路由器配置的规则源拉取最新规则（geosite/geoip 等），更新后自动生效。")
        }
    }

    // MARK: - 插件本体（只提示手动）

    @ViewBuilder
    private var pluginSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                infoRow("当前版本", check?.currentVersion ?? vm.detail?.version)
                infoRow("最新正式版", check?.stableVersion)
                infoRow("最新预发布", check?.prereleaseVersion)
                if let pluginVersion = check?.pluginVersion {
                    infoRow("接口插件", pluginVersion)
                }
                if let fancyssError = check?.fancyssError {
                    infoRow("检查结果", fancyssError)
                }
                if let note = check?.releaseNote, !note.isEmpty {
                    Divider()
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                }
                if let pluginNote = check?.pluginNote, !pluginNote.isEmpty {
                    Divider()
                    Text(pluginNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                }
                Divider()
                updateHint
                    .padding(.vertical, 8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("fancyss 插件")
        }
    }

    @ViewBuilder
    private var updateHint: some View {
        if let hasUpdate = check?.hasUpdate {
            if hasUpdate {
                Label("有新版本可用：插件本体请到路由器后台手动升级，App 里不直接升级，避免升级中断代理。",
                      systemImage: "arrow.up.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                Label("已是最新版本", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.fancyAccent)
            }
        } else if let current = check?.currentVersion,
                  let latest = check?.latestVersion {
            if Self.versionLess(current, than: latest) {
                Label("有新版本 \(latest)：插件本体请到路由器后台手动升级。",
                      systemImage: "arrow.up.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                Label("已是最新版本", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.fancyAccent)
            }
        } else {
            Label("插件本体升级请到路由器后台手动操作，App 里只做版本提示。",
                  systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 规则更新

    @ViewBuilder
    private var rulesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("规则更新时间")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(formatTimestamp(check?.rulesUpdatedAt) ?? "—")
                            .font(.subheadline.weight(.medium))
                        if let rulesDate = check?.rules?.date, !rulesDate.isEmpty {
                            Text("规则日期 \(rulesDate)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        confirmRulesUpdate = true
                    } label: {
                        if rulesUpdating {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("更新中…")
                            }
                            .font(.subheadline.weight(.semibold))
                        } else {
                            Label("一键更新", systemImage: "arrow.down.circle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(rulesUpdating ? Color.secondary : Color.fancyAccent)
                    .disabled(rulesUpdating)
                }
                if rulesUpdating {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView()
                            .tint(.fancyAccent)
                        Text(rulesStatusText ?? "正在更新规则…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(14)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("分流规则")
        }
    }

    // MARK: - 内核

    @ViewBuilder
    private var kernelSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                infoRow("Xray 内核", check?.xrayVersion ?? vm.detail?.xray?.version)
                infoRow("ChinaDNS-NG", check?.chinadnsVersion, isLast: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .glassCard(cornerRadius: 14)
            .cardRow()
        } header: {
            sectionHeader("内核")
        } footer: {
            Text("内核随插件一起更新，这里只展示版本。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 数据 / 轮询

    private func loadCheck() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            check = try await settings.client.updateCheck()
            checkError = nil
        } catch {
            checkError = error.localizedDescription
        }
    }

    /// POST /api/update/rules 触发后台更新（202），随后轮询
    /// GET /api/update/rules/status 直到 done/failed 或超时（约 5 分钟）。
    /// 已在进行中（409）时接口层返回 running 状态，直接接上轮询。
    private func updateRules() async {
        guard !rulesUpdating else { return }
        rulesUpdating = true
        rulesStatusText = "正在更新规则…"
        defer {
            rulesUpdating = false
            rulesStatusText = nil
        }
        do {
            _ = try await settings.client.updateRules()
        } catch {
            vm.showToast(error.localizedDescription, isError: true)
            return
        }
        await pollRulesStatus()
    }

    /// 进页时若规则更新已在后台进行，接上轮询展示进度
    private func resumeRulesPollingIfNeeded() async {
        guard !rulesUpdating,
              let status = try? await settings.client.rulesUpdateStatus(),
              status.isRunning else { return }
        rulesUpdating = true
        rulesStatusText = status.lastLogLine ?? "正在更新规则…"
        defer {
            rulesUpdating = false
            rulesStatusText = nil
        }
        await pollRulesStatus()
    }

    private func pollRulesStatus() async {
        for _ in 0..<150 {
            guard let status = try? await settings.client.rulesUpdateStatus() else {
                break
            }
            if let line = status.lastLogLine {
                rulesStatusText = line
            }
            if status.isFailed {
                vm.showToast(status.lastLogLine ?? "规则更新失败", isError: true)
                await loadCheck()
                return
            }
            if status.isDone {
                await loadCheck()
                vm.showToast("规则已更新")
                return
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
        }
        await loadCheck()
        vm.showToast("规则更新仍在进行，稍后下拉刷新确认")
    }

    // MARK: - 小组件

    @ViewBuilder
    private func infoRow(_ label: String, _ value: String?,
                         isLast: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value?.isEmpty == false ? (value ?? "—") : "—")
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
        if !isLast {
            Divider()
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
    }

    /// 粗略版本比较：按数字段逐段比（3.7.0 < 3.7.1），认不出按不小于处理
    static func versionLess(_ a: String, than b: String) -> Bool {
        func parts(_ text: String) -> [Int] {
            text.split(whereSeparator: { !$0.isNumber })
                .map { Int($0) ?? 0 }
        }
        let left = parts(a)
        let right = parts(b)
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r }
        }
        return false
    }
}
