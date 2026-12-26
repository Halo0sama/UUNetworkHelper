# UU 网络助手

在指定的 Wi-Fi 下自动切换网易 UU 远程的代理设置。回到家、切到手机热点或插上网线时，自动恢复 UU 直连。系统代理和其他应用的网络设置保持不变。

**macOS 13+** · **Apple Silicon / Intel** · **SwiftUI** · **MIT**

[下载预览版](https://github.com/Halo0sama/UUNetworkHelper/releases) · [首次设置](#首次设置) · [从源码构建](#从源码构建) · [停用与卸载](#停用与卸载)

<p align="center">
  <img src="docs/panel.png" width="530" alt="UU 网络助手主面板，示例网络 Studio Wi-Fi 正在使用优化线路，断线缓冲为 20 秒">
</p>

例如，工作室 Wi-Fi 下的 UU 设备列表经常加载失败，但家里的网络正常。把工作室的网络名加入列表即可。短暂断线时，助手默认等待 20 秒再切回直连，避免在两个接入点之间反复切换。

| 功能 | 行为 |
| --- | --- |
| 自动切换 | 完整匹配 Wi-Fi 名称，区分大小写。其他主网络使用直连 |
| 检测连接 | 显示当前线路到 UU 信令服务的 TLS 握手耗时 |
| 一键修复 | 检查活动会话、线路和客户端状态，重新应用配置、重启 UU 并核对设备列表 |
| 备用线路 | 可选 Cloudflare WARP，初始关闭。启用前需要同意服务条款并注册设备 |

这是独立开发的第三方工具，与网易或 Cloudflare 无隶属关系。当前版本为预览版，依赖 UU 客户端的配置文件格式和命令行组件，升级客户端后可能需要重新设置。

## 首次设置

1. 将网易 UU 远程安装到 `/Applications/UURemote.app`，完成首次登录并结束远控会话。若原来使用自定义代理，先自行记下设置。
2. 从 [Releases](https://github.com/Halo0sama/UUNetworkHelper/releases) 下载 Universal ZIP，解压并打开「UU 网络助手」。预览版使用本地临时签名，未经 Apple 公证，系统可能阻止打开。也可在本机从源码构建。
3. 在 **UU 远程** 的代理设置中关闭代理并保存，回到助手点击 **读取直连**。
4. 在 **UU 远程** 中选择 SOCKS5，地址填 `127.0.0.1`，端口填 `18802`，用户名和密码留空。保存后回到助手，点击 **读取代理**。
5. 点击 **保存并启用监测**，允许「UU 网络监测」通过定位权限识别 Wi-Fi 名称。点击 **加入当前 Wi-Fi** 或手动添加网络名，然后点击 **检测连接**。

<details>
<summary>查看首次设置界面</summary>

<img src="docs/setup.png" width="530" alt="读取直连和本地代理两份配置的引导页">

</details>

助手只检查两份文件是否有效且内容不同，无法解析其中的代理选项。请按顺序保存。如果中途取消，请在 UU 中手动关闭刚设置的代理。若已存在完整的本机模板，重新打开会直接进入主面板。

## 线路与数据

- 后台监测读取当前 Wi-Fi 名称和主网络接口。优化模式下，UU 使用监听在 `127.0.0.1:18802` 的 SOCKS5 代理。部分 UU 域名使用 [内置服务地址表](Proxy.swift)，服务端地址变化可能导致连接失败。
- WARP 默认关闭。启用后，[usque](https://github.com/Diniboy1123/usque) 在 `127.0.0.1:18797` 提供备用线路。未匹配地址或首选连接失败时，流量可能经过 Cloudflare。关闭时这类请求可能失败。两个本地端口均无密码，其他本机进程也可能访问。
- 网络名单、状态、日志、代理模板和可选的 WARP 设备凭据位于 `~/Library/Application Support/UU Remote WARP/`。请勿将此目录、完整日志、凭据或真实设备列表附在 Issue 中。
- 切换时会改写 `/Users/Shared/UURemote/Shared/pub/proxy.config`。助手不随包分发个人代理配置。多人共用同一 Mac 时，请避免多个账户同时管理这个文件。
- 修复会检查远控会话，并可能重启 UU。请在能直接操作这台 Mac 时使用。修复最后一步需要账号下至少一台设备在线，全部离线时无法确认同步。

## 从源码构建

需要 macOS、带 macOS SDK 的 Xcode 命令行工具和 Python 3。在仓库根目录运行以下命令。

```bash
./test.sh
./build.sh
```

默认生成 `dist/UU 网络助手.app`。再次构建可用 `./build.sh dist-next` 指定新目录，脚本不会覆盖已有应用或自动安装。首次构建通过 `curl` 下载 usque v4.2.1 两个架构的发布包，在合并前检查 SHA-256。需要代理时可设置 `HTTPS_PROXY`。

[离线测试](Tests/Smoke.swift) 使用临时目录，覆盖网络名匹配、异常文件、首次配置、权限和备份恢复。测试不会启动登录项、注册 WARP 或操作实际的 UU 会话。

## 停用与卸载

**临时停用**　关闭自动切换，等状态显示「UU 直连」。关闭窗口不会停止监测。

**彻底卸载**　结束远控并退出助手。在终端依次运行以下命令，卸载当前用户的三个后台任务。未启用的任务可能提示找不到对应服务。

```bash
launchctl bootout "gui/$(id -u)/local.uu-remote-wifi"
launchctl bootout "gui/$(id -u)/local.uu-remote-direct"
launchctl bootout "gui/$(id -u)/local.uu-remote-warp"
```

在「活动监视器」确认「UU 网络监测」已退出，必要时退出该进程。在 UU 中恢复原来的代理设置。然后用访达移走以下项目。

- `~/Library/LaunchAgents/local.uu-remote-wifi.plist`
- `~/Library/Application Support/UU Remote WARP/`，其中包含本地模板和可选的设备凭据
- `UU 网络助手.app`

## 许可与致谢

项目源码按 [MIT](LICENSE) 发布。构建时使用 [Diniboy1123/usque v4.2.1](https://github.com/Diniboy1123/usque/releases/tag/v4.2.1)，其 [MIT 许可](Resources/usque-LICENSE.md) 随应用分发。网易 UU 远程客户端需另行安装。
