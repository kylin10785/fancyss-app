import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @State private var healthResult: String?
    @State private var isChecking = false
    @AppStorage("appearance") private var appearanceRaw = AppearanceMode.system.rawValue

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
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.1"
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
