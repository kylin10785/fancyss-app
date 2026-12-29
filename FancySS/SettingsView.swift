import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel
    @State private var healthResult: String?
    @State private var isChecking = false
    @AppStorage("appearance") private var appearanceRaw = AppearanceMode.system.rawValue
    /// 待确认的需重启改动（apply_kind=restart 的开关/选择器改动前先弹确认）
    @State private var pendingRestartChange: PendingSettingChange?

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
                        GroupsView(settings: settings, vm: vm)
                    } label: {
                        Label("虚拟节点", systemImage: "square.stack.3d.up")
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
                ForEach(vm.remoteSettings) { setting in
                    settingRow(setting)
                }
            }
        } header: {
            Text("附加功能")
        } footer: {
            Text("附加功能改动立即提交到路由器：热重载项直接生效，标注「需重启」的项目会先确认、应用时重启插件。")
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
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.3.2"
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
