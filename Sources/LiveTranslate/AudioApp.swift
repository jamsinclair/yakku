import AppKit
import CoreAudio
import Darwin

/// An app that Core Audio knows about, with every process that plays sound for it.
/// Browsers and Electron apps play through helper processes, so there can be several.
struct AudioApp: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage?
    let processes: [AudioObjectID]
    let isPlaying: Bool

    static func == (a: AudioApp, b: AudioApp) -> Bool {
        (a.id, a.name, a.processes, a.isPlaying) == (b.id, b.name, b.processes, b.isPlaying)
    }

    /// The name of an app that may not be running, or nil if it is not installed.
    @MainActor
    static func name(of id: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent
    }

    @MainActor
    static func all() -> [AudioApp] {
        var groups: [String: (app: NSRunningApplication, processes: [AudioObjectID], isPlaying: Bool)] = [:]
        for process in AudioObjectID.system.readObjectIDs(kAudioHardwarePropertyProcessObjectList) {
            guard let pid = process.read(kAudioProcessPropertyPID, initial: pid_t(0)),
                  pid != getpid(),
                  let app = owningApp(of: pid),
                  let id = app.bundleIdentifier
            else { continue }
            let isPlaying = process.read(kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) == 1
            var group = groups[id] ?? (app, [], false)
            group.processes.append(process)
            group.isPlaying = group.isPlaying || isPlaying
            groups[id] = group
        }
        return groups.map { id, group in
            AudioApp(
                id: id,
                name: group.app.localizedName ?? id,
                icon: menuIcon(for: group.app),
                processes: group.processes.sorted(),
                isPlaying: group.isPlaying
            )
        }
        .sorted { ($0.isPlaying ? 0 : 1, $0.name.lowercased()) < ($1.isPlaying ? 0 : 1, $1.name.lowercased()) }
    }

    @MainActor
    private static func menuIcon(for app: NSRunningApplication) -> NSImage? {
        let icon = app.icon?.copy() as? NSImage
        icon?.size = NSSize(width: 16, height: 16)
        return icon
    }

    /// The app a person would recognise as the source of this process's sound.
    @MainActor
    private static func owningApp(of pid: pid_t) -> NSRunningApplication? {
        // Helpers bundled inside an app: "Google Chrome.app/…/Google Chrome Helper.app" belongs to Chrome.
        if let path = executablePath(of: pid), let end = path.range(of: ".app/") {
            let bundle = URL(fileURLWithPath: String(path[..<end.lowerBound]) + ".app").standardizedFileURL
            if let app = regularApps().first(where: { $0.bundleURL?.standardizedFileURL == bundle }) {
                return app
            }
        }
        // System helpers live elsewhere (Safari plays through WebKit's GPU process), so ask who launched them.
        if let owner = responsiblePID(for: pid), let app = NSRunningApplication(processIdentifier: owner),
           app.activationPolicy == .regular
        {
            return app
        }
        return nil
    }

    @MainActor
    private static func regularApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    /// Not public API, so it is looked up at run time. Without it, only Safari-style helpers go missing.
    private static func responsiblePID(for pid: pid_t) -> pid_t? {
        typealias Function = @convention(c) (pid_t) -> pid_t
        guard let symbol = dlsym(
            UnsafeMutableRawPointer(bitPattern: -2), // RTLD_DEFAULT
            "responsibility_get_pid_responsible_for_pid"
        ) else { return nil }
        let owner = unsafeBitCast(symbol, to: Function.self)(pid)
        return owner > 0 ? owner : nil
    }
}
