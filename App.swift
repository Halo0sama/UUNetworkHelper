import Combine
import SwiftUI
import AppKit

#if !PREVIEW
@main
struct HelperApp: App {
    @State private var configured = Setup.local.configured
    var body: some Scene {
        Window("UU 网络助手", id: "main") {
            if configured { Panel() }
            else { FirstRun { configured = true } }
        }
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

#endif

struct Panel: View {
    @State private var rules = Rules(networks: [])
    @State private var live = Live()
    @State private var ready = false
    @State private var askRegistration = false
    @State private var registering = false
    @State private var message = ""
    @State private var editIndex: Int?
    @State private var draft = ""
    @State private var editing = false
    @State private var result = ""
    @State private var testing = false
    @State private var repairing = false
    @State private var repairText = ""
    @State private var failed = false
    @State private var repairStep = RepairStep.app
    @State private var showError = false
    private let accent = Color(red: 0.02, green: 0.52, blue: 0.50)
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    #if PREVIEW
    init() {
        _rules = State(initialValue: Rules(networks: ["Studio Wi-Fi", "Library"], warp: false))
        _live = State(initialValue: Live(name: "Studio Wi-Fi", mode: "campus"))
        _ready = State(initialValue: true)
    }
    #endif

    var optimized: Bool { live.mode == "campus" || live.mode == "grace" }
    var status: String {
        switch live.mode {
        case "campus": return "优化线路"
        case "grace": return "等待 Wi-Fi 恢复"
        case "direct": return "UU 直连"
        default: return "正在检查"
        }
    }

    func readState() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(Live.self, from: data),
              Date().timeIntervalSince(state.updated) < 35 else {
            live = Live(issue: "后台监测未响应，请检查系统的登录项。")
            return
        }
        if live.name != state.name || live.mode != state.mode { result = "" }
        live = state
    }

    func commit(_ change: (inout Rules) -> Void) {
        var next = rules
        change(&next)
        do {
            try next.save()
            rules = next
            message = ""
            result = ""
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("local.uu.networkRulesChanged"), object: nil,
                userInfo: nil, deliverImmediately: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { readState() }
        } catch { message = "保存失败，" + error.localizedDescription }
    }

    func edit(_ index: Int? = nil) {
        editIndex = index
        draft = index.map { rules.networks[$0] } ?? ""
        editing = true
    }

    var conflict: Bool {
        rules.networks.indices.contains { $0 != editIndex && rules.networks[$0].utf8.elementsEqual(draft.utf8) }
    }

    func toggleWarp(_ value: Bool) {
        if value && !FileManager.default.fileExists(atPath: Setup.local.credential.path) {
            askRegistration = true
        } else {
            commit { $0.warp = value }
        }
    }

    func registerWarp() {
        registering = true
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try Setup.local.register()
                DispatchQueue.main.async {
                    registering = false
                    commit { $0.warp = true }
                }
            } catch {
                let detail = error.localizedDescription
                DispatchQueue.main.async {
                    registering = false
                    message = detail
                }
            }
        }
    }

    func repair() {
        repairing = true
        failed = false
        repairText = ""
        result = ""
        repairStep = .app
        DispatchQueue.global(qos: .userInitiated).async {
            let worker = Repair { step in
                DispatchQueue.main.async { repairStep = step }
            }
            do {
                let summary = try worker.perform()
                DispatchQueue.main.async {
                    repairing = false
                    repairText = summary
                    readState()
                }
            } catch {
                let detail = (error as? SwitchError)?.description ?? error.localizedDescription
                DispatchQueue.main.async {
                    repairing = false
                    failed = true
                    repairText = detail
                    showError = true
                    readState()
                }
            }
        }
    }

    func test() {
        let proxy = optimized
        let original = live.name
        testing = true
        result = "正在检测信令服务器…"
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            process.arguments = ["-q", "-s", "-o", "/dev/null", "--max-time", "8",
                "--noproxy", proxy ? "" : "*", "--proxy", proxy ? "socks5h://127.0.0.1:18802" : "",
                "-w", "%{time_appconnect}", "https://sig-3303-d.nrd.nie.163.com/"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            var response = "信令握手失败，请检查网络"
            do {
                try process.run()
                let output = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0, let seconds = Double(String(decoding: output, as: UTF8.self)), seconds > 0 {
                    response = "信令握手 " + String(Int((seconds * 1000).rounded())) + " ms"
                }
            } catch { response = "无法启动检测" }
            let final = response
            DispatchQueue.main.async {
                testing = false
                result = original == live.name && proxy == optimized ? final : ""
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 14) {
                Image(systemName: optimized ? "wifi" : "arrow.up.right.circle")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(LinearGradient(colors: [.teal, accent], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 16))
                VStack(alignment: .leading, spacing: 5) {
                    Text(live.name ?? "未识别 Wi-Fi").font(.title2.bold()).lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(live.mode == "pending" ? Color.orange : accent).frame(width: 7, height: 7)
                        Text(status).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("打开 UU 远程") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/UURemote.app"))
                }
            }
            if let error = message.isEmpty ? live.issue : message {
                HStack {
                    Text(error).foregroundStyle(.orange).font(.callout).lineLimit(3)
                    Spacer()
                    if error.contains("定位") {
                        Button("定位设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 11) {
                    Toggle(isOn: Binding(get: { rules.enabled }, set: { value in commit { $0.enabled = value } })) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("自动切换").font(.headline)
                            Text("仅在列表中的 Wi-Fi 启用优化，其他网络使用 UU 直连。")
                                .foregroundStyle(.secondary).font(.callout)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.switch)
                    Divider()
                    ScrollView {
                        VStack(spacing: 5) {
                            if rules.networks.isEmpty {
                                Text("添加一个 Wi-Fi 来启用优化线路").foregroundStyle(.secondary).padding(.vertical, 32)
                            }
                            ForEach(rules.networks.indices, id: \.self) { i in
                                let name = rules.networks[i]
                                HStack(spacing: 10) {
                                    Image(systemName: "wifi").foregroundStyle(.secondary)
                                    Text(name).lineLimit(1)
                                    if let current = live.name, current.utf8.elementsEqual(name.utf8) {
                                        Text("当前网络").font(.caption).foregroundStyle(accent)
                                    }
                                    Spacer()
                                    Button { edit(i) } label: { Image(systemName: "pencil") }.help("编辑网络名称")
                                    Button { commit { $0.networks.remove(at: i) } } label: {
                                        Image(systemName: "minus.circle")
                                    }.help("移出列表")
                                }.buttonStyle(.borderless).padding(.horizontal, 6).frame(height: 30)
                            }
                        }
                    }.frame(height: 102)
                    HStack {
                        Button { edit() } label: { Label("添加网络", systemImage: "plus") }
                        if let name = live.name, !rules.networks.contains(where: { $0.utf8.elementsEqual(name.utf8) }) {
                            Button("加入当前 Wi-Fi") { commit { $0.networks.append(name) } }
                        }
                    }
                }.padding(9)
            }.disabled(!ready || repairing || registering)
            GroupBox {
                VStack(spacing: 12) {
                    Toggle(isOn: Binding(get: { rules.warp }, set: toggleWarp)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("免费 WARP 备用线路").font(.headline)
                            Text(registering ? "正在为本机注册免费设备…" : "国内线路失败或目标地址未知时使用。").font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.toggleStyle(.switch)
                    Divider()
                    HStack {
                        Text("Wi-Fi 短暂断开时保留优化")
                        Spacer()
                        Picker("缓冲时间", selection: Binding(get: { rules.grace }, set: { value in commit { $0.grace = value } })) {
                            ForEach([0, 5, 10, 20, 30, 60], id: \.self) { seconds in
                                Text(seconds == 0 ? "立即直连" : "\(seconds) 秒").tag(seconds)
                            }
                        }.labelsHidden().frame(width: 110)
                    }
                }.padding(9)
            }.disabled(!ready || repairing || registering)
            HStack(spacing: 12) {
                Button { repair() } label: {
                    Label("一键修复", systemImage: "wrench.and.screwdriver")
                }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!ready || repairing || testing || registering)
                if repairing {
                    ProgressView().controlSize(.small)
                    let number = (RepairStep.allCases.firstIndex(of: repairStep) ?? 0) + 1
                    Text("\(number) / \(RepairStep.allCases.count)  \(repairStep.rawValue)").font(.callout)
                } else if failed {
                    Button("查看原因 · " + repairStep.rawValue) { showError = true }
                        .buttonStyle(.link).foregroundStyle(.orange)
                } else if !repairText.isEmpty {
                    Label(repairText, systemImage: "checkmark.circle.fill").foregroundStyle(accent)
                } else {
                    Text("恢复网络配置并重启 UU，刷新设备列表。").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack {
                Button("检测连接") { test() }.disabled(repairing || testing || live.mode == "pending")
                Text(result.isEmpty ? "设置自动保存，关闭窗口后继续运行" : result)
                    .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button { NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("wifi.log")]) }
                    label: { Image(systemName: "doc.text.magnifyingglass") }.help("在访达中显示运行日志")
            }
        }
        .padding(23).frame(width: 530).tint(accent)
        #if !PREVIEW
        .onAppear {
            do {
                try Setup.local.start()
                rules = try Rules.load()
                ready = true
            } catch { message = "初始化失败，" + error.localizedDescription }
            readState()
        }
        .onReceive(timer) { _ in readState() }
        #endif
        .alert("为这台 Mac 启用免费 WARP？", isPresented: $askRegistration) {
            Button("查看服务条款") {
                NSWorkspace.shared.open(URL(string: "https://www.cloudflare.com/application/terms/")!)
            }
            Button("同意条款并注册") { registerWarp() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("需接受 Cloudflare 服务条款并联网注册。本机单独生成设备密钥，只保存在当前用户目录。")
        }
        .alert("修复停在「" + repairStep.rawValue + "」", isPresented: $showError) {
            Button("重试") { repair() }
            Button("关闭", role: .cancel) {}
        } message: { Text(repairText) }
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 14) {
                Text(editIndex == nil ? "添加 Wi-Fi" : "编辑 Wi-Fi").font(.title3.bold())
                TextField("Wi-Fi 名称（SSID）", text: $draft).textFieldStyle(.roundedBorder)
                Text(conflict ? "列表中已有这个名称" : "完整匹配名称，区分大小写。最多 32 字节。")
                    .foregroundStyle(.secondary).font(.callout)
                HStack {
                    Spacer()
                    Button("取消") { editing = false }.keyboardShortcut(.cancelAction)
                    Button("保存") {
                        commit { settings in
                            if let index = editIndex { settings.networks[index] = draft }
                            else { settings.networks.append(draft) }
                        }
                        editing = false
                    }.keyboardShortcut(.defaultAction).disabled(conflict || draft.isEmpty || draft.utf8.count > 32)
                }
            }.padding(22).frame(width: 370)
        }
    }
}

