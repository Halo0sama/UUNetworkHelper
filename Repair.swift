import AppKit
import SystemConfiguration

enum RepairStep: String, CaseIterable {
    case app = "检查 UU 客户端与活动会话"
    case network = "识别当前网络与切换规则"
    case profile = "准备 UU 网络配置"
    case proxy = "检查本地代理与备用线路"
    case write = "应用并校验 UU 配置"
    case api = "连接网易账号服务"
    case signal = "连接 UU 信令服务器"
    case restart = "重新启动 UU 远程"
    case account = "检查登录状态与后台服务"
    case devices = "验证客户端连接与设备列表"
}

struct RepairProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Repair {
    let progress: (RepairStep) -> Void
    private let app = "/Applications/UURemote.app"
    private let services = Services()
    private var cli: String { app + "/Contents/Helpers/uuyc-cli" }
    private let fm = FileManager.default

    private func application() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.uuremote")
            .first { $0.bundleURL?.path == app && !$0.isTerminated }
    }

    private func query(_ arguments: [String]) throws -> [String: Any] {
        let response = try run(cli, arguments + ["--json"], timeout: 4)
        guard response.status == 0,
              let json = try? JSONSerialization.jsonObject(with: Data(response.output.utf8)) as? [String: Any],
              json["success"] as? Bool == true, let data = json["data"] as? [String: Any] else {
            throw RepairProblem("UU 未响应「\(arguments.joined(separator: " "))」。请检查客户端是否已完成首次启动和登录。")
        }
        return data
    }

    private func checkIdle() throws {
        if application() == nil { return }
        let state = try query(["device", "status"])
        guard state["hasActiveConnections"] as? Bool == false else {
            throw RepairProblem("UU 正在远控，或无法确认会话状态。请结束远控后再试。")
        }
    }

    private func wait(_ seconds: Double, until condition: () throws -> Bool) rethrows -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if try condition() { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while ProcessInfo.processInfo.systemUptime < end
        return false
    }

    private func network() throws -> Live {
        guard let store = SCDynamicStoreCreate(nil, "UU repair" as CFString, nil, nil),
              ["IPv4", "IPv6"].contains(where: { family in
                  let key = "State:/Network/Global/" + family
                  let value = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
                  return value?["PrimaryInterface"] != nil
              }) else { throw RepairProblem("未检测到默认网络。请先连接 Wi-Fi 或有线网络。") }
        let label = services.launchDomain + "/local.uu-remote-wifi"
        if try run("/bin/launchctl", ["print", label]).status != 0 {
            let path = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/local.uu-remote-wifi.plist")
            guard try run("/bin/launchctl", ["bootstrap", services.launchDomain, path.path]).status == 0 else {
                throw RepairProblem("无法启动 UU 网络监测，请检查登录项和后台运行权限。")
            }
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("local.uu.networkRulesChanged"), object: nil, userInfo: nil, deliverImmediately: true)
        Thread.sleep(forTimeInterval: 0.7)
        var current: Live?
        guard wait(18, until: {
            current = try? JSONDecoder().decode(Live.self, from: Data(contentsOf: stateURL))
            guard let current else { return false }
            return abs(current.updated.timeIntervalSinceNow) < 24 && current.mode != "grace"
        }), let current else {
            throw RepairProblem("网络监测未更新，或 Wi-Fi 正在切换。请确认网络稳定并检查后台监测权限。")
        }
        if let issue = current.issue, issue.contains("定位") { throw RepairProblem(issue) }
        return current
    }

    private func ensureTemplates() throws {
        for name in ["campus.profile", "direct.profile"] {
            let file = folder.appendingPathComponent(name)
            let backup = folder.appendingPathComponent("Repair").appendingPathComponent(name)
            if let existing = try? Data(contentsOf: file), !existing.isEmpty { continue }
            guard let data = try? Data(contentsOf: backup), !data.isEmpty else {
                throw RepairProblem("本机缺少 \(name) 配置模板及备份。请恢复网络助手的本机数据。")
            }
            try data.write(to: file, options: .atomic)
        }
    }

    private func checkPort(_ port: String, job: String) throws {
        try services.setJob(job, running: true)
        func listening() -> Bool {
            (try? run("/usr/bin/nc", ["-z", "-G", "1", "127.0.0.1", port]).status) == 0
        }
        if listening() { return }
        let target = services.launchDomain + "/" + job
        guard try run("/bin/launchctl", ["kickstart", "-k", target]).status == 0,
              wait(6, until: listening) else {
            throw RepairProblem("本机端口 \(port) 未就绪。请检查 \(job) 的启动日志和端口占用。")
        }
    }

    private func probe(_ host: String, optimized: Bool) throws {
        let args = ["-q", "-s", "-o", "/dev/null", "--max-time", "9",
                    "--noproxy", optimized ? "" : "*", "--proxy", optimized ? "socks5h://127.0.0.1:18802" : "",
                    "-w", "%{http_code}", "https://" + host + "/"]
        let result = try run("/usr/bin/curl", args, timeout: 11)
        guard result.status == 0, let code = Int(result.output), (200...499).contains(code) else {
            let hint: String
            switch result.status {
            case 6: hint = "域名解析失败"
            case 7, 97: hint = "连接或代理协商失败"
            case 28: hint = "连接超时，请检查校园网认证"
            case 35, 60: hint = "TLS 握手或证书验证失败"
            default: hint = "服务未正常响应"
            }
            throw RepairProblem("\(host) · \(hint)（curl \(result.status)，HTTP \(result.output)）")
        }
    }

    private func restart() throws {
        if let running = application() {
            try checkIdle()
            guard running == application(), kill(running.processIdentifier, SIGTERM) == 0,
                  wait(7, until: { self.application() == nil }) else {
                throw RepairProblem("UU 未能退出。请从 UU 菜单退出客户端，再重试修复。")
            }
        }
        guard try run("/usr/bin/open", ["-g", "-a", app]).status == 0,
              wait(10, until: { self.application() != nil }) else {
            throw RepairProblem("macOS 无法启动 UU 远程，请从「应用程序」打开它并完成首次启动。")
        }
    }

    private func verifyLogin() throws {
        var status: [String: Any]?
        let ok = wait(15) {
            status = try? query(["status"])
            return status?["isLoggedIn"] as? Bool == true && status?["serviceStatus"] as? String == "running"
                && status?["networkStatus"] as? String == "connected"
        }
        if ok { return }
        guard let status else { throw RepairProblem("UU 客户端启动后未响应，请确认已完成首次启动。") }
        if status["isLoggedIn"] as? Bool != true { throw RepairProblem("请在 UU 远程完成登录，然后再次点击修复。") }
        if status["serviceStatus"] as? String != "running" { throw RepairProblem("UU 后台服务未运行，请检查 UU 的后台运行权限。") }
        throw RepairProblem("UU 报告网络未连接，请检查是否已完成网络认证。")
    }

    private func connected(_ optimized: Bool) throws -> Bool {
        guard let pid = application()?.processIdentifier else { return false }
        let result = try run("/usr/sbin/lsof", [
            "-b", "-nP", "-a", "-p", String(pid), "-iTCP", "-sTCP:ESTABLISHED", "-Fn"
        ], timeout: 4)
        guard result.status == 0 || result.status == 1 else {
            throw RepairProblem("读取 UU 客户端连接失败（lsof \(result.status)）。")
        }
        return result.output.split(separator: "\n").contains { line in
            guard line.hasPrefix("n"), let peer = line.components(separatedBy: "->").last,
                  line.contains("->") else { return false }
            if optimized { return peer == "127.0.0.1:18802" }
            return peer.hasSuffix(":443") && !peer.hasPrefix("127.") && !peer.hasPrefix("[::1]")
        }
    }

    func perform() throws -> String {
        progress(.app)
        guard fm.isExecutableFile(atPath: cli) else {
            throw RepairProblem("找不到 UU 远程或其命令行组件，请检查 /Applications/UURemote.app。")
        }
        try checkIdle()
        progress(.network)
        try Setup.local.start()
        let rules = try Rules.load()
        let state = try network()
        let optimized = state.mode == "campus" || (state.mode == "pending" && rules.matches(state.name ?? ""))
        progress(.profile)
        try ensureTemplates()
        let mode: Services.Mode = optimized ? .campus : .direct
        if !fm.fileExists(atPath: services.profile.path) {
            if !fm.fileExists(atPath: services.profile.deletingLastPathComponent().path) {
                guard try run("/usr/bin/open", ["-g", "-a", app]).status == 0,
                      wait(8, until: { fm.fileExists(atPath: services.profile.deletingLastPathComponent().path) }) else {
                    throw RepairProblem("UU 尚未建立本机配置目录，请打开 UU 完成首次启动。")
                }
            }
            try services.initializeProfile(mode)
        }
        progress(.proxy)
        if optimized {
            try checkPort("18802", job: "local.uu-remote-direct")
            if rules.warp { try checkPort("18797", job: "local.uu-remote-warp") }
        }
        progress(.write)
        try services.applyProfile(mode)
        let expected = try Data(contentsOf: folder.appendingPathComponent(mode.rawValue + ".profile"))
        guard try Data(contentsOf: services.profile) == expected else {
            throw RepairProblem("UU 配置写入后校验失败。请检查配置目录的读写权限。")
        }
        progress(.api)
        try probe("api.nrd.nie.163.com", optimized: optimized)
        progress(.signal)
        try probe("sig-3303-d.nrd.nie.163.com", optimized: optimized)
        progress(.restart)
        let current = try JSONDecoder().decode(Live.self, from: Data(contentsOf: stateURL))
        guard current.name == state.name, current.mode == mode.rawValue || current.mode == "pending" else {
            throw RepairProblem("修复期间网络发生变化，请等待 Wi-Fi 稳定后重试。")
        }
        try restart()
        progress(.account)
        try verifyLogin()
        progress(.devices)
        var devices: [[String: Any]]?
        var online = 0
        var socket = false
        let ok = try wait(18) {
            socket = try connected(optimized)
            devices = (try? query(["device", "list"]))?["items"] as? [[String: Any]]
            online = devices?.filter { $0["isOnline"] as? Bool == true }.count ?? 0
            return socket && online > 0
        }
        guard let devices else { throw RepairProblem("已登录，但 UU 未能返回设备列表。请检查账号状态。") }
        guard socket else { throw RepairProblem("探测通过，但 UU 客户端未在所选线路建立有效连接。请检查 UU 的网络代理设置。") }
        guard ok else {
            throw RepairProblem("已连接，列表有 \(devices.count) 台设备、0 台在线。请核对手机端账号和被控端状态，暂时无法确认在线状态已同步。")
        }
        return "已连接 · \(optimized ? "优化线路" : "UU 直连") · \(online) / \(devices.count) 台设备在线"
    }
}
