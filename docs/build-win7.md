# Windows 7 自用构建（默认 Tailscale v1.104.4）

将 `.github/workflows/build-win7.yml`、`scripts/build-win7.sh` 和 `scripts/win7/wingoes-osversion.patch` 保持原路径推到自己的 GitHub 仓库即可，不需要推送整个 Tailscale 源码树，也不需要配置 secrets。构建只拉取 `LiuTangLei/tailscale` 中指定的标签，不会使用同名分支。默认 `v1.104.4` 还会校验原先固定的提交；所有构建均在 `BUILD-INFO.txt` 记录实际标签和完整提交号。

1. 在仓库启用 GitHub Actions。推送上述构建文件的改动会自动构建 `v1.104.4`（64 位），不会自动跟随新版本。
2. 自选版本：将工作流放在**自己仓库的默认分支**，进入 **Actions → Build Tailscale for Windows 7 → Run workflow**。`upstream_tag` 可填 `1.104.7` 或 `v1.104.7`，也接受 `v1.104.7-tailcat.1` 这样的发布标签；不改则构建 `v1.104.4`。工作流的分支选择器选择本仓库的脚本版本，不是上游源码版本。64 位 Win7 选 `amd64`，32 位选 `386`（可选目标，未验证）。
3. 运行成功后，在该次运行的 **Artifacts** 下载对应版本和架构的包（如 `tailscale-1.104.7-win7-amd64`），完整解压到同一目录。包含 `tailscale.exe`（命令行）、`tailscaled.exe`（服务端进程）、对应架构的 `wintun.dll`、许可证和 `SHA256SUMS`。不是 MSI，不含系统托盘 GUI，也不会自动注册系统服务。

手动运行时，`toolchain_version` 留空即可按源码的 `go.mod` 自动选择 `thongtech/go-legacy-win7` 对应的 `-1` 发行包，推送触发时也沿用此方式。要覆盖自动选择，填写完整发行版本（如 `v1.27.4-1` 或 `1.27.4-1`）。请选满足源码 Go 最低要求的工具链；覆盖只改变工具链版本，不改变 Tailscale 标签或兼容补丁。

脚本按实际选中的发行版本校验 SHA-256：`1.27.3-1` 和 `1.27.4-1` 使用内置校验值，其他修订使用对应 GitHub 发布资产的校验值。版本不存在或无法校验时会停止，不会改用标准 Go。实际选用的版本会写入 `BUILD-INFO.txt`。`wingoes` 版本与 Win7 补丁不匹配时也会停止，需要先适配补丁。

脚本校验官方 Wintun 0.14.1 的 SHA-256，并检查生成的 EXE 的架构和 PE 最低系统/子系统版本为 6.1。CI 在 Linux 上交叉编译，不是 Win7 运行测试。先在目标机上用 `tailscale.exe version` 检查能否启动，再单独验证 `tailscaled.exe`、Wintun 驱动、路由和 DNS；CLI 能打印版本不代表 VPN 已经连通。

若旧包在代理检测时报 `wingoes.(*osVersionInfo).init` 和 `change in versioning scheme`，请确认新包的 `BUILD-INFO.txt` 含 `win7-osversion`。这个补丁让真实的 Windows 6.1 对 Win10/11 版本查询返回 `false`；它不改变 TPM 或 Wintun 行为。

如需在 Linux x86_64 主机复现，准备 Bash、Git、curl、Python 3、GNU patch、GNU tar/coreutils、unzip 和 GNU binutils，从仓库根目录运行 `bash scripts/build-win7.sh amd64 v1.104.7`，或省略标签使用默认版本。手动指定工具链的例子：`bash scripts/build-win7.sh amd64 v1.104.4 v1.27.4-1`。输出在 `dist/win7/<标签>/<架构>/`；再次构建同版本和架构前请移走旧输出。
