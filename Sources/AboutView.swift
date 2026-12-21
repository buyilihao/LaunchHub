// “关于”页面视图及资源加载器，展示应用名称与版本号。
// 通过 StateObject 隔离 Bundle 信息读取，避免父级 Store 更新触发重复读取。
import SwiftUI

/// 从 Bundle 一次性加载关于页版本字符串。
@MainActor final class AboutResources: ObservableObject {
    let version: String?

    init(bundle: Bundle = .main) {
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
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
        VStack(spacing: 8) {
            Text("Back2Launch").font(.title.bold())
            if let version = resources.version, !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("版本 \(version)").font(.body).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            } else {
                Text("应用版本信息缺失").foregroundStyle(.red)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
