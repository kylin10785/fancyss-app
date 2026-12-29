import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @State private var healthResult: String?
    @State private var isChecking = false
    @AppStorage("appearance") private var appearanceRaw = AppearanceMode.system.rawValue
    /// 待确认的需重启改动（apply_kind=restart 的开关/选择器改动前先弹确认）
    @State private var pendingRestartChange: PendingSettingChange?
    /// 附加功能分组展开状态：默认只展开常用组（代理行为）
    @State private var expandedGroups: Set<String> = ["proxy"]

    private struct PendingSettingChange {
        let setting: RemoteSetting
        let value: SettingValue
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("路由器") {
                    TextField("地址", text: $settings.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Token", text: $settings.token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    Button {
                        Task { await checkHealth() }
                    } label: {
                        HStack {
                            Text("测试连接")
                            if isChecking {
                                Spacer()
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isChecking)
                    if let healthResult {
                        Text(healthResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("默认地址 http://192.168.50.1:8899。Token 存在本机钥匙串里。首次打开会请求本地网络权限，请允许。改完地址/token 后切回首页下拉刷新。")
                }
                remoteSettingsSection
                Section("高级") {
                    NavigationLink {
                        ListsView(settings: settings, vm: vm)
                    } label: {
                        Label("黑白名单", systemImage: "list.bullet.rectangle")
                    }
                    NavigationLink {
                        UpdateView(settings: settings, vm: vm)
                    } label: {
                        Label("更新管理", systemImage: "arrow.up.circle")
                    }
                }
                Section("外观") {
                    Picker("外观模式", selection: $appearanceRaw) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section("关于") {
                    LabeledContent("App", value: "FancySS \(appVersion)")
                    LabeledContent("用途", value: "控制路由器 fancyss 插件")
                }
            }
            .navigationTitle("设置")
            .task { await vm.refreshRemoteSettings(using: settings.client) }
            .confirmationDialog(
                "此项需重启插件，确定？",
                isPresented: Binding(
                    get: { pendingRestartChange != nil },
                    set: { if !$0 { pendingRestartChange = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let pending = pendingRestartChange {
                    Button("确定并重启", role: .destructive) {
                        pendingRestartChange = nil
                        Task {
                            await vm.updateRemoteSetting(pending.setting,
                                                         value: pending.value,
                                                         using: settings.client)
                        }
                    }
                }
                Button("取消", role: .cancel) { pendingRestartChange = nil }
            } message: {
                Text("「\(pendingRestartChange?.setting.label ?? "")」改动后需要重启 fancyss 插件才能生效，重启期间代理会短暂中断。")
            }
        }
    }

    // MARK: - 附加功能（GET /api/settings 动态渲染，改动即提交）

    @ViewBuilder
    private var remoteSettingsSection: some View {
        Section {
            if vm.remoteSettingsLoading && vm.remoteSettings.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载附加功能…")
                        .foregroundStyle(.secondary)
                }
            } else if let error = vm.remoteSettingsError, vm.remoteSettings.isEmpty {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                Button("重试") {
                    Task { await vm.refreshRemoteSettings(using: settings.client) }
                }
            } else if vm.remoteSettings.isEmpty {
                Text("接口未返回附加功能")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(settingGroups) { group in
                    DisclosureGroup(
                        isExpanded: Binding(
                            get: { expandedGroups.contains(group.id) },
                            set: { expanded in
                                if expanded {
                                    expandedGroups.insert(group.id)
                                } else {
                                    expandedGroups.remove(group.id)
                                }
                            }
                        )
                    ) {
                        ForEach(group.settings) { setting in
                            settingRow(setting)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(group.title)
                                .font(.subheadline.weight(.semibold))
                            Text(groupSummary(group))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
        } header: {
            Text("附加功能")
        } footer: {
            Text("附加功能改动立即提交到路由器：热重载项直接生效，标注「需重启」的项目会先确认、应用时重启插件。")
        }
    }

    // MARK: - 附加功能分组 + 子项显隐
    //
    // 29 项一长串太啰嗦：按用途分四组折叠，默认只展开代理行为；
    // 定时类子项只在当前模式相关时显示（模式=禁用整组子项隐藏）。

    private struct SettingGroup: Identifiable {
        let id: String
        let title: String
        let settings: [RemoteSetting]
    }

    private static let groupKeys: [(id: String, title: String, keys: [String])] = [
        ("proxy", "代理行为", [
            "ss_basic_udpall", "ss_basic_block_quic", "ss_basic_proxy_ipv6",
            "ss_basic_dns_hijack", "ss_basic_proxy_newb", "ss_basic_node_ipv4_only",
        ]),
        ("dns", "DNS", [
            "ss_basic_block_resov", "ss_basic_add_ispdns",
        ]),
        ("status", "状态检测", [
            "ss_basic_status_bg", "ss_basic_interval",
        ]),
        ("cron", "定时任务", [
            "ss_reboot_check", "ss_basic_time_hour", "ss_basic_time_min",
            "ss_basic_week", "ss_basic_day", "ss_basic_inter_pre",
            "ss_basic_inter_min", "ss_basic_inter_hour", "ss_basic_inter_day",
            "ss_basic_node_update", "ss_basic_node_update_day",
            "ss_basic_node_update_hr",
            "ss_basic_rule_update", "ss_basic_rule_update_time",
            "ss_basic_rule_update_min", "ss_basic_rule_update_week",
            "ss_basic_rule_update_day",
            "ss_basic_lt_cru_opts", "ss_basic_lt_cru_time",
        ]),
    ]

    private func settingValue(_ key: String) -> String {
        vm.remoteSettings.first { $0.key == key }?.value.stringValue ?? ""
    }

    /// 子项是否与当前模式相关（不相关直接隐藏，不占行）
    private func isSettingVisible(_ key: String) -> Bool {
        // 定时重启：0 禁用 / 1 每天 / 2 每周 / 3 每月 / 4 每隔 / 5 自定义小时
        let rebootMode = settingValue("ss_reboot_check")
        switch key {
        case "ss_basic_time_hour", "ss_basic_time_min":
            return ["1", "2", "3", "5"].contains(rebootMode)
        case "ss_basic_week":
            return rebootMode == "2"
        case "ss_basic_day":
            return rebootMode == "3"
        case "ss_basic_inter_pre":
            return rebootMode == "4"
        case "ss_basic_inter_min":
            return rebootMode == "4" && settingValue("ss_basic_inter_pre") == "1"
        case "ss_basic_inter_hour":
            return rebootMode == "4" && settingValue("ss_basic_inter_pre") == "2"
        case "ss_basic_inter_day":
            return rebootMode == "4" && settingValue("ss_basic_inter_pre") == "3"
        case "ss_basic_node_update_day", "ss_basic_node_update_hr":
            return settingValue("ss_basic_node_update") == "1"
        case "ss_basic_rule_update_time", "ss_basic_rule_update_min":
            return ["1", "2", "3", "4", "5"].contains(settingValue("ss_basic_rule_update"))
        case "ss_basic_rule_update_week":
            return settingValue("ss_basic_rule_update") == "2"
        case "ss_basic_rule_update_day":
            return settingValue("ss_basic_rule_update") == "3"
        case "ss_basic_lt_cru_time":
            return settingValue("ss_basic_lt_cru_opts") == "1"
        case "ss_basic_interval":
            return settingValue("ss_basic_status_bg") == "1"
        default:
            return true
        }
    }

    private var settingGroups: [SettingGroup] {
        let byKey = Dictionary(uniqueKeysWithValues: vm.remoteSettings.map { ($0.key, $0) })
        var used: Set<String> = []
        var groups: [SettingGroup] = []
        for def in Self.groupKeys {
            let items = def.keys.compactMap { byKey[$0] }
                .filter { isSettingVisible($0.key) }
            used.formUnion(def.keys)
            if !items.isEmpty {
                groups.append(SettingGroup(id: def.id, title: def.title, settings: items))
            }
        }
        // 接口将来新增的未知项兜底进「其他」，不丢
        let rest = vm.remoteSettings.filter { !used.contains($0.key) }
        if !rest.isEmpty {
            groups.append(SettingGroup(id: "other", title: "其他", settings: rest))
        }
        return groups
    }

    /// 折叠时一行摘要：开着的项 / 定时模式
    private func groupSummary(_ group: SettingGroup) -> String {
        switch group.id {
        case "cron":
            var parts: [String] = []
            if settingValue("ss_reboot_check") != "0",
               !settingValue("ss_reboot_check").isEmpty {
                parts.append("定时重启")
            }
            if settingValue("ss_basic_node_update") == "1" { parts.append("订阅更新") }
            if settingValue("ss_basic_rule_update") != "0",
               !settingValue("ss_basic_rule_update").isEmpty {
                parts.append("规则更新")
            }
            if settingValue("ss_basic_lt_cru_opts") == "1" { parts.append("定时测速") }
            return parts.isEmpty ? "全部关闭" : parts.joined(separator: " · ")
        default:
            let onCount = group.settings.filter { $0.value.boolValue }.count
            return onCount > 0 ? "\(onCount) 项开启" : ""
        }
    }

    @ViewBuilder
    private func settingRow(_ setting: RemoteSetting) -> some View {
        let updatingKind = vm.updatingSettings[setting.key]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(setting.label)
                if setting.needsRestart {
                    Text("需重启")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
                Spacer(minLength: 8)
                settingControl(setting)
            }
            if let updatingKind {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(updatingKind == "restart" ? "正在重启插件…" : "正在热重载…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: updatingKind)
    }

    @ViewBuilder
    private func settingControl(_ setting: RemoteSetting) -> some View {
        let isUpdating = vm.updatingSettings[setting.key] != nil
        if setting.isToggle {
            Toggle("", isOn: Binding(
                get: { setting.value.boolValue },
                // Go 契约 value 恒为字符串，bool 项是 "1"/"0"，按规范型提交
                set: { newValue in
                    requestChange(setting, value: .string(newValue ? "1" : "0"))
                }
            ))
            .labelsHidden()
            .tint(.fancyAccent)
            .disabled(isUpdating)
        } else if setting.isPicker {
            Picker("", selection: Binding(
                get: { setting.value.stringValue },
                set: { newRaw in
                    if let option = setting.options.first(where: {
                        $0.value.stringValue == newRaw
                    }) {
                        requestChange(setting, value: option.value)
                    }
                }
            )) {
                // 当前值不在选项里时补一行，避免 Picker 显示空白/跳变
                if !setting.options.contains(where: {
                    $0.value.stringValue == setting.value.stringValue
                }) {
                    Text(setting.value.stringValue).tag(setting.value.stringValue)
                }
                ForEach(setting.options) { option in
                    Text(option.label).tag(option.value.stringValue)
                }
            }
            .labelsHidden()
            .disabled(isUpdating)
        } else {
            Text(setting.value.stringValue)
                .foregroundStyle(.secondary)
        }
    }

    /// restart 类先弹确认，hot 类直接提交
    private func requestChange(_ setting: RemoteSetting, value: SettingValue) {
        if setting.needsRestart {
            pendingRestartChange = PendingSettingChange(setting: setting, value: value)
        } else {
            Task {
                await vm.updateRemoteSetting(setting, value: value, using: settings.client)
            }
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.1"
    }

    private func checkHealth() async {
        isChecking = true
        defer { isChecking = false }
        do {
            let ok = try await settings.client.health()
            healthResult = ok ? "连接正常 ✓" : "接口返回异常"
        } catch {
            healthResult = error.localizedDescription
        }
    }
}
