import Foundation

struct SwitchError: Error, CustomStringConvertible {
    let description: String
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("\(Date()) \(message)\n".utf8))
}

func run(_ executable: String, _ arguments: [String], timeout: Double = 8) throws -> (status: Int32, output: String) {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    let deadline = DispatchWorkItem {
        if process.isRunning { process.terminate() }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
    defer { deadline.cancel() }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

struct Services {
    let directory = folder
    let launchDomain = "gui/\(getuid())"
    let profile = URL(fileURLWithPath: "/Users/Shared/UURemote/Shared/pub/proxy.config")
    enum Mode: String { case direct, campus }

    func setJob(_ name: String, running: Bool) throws {
        let launchctl = "/bin/launchctl"
        let service = "\(launchDomain)/\(name)"
        let loaded = try run(launchctl, ["print", service]).status == 0
        guard loaded != running else { return }
        let plist = directory.deletingLastPathComponent().appendingPathComponent("\(name).plist").path
        let arguments = running ? ["bootstrap", launchDomain, plist] : ["bootout", service]
        let result = try run(launchctl, arguments)
        guard result.status == 0 else {
            throw SwitchError(description: "\(arguments[0]) \(name) exited with \(result.status)")
        }
    }

    func initializeProfile(_ mode: Mode) throws {
        let template = directory.appendingPathComponent(mode.rawValue + ".profile")
        let data = try Data(contentsOf: template)
        let parent = profile.deletingLastPathComponent()
        guard !data.isEmpty, parent.resolvingSymlinksInPath().path == parent.path else {
            throw SwitchError(description: "UU 配置模板为空或目录异常。")
        }
        // Publish the complete file only if UU has not created one in the meantime.
        let temp = parent.appendingPathComponent(".uu-" + UUID().uuidString)
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temp) }
        if link(temp.path, profile.path) != 0 && errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    func applyProfile(_ mode: Mode) throws {
        let saved = directory.appendingPathComponent("\(mode.rawValue).profile")
        let data = try Data(contentsOf: saved)
        guard !data.isEmpty else { throw SwitchError(description: "本机 UU 代理模板为空。") }
        let descriptor = open(profile.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw SwitchError(description: "无法打开 UU 代理配置，请检查文件权限。")
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_size <= 65536 else {
            throw SwitchError(description: "UU 配置文件的所有者、类型或大小异常。")
        }
        let existing = try file.readToEnd() ?? Data()
        guard existing != data else { return }
        if mode == .campus {
            let listener = try run("/usr/bin/nc", ["-z", "-G", "1", "127.0.0.1", "18802"])
            guard listener.status == 0 else {
                throw SwitchError(description: "正在等待本地 SOCKS 代理启动。")
            }
        }

        // UU watches this inode for writes. Keep the inode when updating its saved proxy profile.
        try file.seek(toOffset: 0)
        do {
            try file.write(contentsOf: data)
            try file.truncate(atOffset: UInt64(data.count))
        } catch {
            try file.seek(toOffset: 0)
            try file.write(contentsOf: existing)
            try file.truncate(atOffset: UInt64(existing.count))
            throw error
        }
        try file.synchronize()
    }

    func apply(optimized: Bool, warp: Bool) throws {
        if optimized {
            try setJob("local.uu-remote-direct", running: true)
            try applyProfile(.campus)
        } else {
            try applyProfile(.direct)
            try setJob("local.uu-remote-direct", running: false)
        }
        try setJob("local.uu-remote-warp", running: optimized && warp)
    }
}
