import Foundation

@main
struct Smoke {
    static func rejects(_ action: () throws -> Void) {
        do { try action() } catch { return }
        fatalError("unexpectedly accepted invalid input")
    }

    static func main() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }

        var rules = Rules(networks: ["Studio", "图书馆", "é"])
        precondition(!rules.warp && rules.grace == 20 && rules.matches("图书馆"))
        precondition(!rules.matches("studio") && !rules.matches("Studio ") && !rules.matches("e\u{301}"))
        rules.enabled = false
        precondition(!rules.matches("Studio"))

        let setup = Setup(home: temp, bundle: temp.appendingPathComponent("Sample.app"))
        let direct = Data("sample-direct".utf8)
        let proxy = Data("sample-local".utf8)
        let source = temp.appendingPathComponent("mock")
        let link = temp.appendingPathComponent("link")
        try direct.write(to: source)
        let captured = try setup.capture(from: source)
        precondition(captured == direct)
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        rejects { _ = try setup.capture(from: link) }
        try Data().write(to: source)
        rejects { _ = try setup.capture(from: source) }
        try Data(repeating: 0, count: 65537).write(to: source)
        rejects { _ = try setup.capture(from: source) }
        rejects { try setup.prepare(direct: direct, proxy: direct) }
        precondition(!setup.configured)
        try setup.prepare(direct: direct, proxy: proxy)
        precondition(setup.configured)
        rejects { try setup.prepare(direct: proxy, proxy: direct) }

        let monitor = setup.tools.appendingPathComponent("UU 网络监测.app/Contents/MacOS/Monitor")
        try fm.createDirectory(at: monitor.deletingLastPathComponent(), withIntermediateDirectories: true)
        for tool in [monitor, setup.tools.appendingPathComponent("usque"), setup.tools.appendingPathComponent("UUProxy")] {
            try setup.write(Data("dummy".utf8), to: tool, permissions: 0o700)
        }
        try setup.install()
        let path = setup.work.appendingPathComponent("direct.profile")
        let attrs = try fm.attributesOfItem(atPath: path.path)
        precondition(attrs[.posixPermissions] as? Int == 0o600)
        try fm.removeItem(at: path)
        try setup.install()
        let restored = try Data(contentsOf: path)
        precondition(restored == direct)
        let rulesPath = setup.work.appendingPathComponent("networks.json")
        let initial = try JSONDecoder().decode(Rules.self, from: Data(contentsOf: rulesPath))
        precondition(initial.networks.isEmpty && !initial.warp)
        precondition(!fm.fileExists(atPath: setup.credential.path))
        let job = try PropertyListSerialization.propertyList(from: Data(contentsOf: setup.agent), format: nil) as! [String: Any]
        precondition(job["Label"] as? String == "local.uu-remote-wifi")
        print("PASS · SSID matching, profile validation, isolated install, permissions, recovery, WARP off")
    }
}
