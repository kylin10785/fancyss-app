import SwiftUI
import UIKit

extension Color {
    static let fancyAccent = Color(red: 0.0, green: 0.78, blue: 0.66) // 天选青绿
    /// 随外观模式自适应：深色近黑蓝，浅色浅灰
    static let fancyBackground = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.05, green: 0.07, blue: 0.09, alpha: 1)
            : UIColor(red: 0.95, green: 0.96, blue: 0.97, alpha: 1)
    })
    static let fancyCard = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.10, green: 0.13, blue: 0.16, alpha: 1)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    })
}

/// 外观模式：跟随系统 / 浅色 / 深色（存 AppStorage "appearance"）
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

func latencyColor(_ ms: Int?) -> Color {
    guard let ms else { return .gray }
    if ms < 100 { return .fancyAccent }
    if ms < 200 { return .yellow }
    return .orange
}

func formatBytes(_ bytes: Int64?) -> String {
    guard let bytes else { return "—" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var idx = 0
    while value >= 1024 && idx < units.count - 1 {
        value /= 1024
        idx += 1
    }
    return String(format: idx == 0 ? "%.0f %@" : "%.2f %@", value, units[idx])
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message).font(.footnote)
            Spacer()
        }
        .foregroundStyle(.orange)
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ToastView: View {
    let message: String
    let isError: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "xmark.circle.fill" : "checkmark.circle.fill")
            Text(message).font(.footnote)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassCapsule(tint: isError ? Color.red.opacity(0.85) : Color.fancyAccent.opacity(0.9))
        .shadow(radius: 6)
    }
}

/// 紧凑流量格式：8.04K / 31K / 1.20M，规则行里给行宽让路、出站名不被截断
func formatBytesCompact(_ bytes: Int64?) -> String {
    guard let bytes else { return "—" }
    if bytes < 1024 { return "\(bytes)B" }
    let units = ["K", "M", "G", "T"]
    var value = Double(bytes) / 1024
    var idx = 0
    while value >= 1024 && idx < units.count - 1 {
        value /= 1024
        idx += 1
    }
    let text: String
    if value < 10 {
        text = String(format: "%.2f", value)
    } else if value < 100 {
        let one = String(format: "%.1f", value)
        text = one.hasSuffix(".0") ? String(one.dropLast(2)) : one
    } else {
        text = String(format: "%.0f", value)
    }
    return text + units[idx]
}

/// 运行时长：3 天 4 小时 / 5 小时 12 分 / 45 分 / 30 秒
func formatUptime(_ seconds: Int64?) -> String {
    guard let seconds, seconds >= 0 else { return "—" }
    let days = seconds / 86400
    let hours = (seconds % 86400) / 3600
    let minutes = (seconds % 3600) / 60
    if days > 0 { return "\(days) 天 \(hours) 小时" }
    if hours > 0 { return "\(hours) 小时 \(minutes) 分" }
    if minutes > 0 { return "\(minutes) 分" }
    return "\(seconds) 秒"
}
