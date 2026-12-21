// 应用来源实时监听器：结合 FSEvents 目录流与符号链接 inode 监控（DispatchSource），驱动增量或恢复扫描。
// 不依赖轮询定时器，在枚举前安装监听以确保扫描期间发生的文件系统变动完整保留。
import Foundation
import CoreServices
import Darwin

/// 通过 FSEvents 批量接收文件系统变更（无定时轮询或切回重扫）；监听在枚举前建立，确保扫描期间的变更不遗漏。
@MainActor final class ApplicationSourceMonitor {
    private var stream: FSEventStreamRef?
    private var linkWatches: [DispatchSourceFileSystemObject] = []
    private var watchRevision = 0
    private var plan: ApplicationSourceWatchPlan?
    private var configuration: ApplicationSourceConfiguration?
    private var needsPlanRefresh = false
    private var needsStreamRestart = false
    private let defaults: [String]
    private let changed: (ApplicationSourceChanges) -> Void
    private let failure: (String) -> Void
    private(set) var planRevision = 0
    private(set) var streamRevision = 0

    init(defaults: [String] = SourceSelection.defaultRoots, changed: @escaping (ApplicationSourceChanges) -> Void, failure: @escaping (String) -> Void) {
        self.defaults = defaults; self.changed = changed; self.failure = failure
    }

    isolated deinit { stop() }

    /// 按最新来源配置更新监听计划；仅在监听目录、链接集合变化或已标记流失效时重建底层流。
    @discardableResult func configure(_ configuration: ApplicationSourceConfiguration, knownApplications: Set<String> = []) throws -> ApplicationSourceUpdate {
        if self.configuration == configuration, !needsPlanRefresh, !needsStreamRestart, plan != nil {
            return ApplicationSourceUpdate(streamRestarted: false, scan: nil)
        }
        let scan: ApplicationSourceChanges?
        if let previous = self.configuration {
            if previous.sources != configuration.sources || previous.disabled != configuration.disabled { scan = .complete }
            else {
                let changedReferences = configuration.references.subtracting(previous.references).subtracting(knownApplications)
                    .union(previous.references.subtracting(configuration.references))
                scan = changedReferences.isEmpty ? nil : .changed(changedReferences)
            }
        } else { scan = .complete }
        let next = try ApplicationSourceWatchPlan(configuration: configuration, defaults: defaults)
        planRevision += 1
        if next.directories == plan?.directories, next.links == plan?.links, !needsStreamRestart {
            plan = next; self.configuration = configuration; needsPlanRefresh = false
            return ApplicationSourceUpdate(streamRestarted: false, scan: scan)
        }
        var replacementLinks: [DispatchSourceFileSystemObject] = []
        let revision = watchRevision + 1
        do {
            for path in next.links {
                let descriptor = open(path, O_EVTONLY | O_SYMLINK)
                guard descriptor >= 0 else { throw LayoutError.invalid("无法监听来源链接 \(path)：\(String(cString: strerror(errno)))") }
                // 直接监控符号链接自身的 inode；否则监听其父目录可能会将 /var/... 意外扩大为对整个根目录 / 的递归监听。
                let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                    eventMask: [.write, .delete, .rename, .attrib, .revoke], queue: .main)
                source.setCancelHandler { close(descriptor) }
                source.setEventHandler { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.watchRevision == revision else { return }
                        self.invalidateRoots(); self.changed(.recovery)
                    }
                }
                source.resume(); replacementLinks.append(source)
            }
        } catch { replacementLinks.forEach { $0.cancel() }; throw error }
        let replacement: FSEventStreamRef?
        do { replacement = try makeStream(directories: next.directories) }
        catch { replacementLinks.forEach { $0.cancel() }; throw error }
        stop()
        stream = replacement; linkWatches = replacementLinks; plan = next; self.configuration = configuration
        needsPlanRefresh = false; needsStreamRestart = false
        streamRevision += 1
        return ApplicationSourceUpdate(streamRestarted: true, scan: scan)
    }

    /// 创建并启动主队列 FSEvents 流，启用文件级事件与根目录变更通知（0.3s 合并延迟）。
    private func makeStream(directories: [String]) throws -> FSEventStreamRef? {
        guard !directories.isEmpty else { return nil }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let replacement = FSEventStreamCreate(kCFAllocatorDefault, { _, pointer, count, paths, flags, _ in
            guard let pointer else { return }
            let paths = unsafeBitCast(paths, to: NSArray.self) as! [String]
            MainActor.assumeIsolated {
                Unmanaged<ApplicationSourceMonitor>.fromOpaque(pointer).takeUnretainedValue().receive(paths: paths, flags: Array(UnsafeBufferPointer(start: flags, count: count)))
            }
        }, &context, directories as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else {
            throw LayoutError.invalid("无法创建应用来源变更监听")
        }
        FSEventStreamSetDispatchQueue(replacement, .main)
        guard FSEventStreamStart(replacement) else {
            FSEventStreamInvalidate(replacement); FSEventStreamRelease(replacement)
            throw LayoutError.invalid("无法启动应用来源变更监听")
        }
        return replacement
    }

    func stop() {
        watchRevision += 1
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        linkWatches.forEach { $0.cancel() }; linkWatches = []
        stream = nil; plan = nil; configuration = nil; needsPlanRefresh = false; needsStreamRestart = false
    }

    /// 标记监听计划与底层流失效，强制下次配置时重新解析路径并重建监听。
    func invalidateRoots() { needsPlanRefresh = true; needsStreamRestart = true }

    /// 处理 FSEvents 回调事件，区分需全量恢复的系统异常标志与可精确过滤的增量脏路径。
    func receive(paths: [String], flags: [FSEventStreamEventFlags]) {
        guard paths.count == flags.count, let plan else { failure("应用来源变更事件的数据不完整"); stop(); return }
        let rescanFlags = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
        let rootChanged = flags.contains { $0 & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUnmount) != 0 }
        // RootChanged 会使旧的 inode 监听失效，在重扫前重建流可转为监听替换后的目录或其最近存活祖先。
        if rootChanged { needsStreamRestart = true }
        if flags.contains(where: { $0 & rescanFlags != 0 }) {
            needsPlanRefresh = true; changed(.recovery); return
        }
        var dirty = Set<String>()
        for (path, flag) in zip(paths, flags) where flag & FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone) == 0 {
            let forms = Set([SourceSelection.lexicalPath(path), ApplicationScanner.entryPath(path), ApplicationScanner.identityPath(path)])
            guard forms.contains(where: { plan.includesEvent(at: $0, flags: flag) }) else { continue }
            dirty.formUnion(forms)
            if forms.contains(where: plan.topologyChanged) { needsPlanRefresh = true }
        }
        if !dirty.isEmpty { changed(.changed(dirty.union(plan.affectedReferences(paths: dirty)))) }
    }
}
