import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

@MainActor private final class AboutFixtureState: ObservableObject {
    @Published var revision = 0
    @Published var shown = true
}

private struct AboutFixture: View {
    @ObservedObject var state: AboutFixtureState
    let resources: () -> AboutResources
    var body: some View {
        VStack {
            Text("\(state.revision)")
            if state.shown { AboutView(resources: resources()) }
        }
    }
}

@main struct AboutResourceChecks {
    static func check(_ value: Bool, _ message: String) throws {
        if !value { throw NSError(domain: message, code: 1) }
    }

    static func imageData(type: UTType) throws -> Data {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw NSError(domain: "测试图片上下文创建失败", code: 1) }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        guard let image = context.makeImage() else { throw NSError(domain: "测试图片创建失败", code: 1) }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw NSError(domain: "测试图片编码器创建失败", code: 1)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw NSError(domain: "测试图片编码失败", code: 1) }
        return output as Data
    }

    @MainActor static func main() throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let bundleURL = root.appendingPathComponent("AboutFixture.bundle")
        let donateURL = bundleURL.appendingPathComponent("Contents/Resources/Donate")
        try FileManager.default.createDirectory(at: donateURL, withIntermediateDirectories: true)
        try imageData(type: .png).write(to: donateURL.appendingPathComponent("WeChat.png"))
        try imageData(type: .jpeg).write(to: donateURL.appendingPathComponent("alipay.jpg"))
        let info: [String: String] = ["CFBundleIdentifier": "local.launchhub.about-resource-check", "CFBundleShortVersionString": "1.2.3"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        guard let bundle = Bundle(url: bundleURL) else { throw NSError(domain: "关于页测试包无法读取", code: 1) }

        let state = AboutFixtureState()
        var loads = 0
        weak var loaded: AboutResources?
        let create = { () -> AboutResources in
            loads += 1
            let value = AboutResources(bundle: bundle); loaded = value
            return value
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 570, height: 570), styleMask: [], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AboutFixture(state: state, resources: create))
        window.contentView = host
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        settle()
        try check(loads == 1 && loaded?.version == "1.2.3"
                    && loaded?.wechatDonationImage != nil && loaded?.alipayDonationImage != nil
                    && loaded?.hasDonationImages == true,
                  "首次展示加载版本信息与捐赠收款码")
        try check(AboutResources.repositoryURL.absoluteString == "https://github.com/buyilihao/LaunchHub",
                  "GitHub 仓库地址正确")
        for revision in 1...20 { state.revision = revision; settle() }
        try check(loads == 1, "父视图反复更新不能重复读取关于页资源")
        state.shown = false; settle()
        try check(loaded == nil, "退出关于页后释放页面资源")
        state.shown = true; settle()
        try check(loads == 2, "重新进入页面创建一次新的资源生命周期")
        window.contentView = nil

        let missingVersionBundleURL = root.appendingPathComponent("MissingVersion.bundle")
        try FileManager.default.createDirectory(at: missingVersionBundleURL.appendingPathComponent("Contents"),
                                                withIntermediateDirectories: true)
        let missingInfo: [String: String] = ["CFBundleIdentifier": "local.launchhub.about-resource-check-missing"]
        try PropertyListSerialization.data(fromPropertyList: missingInfo, format: .xml, options: 0)
            .write(to: missingVersionBundleURL.appendingPathComponent("Contents/Info.plist"))
        guard let missingVersionBundle = Bundle(url: missingVersionBundleURL) else { throw NSError(domain: "缺失版本测试包无法读取", code: 1) }
        let missingResources = AboutResources(bundle: missingVersionBundle)
        try check(missingResources.version == nil && missingResources.wechatDonationImage == nil
                    && missingResources.alipayDonationImage == nil && !missingResources.hasDonationImages,
                  "缺失版本信息与捐赠图片时应返回 nil")
        print("PASS: about version/Donate image loading, missing fallback, GitHub URL, and hosted resource load/release lifecycle")
    }
}
