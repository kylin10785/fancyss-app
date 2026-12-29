import SwiftUI

// MARK: - 液态玻璃（Liquid Glass）
//
// glassEffect / .glass 按钮样式是 iOS 26 SDK 才有的 API：旧 SDK 下
// 引用即编译失败，#available 救不了（它只管运行时）。所以所有玻璃
// API 都包在 #if compiler(>=6.2) 里——Xcode 26 自带 Swift 6.2+，
// Xcode 16 是 Swift 6.0/6.1，旧编译器直接走深色卡片回退实现。
// 部署目标保持 iOS 17，运行时再用 #available(iOS 26, *) 分流。
//
// Tab 栏 / 导航栏在 iOS 26 上系统自动是玻璃材质，这里不覆盖其背景，
// 免得把系统玻璃盖掉。

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var tint: Color = Color.fancyCard.opacity(0.45)
    /// 旧系统回退时的实色背景（玻璃 tint 带透明度，直接当背景会太淡）
    var fallback: Color = Color.fancyCard

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return AnyView(
                content.glassEffect(
                    .regular.tint(tint),
                    in: RoundedRectangle(cornerRadius: cornerRadius)
                )
            )
        }
        #endif
        return AnyView(
            content
                .background(fallback, in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }
}

struct GlassCapsuleModifier: ViewModifier {
    var tint: Color = Color.fancyCard.opacity(0.6)

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return AnyView(
                content.glassEffect(.regular.tint(tint), in: Capsule())
            )
        }
        #endif
        return AnyView(
            content.background(tint, in: Capsule())
        )
    }
}

struct GlassButtonModifier: ViewModifier {
    var prominent: Bool = false

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if prominent {
                return AnyView(content.buttonStyle(.glassProminent))
            }
            return AnyView(content.buttonStyle(.glass))
        }
        #endif
        if prominent {
            return AnyView(content.buttonStyle(.borderedProminent))
        }
        return AnyView(content.buttonStyle(.bordered))
    }
}

extension View {
    /// 卡片背景：iOS 26 玻璃，旧系统深色卡片
    func glassCard(cornerRadius: CGFloat = 16,
                   tint: Color = Color.fancyCard.opacity(0.45),
                   fallback: Color = Color.fancyCard) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, tint: tint, fallback: fallback))
    }

    /// 胶囊背景（Toast / 忙碌提示）：iOS 26 玻璃，旧系统纯色胶囊
    func glassCapsule(tint: Color = Color.fancyCard.opacity(0.6)) -> some View {
        modifier(GlassCapsuleModifier(tint: tint))
    }

    /// 主要按钮：iOS 26 玻璃按钮样式，旧系统 bordered
    func glassButton(prominent: Bool = false) -> some View {
        modifier(GlassButtonModifier(prominent: prominent))
    }
}
