import SwiftUI

/// 黑白名单页：四组多行编辑，改动攒草稿，悬浮条「保存并应用（N 处）」一次提交。
/// 白名单 = 直连（不走代理），黑名单 = 强制走代理（以路由器语义为准）。
struct ListsView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    @State private var baseline: AccessLists?
    @State private var whiteDomainsText = ""
    @State private var whiteIPsText = ""
    @State private var blackDomainsText = ""
    @State private var blackIPsText = ""
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var phase: ApplyPhase = .idle
    @State private var applyStartedAt: Date?
    @State private var saveError: String?

    private var draft: AccessLists {
        AccessLists(
            whiteDomains: Self.splitLines(whiteDomainsText),
            whiteIPs: Self.splitLines(whiteIPsText),
            blackDomains: Self.splitLines(blackDomainsText),
            blackIPs: Self.splitLines(blackIPsText))
    }

    /// 改动计数：四组新增+删除行数之和
    private var changeCount: Int {
        guard let baseline else { return 0 }
        let current = draft
        return Self.diffCount(baseline.whiteDomains, current.whiteDomains)
            + Self.diffCount(baseline.whiteIPs, current.whiteIPs)
            + Self.diffCount(baseline.blackDomains, current.blackDomains)
            + Self.diffCount(baseline.blackIPs, current.blackIPs)
    }

    var body: some View {
        List {
            if let loadError {
                ErrorBanner(message: loadError)
                    .cardRow()
                Button("重试") {
                    Task { await load() }
                }
                .cardRow()
            }
            if isLoading && baseline == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载黑白名单…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
                .cardRow()
            }
            if baseline != nil {
                editorSection(
                    title: "白名单域名（直连）",
                    text: $whiteDomainsText,
                    count: draft.whiteDomains.count,
                    footer: "每行一条域名，命中的流量直连、不走代理。例如 example.com、domain:example.com。")
                editorSection(
                    title: "白名单 IP（直连）",
                    text: $whiteIPsText,
                    count: draft.whiteIPs.count,
                    footer: "每行一条 IP 或 CIDR，例如 1.2.3.4、1.2.3.0/24。")
                editorSection(
                    title: "黑名单域名（走代理）",
                    text: $blackDomainsText,
                    count: draft.blackDomains.count,
                    footer: "每行一条域名，命中的流量强制走代理。")
                editorSection(
                    title: "黑名单 IP（走代理）",
                    text: $blackIPsText,
                    count: draft.blackIPs.count,
                    footer: "每行一条 IP 或 CIDR，命中的流量强制走代理。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.fancyBackground.ignoresSafeArea())
        .navigationTitle("黑白名单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(changeCount > 0 || phase != .idle)
                .accessibilityLabel("刷新")
            }
        }
        .safeAreaInset(edge: .bottom) { draftBar }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: changeCount)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: phase)
        .task { await load() }
        .alert(
            "保存失败",
            isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text("\(saveError ?? "")\n\n改动已保留，可以改好后重新保存。")
        }
    }

    private func editorSection(title: String, text: Binding<String>,
                               count: Int, footer: String) -> some View {
        Section {
            TextEditor(text: text)
                .frame(minHeight: 96)
                .font(.system(.footnote, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .disabled(phase != .idle)
        } header: {
            HStack(spacing: 8) {
                Text(title)
                TagPill(text: "\(count) 条", color: .gray)
            }
            .textCase(nil)
        } footer: {
            Text(footer)
        }
    }

    // MARK: - 草稿悬浮条（与分流页同一语义）

    @ViewBuilder
    private var draftBar: some View {
        if phase != .idle || changeCount > 0 {
            HStack(spacing: 12) {
                switch phase {
                case .applying(let restart):
                    ProgressView().controlSize(.small)
                    Text(restart ? "正在重启插件…" : "正在热重载…")
                        .font(.subheadline.weight(.medium))
                    ApplyElapsedText(start: applyStartedAt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                case .restarting:
                    ProgressView().controlSize(.small)
                    Text("正在重启插件…")
                        .font(.subheadline.weight(.medium))
                    ApplyElapsedText(start: applyStartedAt)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                case .succeeded(let message):
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.fancyAccent)
                        .symbolEffect(.bounce, value: phase)
                    Text(message)
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                case .idle:
                    Button("放弃") {
                        withAnimation { discard() }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    Button {
                        Task { await save() }
                    } label: {
                        Text("保存并应用（\(changeCount) 处改动）")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .contentTransition(.numericText())
                            .padding(.horizontal, 16)
                            .frame(height: 40)
                            .background(Color.fancyAccent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassCard(cornerRadius: 20,
                       tint: Color.fancyCard.opacity(0.65),
                       fallback: Color.fancyCard)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: - 数据

    private func load() async {
        // 有未保存草稿时不刷新覆盖（工具栏刷新已禁用，这里兜底）
        guard changeCount == 0 else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let lists = try await settings.client.lists()
            adopt(lists)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func adopt(_ lists: AccessLists) {
        baseline = lists
        whiteDomainsText = lists.whiteDomains.joined(separator: "\n")
        whiteIPsText = lists.whiteIPs.joined(separator: "\n")
        blackDomainsText = lists.blackDomains.joined(separator: "\n")
        blackIPsText = lists.blackIPs.joined(separator: "\n")
    }

    private func discard() {
        guard let baseline else { return }
        adopt(baseline)
    }

    private func save() async {
        guard phase == .idle, changeCount > 0 else { return }
        let lists = draft
        applyStartedAt = Date()
        phase = .applying(restart: baseline?.applyKind == "restart")
        do {
            let resp = try await settings.client.saveLists(lists)
            let mode = resp.apply ?? "hot"
            if mode == "restart" {
                phase = .restarting
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
            let message: String
            switch mode {
            case "restart": message = applyDoneMessage("已应用（全重启）", startedAt: applyStartedAt)
            case "none": message = applyDoneMessage("已保存", startedAt: applyStartedAt)
            default: message = applyDoneMessage("热重载完成", startedAt: applyStartedAt)
            }
            phase = .succeeded(message)
            // 以提交内容为新基线，再静默拉一次对齐服务端规范化结果
            adopt(lists)
            if let fresh = try? await settings.client.lists() {
                adopt(fresh)
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
            phase = .idle
        } catch {
            phase = .idle
            saveError = error.localizedDescription
        }
    }

    private static func splitLines(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func diffCount(_ old: [String], _ new: [String]) -> Int {
        let oldSet = Set(old)
        let newSet = Set(new)
        let lineChanges = oldSet.symmetricDifference(newSet).count
        // 纯排序变化也算一处（顺序可能影响匹配优先级）
        if lineChanges == 0 && old != new { return 1 }
        return lineChanges
    }
}
