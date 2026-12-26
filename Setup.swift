import Foundation

struct Setup {
    let home: URL
    let bundle: URL
    var base: URL { home.appendingPathComponent("Library/Application Support/UU Remote WARP") }
    var work: URL { base.appendingPathComponent("Wi-Fi") }
    var monitor: URL { work.appendingPathComponent("UU 网络监测.app") }
    var agent: URL { home.appendingPathComponent("Library/LaunchAgents/local.uu-remote-wifi.plist") }
    var credential: URL { base.appendingPathComponent("config.json") }
    var tools: URL { bundle.appendingPathComponent("Contents/Helpers") }

    let fm = FileManager.default
    static let local = Setup(home: FileManager.default.homeDirectoryForCurrentUser, bundle: Bundle.main.bundleURL)

    func write(_ data: Data, to url: URL, permissions: Int = 0o600) throws {
        if (try? Data(contentsOf: url)) != data {
            try data.write(to: url, options: .atomic)
        }
        try fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    func job(_ label: String, args: [String], log: URL, path: URL) throws {
        let info: [String: Any] = [
            "Label": label, "ProgramArguments": args, "RunAtLoad": true, "KeepAlive": true,
            "StandardErrorPath": log.path, "StandardOutPath": log.path,
            "ThrottleInterval": 10, "WorkingDirectory": base.path
        ]
        try write(PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0), to: path)
    }

    func install() throws {
        let backup = work.appendingPathComponent("Repair")
        for directory in [base, work, backup, agent.deletingLastPathComponent()] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        for file in ["direct.profile", "campus.profile"] {
            let url = work.appendingPathComponent(file)
            let snapshot = backup.appendingPathComponent(file)
            if let data = try? Data(contentsOf: url), !data.isEmpty {
                if !fm.fileExists(atPath: snapshot.path) { try write(data, to: snapshot) }
            } else if let saved = try? Data(contentsOf: snapshot), !saved.isEmpty {
                try write(saved, to: url)
            } else {
                throw RepairProblem("缺少本机配置，请先完成首次设置。")
            }
        }
        let rules = work.appendingPathComponent("networks.json")
        if !fm.fileExists(atPath: rules.path) {
            try write(JSONEncoder().encode(Rules(networks: [])), to: rules)
        }

        // Preserve the existing monitor's macOS location grant when upgrading from 1.1.
        if !fm.isExecutableFile(atPath: monitor.appendingPathComponent("Contents/MacOS/Monitor").path) {
            let temp = work.appendingPathComponent(UUID().uuidString + ".app")
            try fm.copyItem(at: tools.appendingPathComponent(monitor.lastPathComponent), to: temp)
            if fm.fileExists(atPath: monitor.path) {
                _ = try fm.replaceItemAt(monitor, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: monitor)
            }
        }
        for tool in ["UUProxy", "usque"] {
            let data = try Data(contentsOf: tools.appendingPathComponent(tool))
            try write(data, to: base.appendingPathComponent(tool), permissions: 0o700)
        }
        try job("local.uu-remote-direct", args: [base.appendingPathComponent("UUProxy").path],
                log: base.appendingPathComponent("uu-proxy.log"),
                path: base.appendingPathComponent("local.uu-remote-direct.plist"))
        try job("local.uu-remote-warp", args: [base.appendingPathComponent("usque").path,
            "-c", credential.path, "l4-socks", "--bind", "127.0.0.1", "--port", "18797", "--system-dns"],
            log: base.appendingPathComponent("usque.log"), path: base.appendingPathComponent("local.uu-remote-warp.plist"))
        let log = work.appendingPathComponent("wifi.log")
        try job("local.uu-remote-wifi", args: ["/usr/bin/open", "-W", "-g", "-a", monitor.path, "--stderr", log.path],
                log: log, path: agent)
    }

    func start() throws {
        try install()
        let domain = "gui/\(getuid())"
        if try run("/bin/launchctl", ["print", domain + "/local.uu-remote-wifi"]).status != 0 {
            guard try run("/bin/launchctl", ["bootstrap", domain, agent.path]).status == 0 else {
                throw RepairProblem("无法启用 UU 网络监测。请在系统设置的「登录项与扩展」中允许后台运行。")
            }
        }
    }

    func register() throws {
        if fm.fileExists(atPath: credential.path) { return }
        let temp = base.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? fm.removeItem(at: temp) }
        let result = try run(base.appendingPathComponent("usque").path,
                             ["-c", temp.path, "register", "--accept-tos"], timeout: 40)
        guard result.status == 0, let data = try? Data(contentsOf: temp),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              config["private_key"] != nil, config["access_token"] != nil else {
            throw RepairProblem("WARP 注册失败，请检查能否访问 Cloudflare 后重试。国内优化线路仍可单独使用。")
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        try fm.moveItem(at: temp, to: credential)
    }
}

extension Setup {
    var configured: Bool {
        ["direct.profile", "campus.profile"].allSatisfy { name in
            [work, work.appendingPathComponent("Repair")].contains { dir in
                let file = dir.appendingPathComponent(name)
                return (try? Data(contentsOf: file).isEmpty) == false
            }
        }
    }

    // Treat UU's configuration as opaque. Never ship a developer profile.
    func capture(from source: URL = Services().profile) throws -> Data {
        let fd = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw RepairProblem("未找到可读取的配置。请在 UU 远程的代理设置里保存后再试。") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              (1...65536).contains(info.st_size),
              let data = try file.read(upToCount: 65537), data.count == info.st_size else {
            throw RepairProblem("UU 配置无效或不属于当前用户。请在当前账户重新保存。")
        }
        return data
    }

    func prepare(direct: Data, proxy: Data) throws {
        guard !direct.isEmpty, !proxy.isEmpty, direct != proxy else {
            throw RepairProblem("两份配置必须不同。请先在 UU 远程中保存新的代理设置。")
        }
        guard !configured else { throw RepairProblem("本机已有配置，请重新打开助手。") }
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try write(direct, to: work.appendingPathComponent("direct.profile"))
        try write(proxy, to: work.appendingPathComponent("campus.profile"))
    }
}
