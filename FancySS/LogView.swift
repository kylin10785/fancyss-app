import SwiftUI

struct LogView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var vm: AppViewModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let error = vm.errorMessage {
                    ErrorBanner(message: error)
                        .padding(16)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if vm.logLines.isEmpty && !vm.isLoading {
                                Text("暂无日志，下拉刷新试试")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 32)
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                            ForEach(Array(vm.logLines.enumerated()), id: \.offset) { index, line in
                                Text(line.isEmpty ? " " : line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id(index)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: vm.logLines.count) { _, count in
                        if count > 0 {
                            withAnimation {
                                proxy.scrollTo(count - 1, anchor: .bottom)
                            }
                        }
                    }
                }
            }
            .background(Color.fancyBackground.ignoresSafeArea())
            .navigationTitle("日志")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.refreshLog(using: settings.client) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable { await vm.refreshLog(using: settings.client) }
            .task { await vm.refreshLog(using: settings.client) }
        }
    }
}
