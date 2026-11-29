# Windows 7 自用构建（Tailscale v1.104.4）

将 `.github/workflows/build-win7.yml`、`scripts/build-win7.sh` 和 `scripts/win7/wingoes-osversion.patch` 保持原路径推到自己的 GitHub 仓库即可，不需要推送整个 Tailscale 源码树，也不需要配置 secrets。工作流每次都会拉取 `LiuTangLei/tailscale` 的 `v1.104.4` 并核对提交，不会编译当前仓库里改动过的 Go 源码。

1. 在仓库启用 GitHub Actions。首次推送或修改上述任一文件会触发 64 位构建。
2. 手动重跑：把工作流放在默认分支，进入 **Actions → Build Tailscale for Windows 7 → Run workflow**。64 位 Win7 选 `amd64`，32 位选 `386`（可选目标，未验证）。
3. 运行成功后，在该次运行的 **Artifacts** 下载 `tailscale-1.104.4-win7-<架构>`，完整解压到同一目录。包含 `tailscale.exe`（命令行）、`tailscaled.exe`（服务端进程）、对应架构的 `wintun.dll`、许可证和 `SHA256SUMS`。不是 MSI，不含系统托盘 GUI，也不会自动注册系统服务。

脚本使用 `thongtech/go-legacy-win7 v1.27.3-1`（禁止自动切换至标准 Go），验证工具链和官方 Wintun 0.14.1 的 SHA-256，并检查生成的 EXE 的架构和 PE 最低系统/子系统版本为 6.1。CI 在 Linux 上交叉编译，不是 Win7 运行测试。先在目标机上用 `tailscale.exe version` 检查能否启动，再单独验证 `tailscaled.exe`、Wintun 驱动、路由和 DNS；CLI 能打印版本不代表 VPN 已经连通。

若旧包在代理检测时报 `wingoes.(*osVersionInfo).init` 和 `change in versioning scheme`，请确认新包的 `BUILD-INFO.txt` 含 `win7-osversion`。这个补丁让真实的 Windows 6.1 对 Win10/11 版本查询返回 `false`；它不改变 TPM 或 Wintun 行为。

如需在 Linux x86_64 主机复现，准备 Bash、Git、curl、GNU patch、GNU tar/coreutils、unzip 和 GNU binutils，从仓库根目录运行 `bash scripts/build-win7.sh amd64`。输出在 `dist/win7/amd64/`；再次运行前请移走旧输出。
