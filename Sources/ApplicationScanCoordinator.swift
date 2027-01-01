// 应用扫描协调器：串行化后台扫描批次、并发预解码新增/变更图标，并在来源配置漂移时丢弃过期快照。
// 承接目录监听与 Store 主动扫描请求，确保持续安装场景下界面更新不被饿死。
import AppKit

/// 串行调度扫描批次，并丢弃基于过期来源配置生成的快照。
@MainActor final class ApplicationScanCoordinator {
    private let configuration: () -> ApplicationSourceConfiguration
    private let applications: () -> [String: Application]
    private let prepare: () throws -> ApplicationSourceChanges?
    private let publish: ([String: Application], ApplicationScanResult) -> Void
    private let scanningChanged: (Bool) -> Void
    private let reportIssues: ([String]) -> Void
    private var scanning = false { didSet { scanningChanged(scanning) } }
    private var pendingApplicationChanges: ApplicationSourceChanges?
    private var applicationIcons: [String: (modified: Date?, image: NSImage)] = [:]
    private var issues: [String: String] = [:]
    private var watchIssue: String?
    private var reportedIssues: [String] = []

    init(configuration: @escaping () -> ApplicationSourceConfiguration,
         applications: @escaping () -> [String: Application],
         prepare: @escaping () throws -> ApplicationSourceChanges?,
         publish: @escaping ([String: Application], ApplicationScanResult) -> Void,
         scanningChanged: @escaping (Bool) -> Void,
         issues: @escaping ([String]) -> Void) {
        self.configuration = configuration
        self.applications = applications
        self.prepare = prepare
        self.publish = publish
        self.scanningChanged = scanningChanged
        self.reportIssues = issues
    }

    private func publishIssues() {
        var next = Array(issues.values).sorted()
        if let watchIssue { next.insert(watchIssue, at: 0) }
        guard next != reportedIssues else { return }
        reportedIssues = next
        reportIssues(next)
    }

    func reportMonitorFailure(_ message: String) {
        watchIssue = message
        publishIssues()
    }

    /// 合并待扫描变更并在后台线程执行扫描与图标预解码，完成后回到主线程提交快照。
    func scan(changes: ApplicationSourceChanges) {
        var requested = changes
        do {
            if let configurationChanges = try prepare() { requested = requested.merging(configurationChanges) }
            if watchIssue != nil { watchIssue = nil; publishIssues() }
        } catch {
            reportMonitorFailure("应用来源监听失败：\(error.localizedDescription)")
            return
        }
        guard !scanning else {
            pendingApplicationChanges = pendingApplicationChanges.map { $0.merging(requested) } ?? requested
            return
        }
        scanning = true
        let configuration = self.configuration()
        let currentApps = applications()
        let previousSearch = currentApps.mapValues { (name: $0.name, text: $0.searchText) }
        let previousIconRevisions = currentApps.mapValues(\.iconRevision)
        let existingShadows = currentApps.values.map {
            (icon: $0.icon, revision: $0.iconRevision, modified: $0.iconModified)
        }
        let cachedIconModified = applicationIcons.mapValues(\.modified)
        let work = requested
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = ApplicationScanner.scan(configuration: configuration, changes: work, previous: previousSearch)
            // 仅对新增、修改或图标已失效的应用在后台并发获取并光栅化图标。
            let pendingIcons = result.records.values.filter { record in
                if result.invalidatedIcons.contains(record.path) { return true }
                guard let existing = cachedIconModified[record.path] else { return true }
                return existing != record.modified
            }
            var decoded: [String: NSImage] = [:]
            if pendingIcons.count <= 2 {
                for record in pendingIcons {
                    decoded[record.path] = AppArtwork.decodedIcon(forFile: record.path)
                }
            } else {
                let lock = NSLock()
                let records = Array(pendingIcons)
                DispatchQueue.concurrentPerform(iterations: records.count) { index in
                    let path = records[index].path
                    let image = AppArtwork.decodedIcon(forFile: path)
                    lock.lock()
                    decoded[path] = image
                    lock.unlock()
                }
            }
            let decodedIcons = decoded
            // 新解码图标与既有图标均在后台预热烘焙阴影，避免首次展开文件夹时在主线程集中绘制。
            var shadowTargets = existingShadows
            for record in result.records.values where decodedIcons[record.path] != nil {
                let revision = previousIconRevisions[record.path].map { $0 &+ 1 } ?? 0
                shadowTargets.append((icon: decodedIcons[record.path]!, revision: revision, modified: record.modified))
            }
            DispatchQueue.global(qos: .utility).async {
                AppArtwork.prewarmShadowedIcons(shadowTargets)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // 增量结果仅在扫描启动时的来源配置未变化时有效；若来源或引用集合已变，
                // 需合并排队中的脏路径并重新发起全量对账扫描。
                guard self.configuration() == configuration else {
                    let retry = ApplicationSourceChanges.complete.merging(work)
                        .merging(self.pendingApplicationChanges ?? .changed([]))
                    self.pendingApplicationChanges = nil
                    self.scanning = false; self.scan(changes: retry); return
                }
                var applications = self.applications()
                for path in result.removed {
                    applications.removeValue(forKey: path)
                    self.applicationIcons.removeValue(forKey: path)
                }
                for record in result.records.values {
                    let previous = applications[record.path]
                    let invalidated = result.invalidatedIcons.contains(record.path)
                    let icon: NSImage
                    let revision: UInt64
                    if let cached = self.applicationIcons[record.path], cached.modified == record.modified, !invalidated {
                        icon = cached.image; revision = previous?.iconRevision ?? 0
                    } else {
                        icon = decodedIcons[record.path] ?? AppArtwork.decodedIcon(forFile: record.path)
                        revision = previous.map { $0.iconRevision &+ 1 } ?? 0
                        self.applicationIcons[record.path] = (record.modified, icon)
                    }
                    applications[record.path] = Application(id: record.path, name: record.name, icon: icon,
                        added: record.added, searchText: record.searchText, iconModified: record.modified, iconRevision: revision,
                        isSystem: record.isSystem)
                }
                self.publish(applications, result)
                if work.full {
                    self.issues = result.issues
                } else {
                    for key in result.checkedKeys { self.issues.removeValue(forKey: key) }
                    for (key, message) in result.issues { self.issues[key] = message }
                }
                self.publishIssues()
                let next = self.pendingApplicationChanges
                self.pendingApplicationChanges = nil
                self.scanning = false
                // 先提交当前有效快照再消费下一批合并变更，避免持续安装过程饿死可见进度。
                if let next { self.scan(changes: next) }
            }
        }
    }
}
