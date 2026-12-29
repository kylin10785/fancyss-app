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
    /// 内嵌小格底色（首页延迟三格等）：浅色浅青、深色深青，
    /// 不再用黑灰半透明（浅色模式下是难看的灰块）
    static let fancyPillBackground = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.07, green: 0.17, blue: 0.16, alpha: 1)
            : UIColor(red: 0.86, green: 0.96, blue: 0.94, alpha: 1)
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

// MARK: - v1.3.0 共用小组件

/// 小标签胶囊（状态/模式等），文字完整显示不截断
struct TagPill: View {
    let text: String
    var color: Color = .fancyAccent

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }
}

extension View {
    /// List 里放自绘卡片：去掉系统行背景/分隔线，统一边距
    func cardRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

/// 流式布局：标签一行放不下自动换行，单个标签永不被截断
/// （剩余主机卡的 gate 标签用，避免「跟随主…/大陆白名…」）
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews,
                      cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = cappedSize(subview, maxWidth: maxWidth)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth,
                      height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout Void) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = cappedSize(subview, maxWidth: bounds.width)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }

    /// 单个子视图宽于容器时按容器宽排版（文字换行而不是溢出截断）
    private func cappedSize(_ subview: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        guard natural.width > maxWidth, maxWidth.isFinite else { return natural }
        return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }
}

/// 接口时间字段容错格式化：epoch 秒/毫秒、ISO8601、"yyyy-MM-dd HH:mm:ss"
/// 都转成「12-29 10:23」；认不出的原样返回（截断到 16 字符），空返回 nil
func formatTimestamp(_ raw: String?) -> String? {
    guard let raw else { return nil }
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "zh_CN")
    formatter.dateFormat = "MM-dd HH:mm"
    if let number = Double(text), number > 1_000_000_000 {
        let seconds = number > 10_000_000_000 ? number / 1000 : number
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = iso.date(from: text) {
        return formatter.string(from: date)
    }
    iso.formatOptions = [.withInternetDateTime]
    if let date = iso.date(from: text) {
        return formatter.string(from: date)
    }
    for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm:ss"] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = format
        if let date = parser.date(from: text) {
            return formatter.string(from: date)
        }
    }
    return String(text.prefix(16))
}


/// 保存应用已用秒数（0.1s 精度，fancyss 网页同款）：进行中实时跳动
struct ApplyElapsedText: View {
    let start: Date?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let elapsed = start.map { max(0, context.date.timeIntervalSince($0)) } ?? 0
            Text(String(format: "%.1fs", elapsed))
                .monospacedDigit()
        }
    }
}

/// 耗时文案：如「热重载完成 · 1.2s」
func applyDoneMessage(_ base: String, startedAt: Date?) -> String {
    guard let startedAt else { return base }
    let elapsed = max(0, Date().timeIntervalSince(startedAt))
    return base + String(format: " · %.1fs", elapsed)
}
