# 安装 Zephyr + Claude Code 开发环境（给执行安装的 Claude 读）

你要在当前机器上装好一套能日常开发的环境。自己查、自己装、自己验证；本文给出固定版本、要装什么、验收标准和已知的坑。以 root 执行。用户说"按 install.md 装"即表示授权下面列出的系统改动。

也可以直接运行同目录的 `install.sh`（一键脚本），再用 `verify.sh` 检查；下面是让 Claude 自己动手装时的说明。

## 目标

- 开发板 ESP32-S3-DevKitC，目标名 `esp32s3_devkitc/esp32s3/procpu`
- Zephyr **v4.5.1**，Zephyr SDK **1.0.1**（工具链 `xtensa-espressif_esp32s3_zephyr-elf`、`arm-zephyr-eabi`）
- 安装目录：使用者的 `~/zephyr-lab`（路径不能含空格和中文）。装完属主必须是使用者，不是 root。约需 15 GB

## 要装什么

1. 系统包：`git curl xz-utils build-essential cmake pkg-config ninja-build device-tree-compiler gperf ccache clangd hostapd dnsmasq-base iw libnl-3-dev libnl-genl-3-dev libudev-dev tshark sigrok-cli`，Node 24+。
2. Python：用 `uv` 建 `.venv`（3.13），装 `west`、`esptool`、`pip` 和 Zephyr 的 base、run-test、build-test 依赖。
3. 源码：工作区清单仓库是 `zephyr/`，`west update` 只需 `hostap mbedtls tf-psa-crypto picolibc cmsis cmsis_6 hal_espressif hal_nordic nrf_wifi net-tools`；然后 `west packages pip --install`、`west blobs fetch hal_espressif` 和 `nrf_wifi`。
4. MCP Server，写进安装目录的 `.mcp.json`：

| 名称 | 来源 | 说明 |
|---|---|---|
| `zephyr-ai` | github.com/mssaleh/zephyr-ai，提交 `328693b` | 本地索引，查 API、Kconfig、设备树绑定 |
| `serial` | github.com/qarnet/serial-mcp，v0.9.4 有预编译版 | `--allowlist=/dev/ttyACM*,/dev/ttyUSB*,/dev/pts/*` |
| `zephyr-docs` | `https://zephyrproject.mcp.kapa.ai`（HTTP） | 用户自己用 `/mcp` 登录 |
| `wireshark` | `uv tool install wireshark-mcp` | |
| `embedded-debugger` | github.com/Adancurusul/embedded-debugger-mcp，tag v0.4.0 | 需 Rust 编译，编完可删工具链；启动参数 `serve` |

5. Skills，放 `.claude/skills/`：从 github.com/ksachdeva/zephyr-rtos-ai 取 `zephyr-` 开头的 `wifi net-socket netbuf shell-commands threading kernel-synchronization kernel-datapassing isr device-drivers`；从 zephyr-ai 插件的 `skills/` 取 `zephyr-build-flash devicetree kconfig debugging testing`。另有两个本仓库自带的。
6. 硬件访问：使用者加入 `dialout`、`plugdev`；udev 规则放行 USB 厂商号 `303a`。
7. Claude Code：使用者没有就装。
8. 复制 `project/`（见文末）。

## 已知的坑（照做能省几小时）

**Zephyr v4.5.1 要补三个上游提交**（浅克隆时 `git fetch --depth 2 origin <提交>`，再 `git diff 提交~1 提交 | git apply`）：
- `503407f26896769d3af8938c3bcdd6b207e47209`：关闭 AP 时死锁，shell 整个卡住
- `75d59e31dd842c276b67328bfdf7d52d97bb2904`、`0e5e2814d13bc90b49e6fa607093f84d3b5f3101`：`native_sim` Wi-Fi 支持 64 位

**下载**
- 只拉需要的提交（`--depth 1`），完整克隆太慢。
- `west sdk install` 要查 GitHub API，匿名额度用完会 403。直接下 sdk-ng 发布页的 `_minimal.tar.xz` 再跑它的 `setup.sh -t <工具链> -h -c`。
- `west blobs fetch` 自身没有超时，会卡死；外面套 `timeout 300` 重试。blob 要拉全整个模块。
- 国内网络：PyPI 设 `UV_INDEX_URL` 清华镜像；Go 设 `GOPROXY=https://goproxy.cn,direct`。
- 用 `native_sim/native/64`，不要装 32 位库（Ubuntu 上会连带升级 libc）。

**权限**
- uv 管理的 Python 默认落在 root 家目录，使用者用不了：设 `UV_PYTHON_INSTALL_DIR` 到安装目录内。
- 属主交给使用者后，root 运行 git 会报 `dubious ownership`。

**各工具**
- `zephyr-ai` 建索引会在个别绑定文件报 `missing 'type:'`：在 `zephyr/` 的 worktree 副本上补类型（如 `spi-max-frequency: int`）后重试，不改开发用的源码。运行时 `ZEPHYR_BASE` 指向该副本。
- `embedded-debugger`：`cargo install --git` 要指明包名 `embedded-debugger-mcp`。
- 要装 `jlink-mcp` 时用 `npx -y jlink-mcp`，它的插件装法是坏的；非登录 shell 找不到 nvm 的 `npx`，写绝对路径。
- `zephyr-agent-skills` 的插件清单装不上。
- clangd 不认识 GCC 参数：`zephyr/.clangd` 写 `CompileFlags: {Remove: [-mfp16-format=*, -fno-reorder-functions]}`。
- shell 脚本里不要用 `if ( set -e; … )` 判断一步是否成功，失败会被当成功。

## 验收（做完才算装好）

1. `zephyr/samples/net/wifi/shell` 编译到 `esp32s3_devkitc/esp32s3/procpu` 成功。
2. `west twister -p native_sim/native/64 --force-platform --enable-slow -T tests/net/wifi/interop --pytest-args=--wifi-setup=net-tools`：5/5 通过。会加载 `mac80211_hwsim`，跑完确认虚拟网卡已清掉。看实际通过数，跳过不算。
3. 每个本地 MCP 能握手并列出工具。
4. 以使用者身份能完成第 1 项。

最后汇报：装了什么、改了系统哪些地方、验收结果、哪些没做到。真板相关（烧录、串口、JTAG、射频）没有验证过，不要说成可用。

## 项目文件

把仓库的 `project/` 整个复制到安装目录（含隐藏的 `.claude/`）。里面是 `AGENTS.md`、`CLAUDE.md`、`env.sh`、权限与 MCP 启用设置、全部 Skills 和起步应用。第 5 条的 Skills 因此无需另外下载。

写仿真 Wi-Fi 测试时注意：虚拟射频 `zephyr,wifi-hwsim` 关掉 AP 后 STA 收不到断链事件；测 WPA2 要开 `CONFIG_WIFI_NM_WPA_SUPPLICANT_CRYPTO_ALT`；`Connected` 是异步输出，可能混在命令回显里，正则不要用 `^`。
