import Foundation

@main struct ApplicationSourceChecks {
    @MainActor static func main() async {
        do {
            let root = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
            try await monitorChecks(root)
            try await danglingSourceChecks(root)
            try await scanChecks(root)
            try scannerChecks(root)
            try await incrementalChecks(root)
            try await offlineAliasChecks(root)
            print("PASS: live FSEvents discovery/reference retarget/root replacement, loss recovery, idle stability, scan coalescing")
        } catch { FileHandle.standardError.write(Data("FAIL: \(error.localizedDescription)\n".utf8)); exit(1) }
    }
}