struct FirstRun: View {
    let finish: () -> Void
    @State private var direct: Data?
    @State private var proxy: Data?
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("设置 UU 网络助手", systemImage: "wifi").font(.title2.bold())
            Text("请先结束远控。在 UU 远程中依次保存以下两种网络设置，每次保存后回到这里读取。配置仅保存在这台 Mac。")
                .fixedSize(horizontal: false, vertical: true)
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("1   直连").bold()
                            Text("关闭 UU 远程的代理并保存。").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(direct == nil ? "读取直连" : "重新读取直连") {
                            do {
                                direct = try Setup.local.capture()
                                proxy = nil
                                problem = ""
                            } catch { problem = error.localizedDescription }
                        }
                    }
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("2   本地代理").bold()
                            Text("SOCKS5   127.0.0.1   端口 18802").monospaced().textSelection(.enabled)
                            Text("用户名和密码留空，保存后读取。").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(proxy == nil ? "读取代理" : "重新读取代理") {
                            do {
                                let candidate = try Setup.local.capture()
                                guard candidate != direct else { throw RepairProblem("两次读取的内容相同，请保存代理设置再试。") }
                                proxy = candidate
                                problem = ""
                            } catch {
                                proxy = nil
                                problem = error.localizedDescription
                            }
                        }.disabled(direct == nil)
                    }
                }.padding(10)
            }
            Text("启用后将添加当前用户的后台登录项，请允许「UU 网络监测」使用定位来识别 Wi-Fi。未添加网络时使用直连。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !problem.isEmpty { Text(problem).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("打开 UU 远程") { NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/UURemote.app")) }
                Spacer()
                Button("保存并启用监测") {
                    guard let direct, let proxy else { return }
                    do {
                        try Setup.local.prepare(direct: direct, proxy: proxy)
                        finish()
                    } catch { problem = error.localizedDescription }
                }.disabled(proxy == nil).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 530).tint(.teal)
    }
}
