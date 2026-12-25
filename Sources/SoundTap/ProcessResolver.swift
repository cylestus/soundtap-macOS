import AppKit
import Darwin

struct ProcessOwner {
    let id: String
    let name: String
    let path: String
}

private func outerAppPath(_ url: URL?) -> String? {
    guard let url = url else { return nil }
    let parts = url.standardizedFileURL.pathComponents
    guard let index = parts.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else { return nil }
    return NSString.path(withComponents: Array(parts.prefix(index + 1)))
}

private func ownerAtPath(_ path: String) -> ProcessOwner? {
    guard let bundle = Bundle(path: path) else { return nil }
    let id = bundle.bundleIdentifier ?? path
    guard id != Bundle.main.bundleIdentifier else { return nil }
    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
        ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    return ProcessOwner(id: id, name: name, path: path)
}

private func parentPID(_ pid: pid_t) -> pid_t? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.size
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
}

func processExecutablePath(_ pid: pid_t) -> String? {
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
    return String(cString: buffer)
}

func resolveAudioOwner(pid: pid_t, bundleID: String?, executable: String?) -> ProcessOwner? {
    var current = pid
    var seen = Set<pid_t>()
    var candidate: ProcessOwner?
    while current > 1, seen.insert(current).inserted {
        let app = NSRunningApplication(processIdentifier: current)
        let executableURL = processExecutablePath(current).map { URL(fileURLWithPath: $0) }
        if let path = outerAppPath(app?.bundleURL) ?? outerAppPath(executableURL),
           let owner = ownerAtPath(path) {
            if app?.activationPolicy == .regular { return owner }
            if candidate == nil { candidate = owner }
        }
        guard let parent = parentPID(current), parent != current else { break }
        current = parent
    }
    if let candidate = candidate { return candidate }

    let hint = ((bundleID ?? "") + " " + (executable ?? "")).lowercased()
    let browserID: String?
    if hint.contains("webkit") { browserID = "com.apple.Safari" }
    else if hint.contains("google chrome") || hint.contains("com.google.chrome") { browserID = "com.google.Chrome" }
    else { browserID = nil }
    guard let id = browserID,
          let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
          let path = outerAppPath(app.bundleURL) else { return nil }
    return ownerAtPath(path)
}
