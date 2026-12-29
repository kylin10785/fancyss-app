import SwiftUI

struct ContentView: View {
    @StateObject private var settings = SettingsStore()
    @StateObject private var vm = AppViewModel()

    var body: some View {
        TabView {
            HomeView(settings: settings, vm: vm)
                .tabItem { Label("首页", systemImage: "house") }
            NodesView(settings: settings, vm: vm)
                .tabItem { Label("节点", systemImage: "server.rack") }
            ShuntView(settings: settings, vm: vm)
                .tabItem { Label("分流", systemImage: "arrow.triangle.branch") }
            LogView(settings: settings, vm: vm)
                .tabItem { Label("日志", systemImage: "doc.text") }
            SettingsView(settings: settings, vm: vm)
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(.fancyAccent)
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let busy = vm.busyMessage {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(busy).font(.footnote)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .glassCapsule(tint: Color.fancyCard)
                    .shadow(radius: 6)
                }
                if let toast = vm.toast {
                    ToastView(message: toast, isError: vm.toastIsError)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, 64)
            .animation(.easeInOut(duration: 0.25), value: vm.toast)
            .animation(.easeInOut(duration: 0.25), value: vm.busyMessage)
        }
    }
}
