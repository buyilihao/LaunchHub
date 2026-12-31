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

/// “关于”设置页主体视图。
@MainActor struct AboutView: View {
    @StateObject private var resources: AboutResources

    init() { _resources = StateObject(wrappedValue: AboutResources()) }

    init(resources: @autoclosure @escaping () -> AboutResources) {
        // StateObject 仅在视图生命周期内求值一次资源加载器，
        // 即使父级 Store 发布变更重建 AboutView 也不会重复加载资源。
        _resources = StateObject(wrappedValue: resources())
    }

    var body: some View {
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
            if resources.hasDonationImages {
                VStack(spacing: 8) {
                    Text("如果 LaunchHub 对你有帮助，欢迎请作者喝杯咖啡")
                    HStack(alignment: .top, spacing: 16) {
                        if let image = resources.wechatDonationImage {
                            DonationCodeView(image: image, title: "微信捐赠收款码")
                        }
                        if let image = resources.alipayDonationImage {
                            DonationCodeView(image: image, title: "支付宝捐赠收款码")
                        }
                    }
                }
            }
            Link(destination: AboutResources.repositoryURL) {
                Text("GitHub：https://github.com/buyilihao/LaunchHub").font(.callout)
            }
            .accessibilityLabel("GitHub 仓库：\(AboutResources.repositoryURL.absoluteString)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 关于页捐赠收款码图片：限制高度并保持原始比例，附带平台说明。
private struct DonationCodeView: View {
    let image: NSImage
    let title: String

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .scaledToFit()
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .help(title)
            .accessibilityLabel(title)
    }
}
