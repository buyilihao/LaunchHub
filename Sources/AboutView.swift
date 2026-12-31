// “关于”页面视图及资源加载器，展示应用名称、版本号、捐赠收款码与 GitHub 地址。
// 通过 StateObject 隔离 Bundle 信息读取，避免父级 Store 更新触发重复读取。
import AppKit
import SwiftUI

/// 从 Bundle 一次性加载关于页版本字符串与捐赠收款码图片。
@MainActor final class AboutResources: ObservableObject {
    static let repositoryURL = URL(string: "https://github.com/buyilihao/LaunchHub")!

    let version: String?
    let wechatDonationImage: NSImage?
    let alipayDonationImage: NSImage?

    var hasDonationImages: Bool { wechatDonationImage != nil || alipayDonationImage != nil }

    init(bundle: Bundle = .main) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        wechatDonationImage = Self.donationImage(named: "WeChat", withExtension: "png", bundle: bundle)
        alipayDonationImage = Self.donationImage(named: "alipay", withExtension: "jpg", bundle: bundle)
    }

    private static func donationImage(named name: String, withExtension ext: String, bundle: Bundle) -> NSImage? {
        guard let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Donate") else { return nil }
        return NSImage(contentsOf: url)
    }
}

/// 单个捐赠收款码渠道，供关于页展示与放大预览共用。
private struct DonationCode: Identifiable {
    let id: String
    let image: NSImage
    let title: String
    let label: String
}

/// “关于”设置页主体视图。
@MainActor struct AboutView: View {
    @StateObject private var resources: AboutResources
    @State private var enlargedCode: DonationCode?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() { _resources = StateObject(wrappedValue: AboutResources()) }

    init(resources: @autoclosure @escaping () -> AboutResources) {
        // StateObject 仅在视图生命周期内求值一次资源加载器，
        // 即使父级 Store 发布变更重建 AboutView 也不会重复加载资源。
        _resources = StateObject(wrappedValue: resources())
    }

    private var donationCodes: [DonationCode] {
        var codes: [DonationCode] = []
        if let image = resources.wechatDonationImage {
            codes.append(DonationCode(id: "wechat", image: image, title: "微信捐赠收款码", label: "微信"))
        }
        if let image = resources.alipayDonationImage {
            codes.append(DonationCode(id: "alipay", image: image, title: "支付宝捐赠收款码", label: "支付宝"))
        }
        return codes
    }

    var body: some View {
        ZStack {
            content
            if let enlargedCode {
                DonationCodeLightbox(code: enlargedCode) { self.enlargedCode = nil }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: enlargedCode?.id)
    }

    private var content: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text("LaunchHub").font(.title.bold())
                if let version = resources.version, !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("版本 \(version)").font(.body).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text("应用版本信息缺失").foregroundStyle(.red)
                }
            }
            if !donationCodes.isEmpty {
                VStack(spacing: 8) {
                    Text("如果 LaunchHub 对你有帮助，欢迎请作者喝杯咖啡")
                    HStack(spacing: 12) {
                        ForEach(donationCodes) { code in
                            DonationCodeButton(code: code) { enlargedCode = code }
                        }
                    }
                    Text("点击按钮查看收款码")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(spacing: 4) {
                Text("喜欢的话，欢迎到 GitHub 点个 Star 支持一下")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Link(destination: AboutResources.repositoryURL) {
                    Text("https://github.com/buyilihao/LaunchHub").font(.callout)
                }
                .accessibilityLabel("GitHub 仓库：\(AboutResources.repositoryURL.absoluteString)")
            }
        }
    }
}

/// 关于页捐赠入口：文字按钮，点击后弹出收款码大图。
private struct DonationCodeButton: View {
    let code: DonationCode
    let enlarge: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: enlarge) {
            Text(code.label)
                .font(.callout.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 18)
                .padding(.vertical, 7)
                .background(Capsule().fill(Color.accentColor.opacity(hovered ? 0.24 : 0.12)))
                .overlay(Capsule().stroke(Color.accentColor.opacity(hovered ? 0.9 : 0.45), lineWidth: 1))
                .scaleEffect(hovered && !reduceMotion ? 1.04 : 1)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovered = inside
            (inside ? NSCursor.pointingHand : NSCursor.arrow).set()
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
        .help("查看\(code.title)")
        .accessibilityLabel("\(code.title)，点击查看")
        .accessibilityHint("打开收款码大图")
    }
}

/// 收款码放大预览：覆盖关于页的暗色背景光箱，放大展示图片，点击空白处关闭。
private struct DonationCodeLightbox: View {
    let code: DonationCode
    let dismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture(perform: dismiss)
                .accessibilityLabel("关闭放大预览")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { dismiss() }
            VStack(spacing: 8) {
                Image(nsImage: code.image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .accessibilityLabel("放大后的\(code.title)")
                Text(code.title).font(.headline)
                Text("点击空白处关闭").font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .onTapGesture { }
        }
    }
}
