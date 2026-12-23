#!/usr/bin/env bash
# 一键安装 Zephyr v4.5.1 + ESP32-S3-DevKitC + Claude Code 开发环境（Ubuntu x86_64）。
# 中断后直接重跑。
#
#   sudo bash install.sh               # 装到当前用户的 ~/zephyr-lab
#   sudo bash install.sh --dir 路径    # 指定目录（不能含空格和中文）
#
# 国内网络可先设 PyPI 镜像（sudo 加 -E 才能带过去）：
#   export UV_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple
set -euo pipefail

OWNER="${SUDO_USER:-root}"
OWNER_HOME="$(getent passwd "$OWNER" | cut -d: -f6)"
DIR="$OWNER_HOME/zephyr-lab"
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) DIR="$2"; shift ;;
    -h|--help) sed -n '2,/^set /{/^#/p}' "$0"; exit 0 ;;
    *) echo "未知参数：$1" >&2; exit 2 ;;
  esac
  shift
done

# 实测过的版本
ZEPHYR_SHA=4e66dbffab0d56bca34990519c5d1cdcc98dcf36   # v4.5.1
BOARD=esp32s3_devkitc/esp32s3/procpu
# v4.5.1 缺的上游修复：关闭 AP 时死锁（shell 整个卡住）
ZEPHYR_FIXES="503407f26896769d3af8938c3bcdd6b207e47209"
NODE_MIRROR="${NODE_MIRROR:-https://nodejs.org/dist}"
SDK_VER=1.0.1
SERIAL_MCP_VER=v0.9.4
MODULES="hostap mbedtls tf-psa-crypto picolibc cmsis cmsis_6 hal_espressif hal_nordic nrf_wifi"
PKGS="git curl xz-utils build-essential cmake pkg-config ninja-build device-tree-compiler
      gperf ccache clangd 
      libudev-dev tshark"

step() { printf '\n\033[1m=== %s\033[0m\n' "$*"; }
retry() { local i; for i in 1 2 3 4 5; do "$@" && return 0; echo "第 $i 次失败，10 秒后重试：$*" >&2; sleep 10; done; return 1; }

[ "$(id -u)" = 0 ] || { echo "请用 root 运行" >&2; exit 1; }

step "1/7 系统包"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $PKGS
mkdir -p "$DIR/bin" "$DIR/logs" "$DIR/tools"
DIR="$(cd "$DIR" && pwd)"
# 缓存和用户级配置都收在安装目录里，不往任何人的家目录写；重跑时允许 root 操作用户所有的仓库
export HOME="$DIR/.home" GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'
mkdir -p "$HOME"
git config --global --replace-all safe.directory '*'   # 有些子进程不继承上面的 GIT_CONFIG_* 变量

step "2/7 项目文件"
# 已存在的文件不覆盖，保留你的修改
put() { if [ -e "$1" ]; then cat >/dev/null; else mkdir -p "$(dirname "$1")"; cat > "$1"; fi; }
cd "$DIR"
put AGENTS.md <<'EOF_AGENTS'
# Zephyr Wi-Fi 开发（ESP32-S3-DevKitC，Zephyr v4.5.1）

每条 Bash 命令前先 `source ./env.sh`。

## 目录
- `apps/`：应用，一个子目录一个。目录为空时从 `zephyr/samples/` 复制一个示例开始。
- `zephyr/`、`modules/`、`tools/`、`zephyr-sdk-*`：上游代码和工具链，不要改。
- `out/`：构建产物，每块板、每个应用单独目录。

## 命令
| 目的 | 命令 |
|---|---|
| 仿真测试（应用带 `tests.yaml` 时） | `ZEPHYR_TOOLCHAIN_VARIANT=host west twister -p native_sim/native/64 -T apps/<app> -O out/twister -c -i` |
| 编译到开发板 | `west build -p -b esp32s3_devkitc/esp32s3/procpu -d out/<app> apps/<app>` |
| 烧录（需用户确认） | `west flash -d out/<app>` |
| 调试 | 见 `esp32s3-board` skill |

## 工作方式
- API、Kconfig、设备树绑定先用 `zephyr-ai` MCP 查实，不凭记忆写。Skill 里的配置项可能过时，以查询结果和生成的 `out/<app>/zephyr/.config` 为准。
- 改代码后依次：仿真测试 → 交叉编译 → （有板子时）烧录、读串口验证。
- 汇报时写明做到哪一层；仿真通过不等于真板通过。`native_sim` 的虚拟射频不会产生真实断链事件。
- 串口和调试探针同一时间只给一个使用者；烧录前关闭串口会话。
- 禁止：`espefuse`、全片擦除、改分区表或 bootloader、安全启动和加密相关操作。需要时停下来问用户。
- Wi-Fi 密码、证书不写进代码、日志和提交。
EOF_AGENTS
put CLAUDE.md <<'EOF_CLAUDE'
@AGENTS.md
EOF_CLAUDE
put env.sh <<'EOF_ENV'
# 用法：source ./env.sh（bash、zsh 均可）
LAB="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
export ZEPHYR_BASE="$LAB/zephyr"
[ -d "$LAB/zephyr-sdk-1.0.1" ] && export ZEPHYR_SDK_INSTALL_DIR="$LAB/zephyr-sdk-1.0.1"
. "$LAB/.venv/bin/activate"
export PATH="$LAB/bin:$PATH"
EOF_ENV
put .claude/settings.json <<'EOF_SETTINGS'
{
  "permissions": {
    "ask": ["Bash(west flash:*)", "Bash(esptool:*)"],
    "deny": ["Bash(espefuse:*)", "Bash(espefuse.py:*)", "Bash(esptool erase_flash:*)", "Bash(esptool erase-flash:*)", "Bash(west flash --erase:*)"]
  }
}
EOF_SETTINGS
put .claude/skills/esp32s3-board/SKILL.md <<'EOF_BOARD'
---
name: esp32s3-board
description: 在 ESP32-S3-DevKitC 真板上烧录、读串口、调试 Zephyr 固件的步骤和排错。要接触硬件时使用。
---

# ESP32-S3-DevKitC（Zephyr v4.5.1）

> 这些步骤还没有在真板上验证过。第一次执行后，把实际结果和差异改进本文件。

## 接线
板上两个 USB 口：**UART 口**（日志默认走 `uart0`，一般是 `/dev/ttyUSB0`）和 **USB 口**（内置 USB-JTAG，一般是 `/dev/ttyACM0`）。烧录和看日志用 UART 口；JTAG 调试用 USB 口。

## 流程
1. `ls -l /dev/serial/by-id/` 确认是哪块板、哪个口。认不出来就停下问用户。
2. `west build -p -b esp32s3_devkitc/esp32s3/procpu -d out/<app> apps/<app>`
3. 关闭串口会话，`west flash -d out/<app> --esp-device /dev/ttyUSB0`
4. 用 `serial` MCP 以 115200 打开 UART 口，等启动横幅 `Booting Zephyr`，再发 shell 命令。
5. 验证 Wi-Fi：`wifi scan`、`wifi connect -s <ssid> -k 1 -p <psk>`、`wifi status`。密码向用户要，不写进文件。

## 调试
- `west debugserver -d out/<app>` 启动 OpenOCD（端口 3333），另一个终端 `west debug` 或 `xtensa-espressif_esp32s3_zephyr-elf-gdb`。
- `embedded-debugger` MCP：`backend=openocd`、`openocd_address=127.0.0.1:3333`。它的崩溃诊断只支持 Cortex-M，对本芯片无效，烧录和 RTT 也不支持该后端；读寄存器结果要和 GDB 对一下。
- 崩溃时先保存串口日志和匹配的 `zephyr.elf`，再复位。用 `xtensa-espressif_esp32s3_zephyr-elf-addr2line -e out/<app>/zephyr/zephyr.elf <地址>` 定位。

## 常见问题
- 没有权限打开串口：当前用户要在 `dialout` 组（部署脚本会加，需重新登录）。
- 进不了下载模式：按住 BOOT 再按 RESET。
- 编译报缺固件 blob：`west blobs fetch hal_espressif`。
EOF_BOARD
put .claude/skills/firmware-loop/SKILL.md <<'EOF_LOOP'
---
name: firmware-loop
description: 按“复现、修改、仿真、编译、上板、汇报”的顺序完成一个固件改动。
disable-model-invocation: true
---

# 固件改动闭环

1. 明确验收标准。能写成测试的写成 pytest 或 Ztest 用例，先跑出失败。
2. 查 API 和配置用 `zephyr-ai`，只改与需求相关的代码。
3. 仿真：对该应用跑 twister。核对实际执行的用例数，跳过和未运行不算通过。
4. 交叉编译到 `esp32s3_devkitc/esp32s3/procpu`，看 Flash 和 RAM 占用。
5. 有板子且用户同意时按 `esp32s3-board` 烧录验证。
6. 同一问题最多修 5 轮；环境故障或目标不明确时停下。
7. 汇报：改了什么、跑了哪些命令、通过数、哪些没验证。
EOF_LOOP
mkdir -p apps

# zephyr-ai 需要 Node 24+；sudo 下通常看不到用户的 nvm，先找再装
nb=$(ls -d "$OWNER_HOME"/.nvm/versions/node/*/bin 2>/dev/null | sort -V | tail -1 || true)
[ -z "$nb" ] || export PATH="$PATH:$nb"
[ ! -x "$DIR/tools/node/bin/node" ] || export PATH="$DIR/tools/node/bin:$PATH"
if [ "$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)" -lt 24 ]; then
  f=$(retry curl -fsSL "$NODE_MIRROR/latest-v24.x/SHASUMS256.txt" | grep -o 'node-v24[0-9.]*-linux-x64.tar.xz' | head -1)
  retry curl -fL -C - -o "tools/$f" "$NODE_MIRROR/latest-v24.x/$f"
  mkdir -p tools/node; tar xJf "tools/$f" -C tools/node --strip-components=1; rm -f "tools/$f"
  export PATH="$DIR/tools/node/bin:$PATH"
fi

step "3/7 Python 环境"
export PATH="$HOME/.local/bin:$PATH" UV_HTTP_TIMEOUT="${UV_HTTP_TIMEOUT:-120}"
[ -z "${UV_INDEX_URL:-}" ] || export PIP_INDEX_URL="$UV_INDEX_URL"
# Python 解释器放在安装目录内：否则 root 装出来的环境，普通用户用不了
export UV_PYTHON_INSTALL_DIR="$DIR/tools/uvpython" UV_PYTHON_PREFERENCE=only-managed
command -v uv >/dev/null || retry sh -c 'curl -LsSf https://astral.sh/uv/install.sh | sh'
[ -d .venv ] || uv venv --python 3.13 .venv
export VIRTUAL_ENV="$DIR/.venv" PATH="$DIR/.venv/bin:$DIR/bin:$PATH" ZEPHYR_BASE="$DIR/zephyr"
retry uv pip install -q pip west esptool

step "4/7 Zephyr 源码与模块"
# 只拉一个提交；上次中断留下的半成品目录也能接着拉
if [ "$(git -C zephyr rev-parse -q --verify HEAD 2>/dev/null)" != "$ZEPHYR_SHA" ]; then
  [ -d zephyr/.git ] || { git init -q zephyr; git -C zephyr remote add origin https://github.com/zephyrproject-rtos/zephyr; }
  retry git -C zephyr fetch -q --depth 1 origin "$ZEPHYR_SHA"
  git -C zephyr checkout -q FETCH_HEAD
fi
for c in $ZEPHYR_FIXES; do
  git -C zephyr cat-file -e "$c^" 2>/dev/null || retry git -C zephyr fetch -q --depth 2 origin "$c"
  if ! git -C zephyr diff "$c~1" "$c" | git -C zephyr apply --reverse --check 2>/dev/null; then
    git -C zephyr diff "$c~1" "$c" | git -C zephyr apply
    echo "已打补丁 ${c:0:10}"
  fi
done
retry uv pip install -q -r zephyr/scripts/requirements-base.txt \
  -r zephyr/scripts/requirements-run-test.txt -r zephyr/scripts/requirements-build-test.txt
[ -d .west ] || west init -l zephyr
retry west update --narrow -o=--depth=1 $MODULES
retry west packages pip --install

step "5/7 交叉编译工具链与固件 blob"
sdk="zephyr-sdk-$SDK_VER"
if [ ! -f "$sdk/.deploy-ok" ]; then
  # 不用 west sdk install：它要查 GitHub API，匿名额度用完会 403
  retry curl -fL -C - -o tools/sdk.tar.xz \
    "https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v$SDK_VER/zephyr-sdk-${SDK_VER}_linux-x86_64_minimal.tar.xz"
  [ -d "$sdk" ] || tar xJf tools/sdk.tar.xz
  retry "./$sdk/setup.sh" -t xtensa-espressif_esp32s3_zephyr-elf -t arm-zephyr-eabi -h -c
  touch "$sdk/.deploy-ok"; rm -f tools/sdk.tar.xz
fi
# blob 下载自身没有超时，靠 timeout + 重试（下过的会跳过）
retry timeout 300 west blobs fetch hal_espressif
retry timeout 300 west blobs fetch nrf_wifi

step "6/7 串口 MCP、Skills"
if [ ! -x bin/serial-mcp ]; then
  retry curl -fL -o bin/serial-mcp.tmp \
    "https://github.com/qarnet/serial-mcp/releases/download/$SERIAL_MCP_VER/serial-mcp-x86_64-linux"
  chmod +x bin/serial-mcp.tmp; mv bin/serial-mcp.tmp bin/serial-mcp
fi
RTOS_SKILLS="wifi net-socket netbuf shell-commands threading kernel-synchronization kernel-datapassing isr device-drivers"
if [ ! -d .claude/skills/zephyr-wifi ]; then
  rm -rf tools/zephyr-rtos-ai
  retry git clone -q --depth 1 https://github.com/ksachdeva/zephyr-rtos-ai tools/zephyr-rtos-ai
  for n in $RTOS_SKILLS; do cp -r "tools/zephyr-rtos-ai/skills/zephyr-$n" .claude/skills/; done
fi
# clangd 不认识这两个 GCC 参数
[ -f zephyr/.clangd ] || printf 'CompileFlags:\n  Remove: [-mfp16-format=*, -fno-reorder-functions]\n' > zephyr/.clangd

FAILED=""
# 不能写成 if ( set -e; ... )：if 条件里 bash 会忽略 set -e，中途失败会被当成成功
optional() {
  local name="$1" rc; shift
  set +e; ( set -e; "$@" ) >"logs/$name.log" 2>&1; rc=$?; set -e
  if [ $rc = 0 ]; then echo "  $name 完成"; else echo "  $name 失败，见 logs/$name.log"; FAILED="$FAILED $name"; fi
}

extra_wireshark() { UV_TOOL_DIR="$DIR/.uvtools" UV_TOOL_BIN_DIR="$DIR/bin" uv tool install -q wireshark-mcp; }
extra_debugger() {
  [ -x bin/embedded-debugger-mcp ] && return 0
  export RUSTUP_HOME="$DIR/tools/rustup" CARGO_HOME="$DIR/tools/cargo"
  retry sh -c 'curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --no-modify-path'
  retry "$CARGO_HOME/bin/cargo" install --git https://github.com/Adancurusul/embedded-debugger-mcp \
    --tag v0.4.0 embedded-debugger-mcp --locked --root "$DIR" --target-dir "$DIR/tools/cargo-target"
  rm -rf "$DIR/tools/rustup" "$DIR/tools/cargo" "$DIR/tools/cargo-target"
}
extra_zephyr_ai() {   # 需要 Node 24+
  [ -d tools/zephyr-ai ] || retry git clone -q https://github.com/mssaleh/zephyr-ai tools/zephyr-ai
  git -C tools/zephyr-ai checkout -q 328693b
  # 索引用的源码副本必须和 zephyr/ 同一版本
  if [ -d tools/zephyr-index-src ] && [ "$(git -C tools/zephyr-index-src rev-parse HEAD)" != "$ZEPHYR_SHA" ]; then
    git -C zephyr worktree remove --force "$DIR/tools/zephyr-index-src"
  fi
  python3 - "$DIR" <<'EOF_INDEX'
"""给 zephyr-ai 建索引。插件解析不了个别“基类”绑定（属性没写 type），
这里在源码副本上补齐标准属性的类型后重试；不改实际开发用的 zephyr/。"""
import re, subprocess, sys
from pathlib import Path
L = Path(sys.argv[1])
SRC = L / "tools/zephyr-index-src"
STD = {"reg": "array", "spi-max-frequency": "int", "interrupts": "array", "compatible": "string-array",
       "status": "string", "int-gpios": "phandle-array", "reset-gpios": "phandle-array", "vref-mv": "int",
       "#io-channel-cells": "int", "clock-frequency": "int", "label": "string"}
if not SRC.exists():
    subprocess.run(["git", "-C", L / "zephyr", "worktree", "add", "-q", "--detach", SRC, "HEAD"], check=True)
cmd = ["node", L / "tools/zephyr-ai/plugin/mcp/zephyr-ingest.mjs", "--zephyr", SRC, "--project-root", L,
       "--plugin-data", L / "tools/zephyr-ai-data", "--modules", L / "modules/hal/espressif"]
for _ in range(20):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode == 0:
        sys.exit(print(r.stderr.strip().splitlines()[-1] if r.stderr else r.stdout.strip().splitlines()[-1]))
    m = re.search(r"missing 'type:' for '([^']+)'.* in '([^']+\.yaml)'", r.stderr)
    if not m or m[1] not in STD:
        sys.exit(r.stderr[-600:])
    f = Path(m[2]); s = f.read_text()
    s2 = re.sub(rf'^(  "?{re.escape(m[1])}"?:\n)', rf"\1    type: {STD[m[1]]}\n", s, count=1, flags=re.M)
    if s2 == s:
        sys.exit(f"无法修补 {f}: {m[1]}")
    f.write_text(s2); print("补类型:", f.name, m[1], flush=True)
sys.exit("重试次数用完")
EOF_INDEX
  cat > bin/zephyr-ai-mcp <<'W'
#!/usr/bin/env bash
L="$(cd "$(dirname "$0")/.." && pwd)"
export ZEPHYR_AI_PLUGIN_ROOT="$L/tools/zephyr-ai/plugin" CLAUDE_PLUGIN_ROOT="$L/tools/zephyr-ai/plugin"
export ZEPHYR_AI_PLUGIN_DATA="$L/tools/zephyr-ai-data" ZEPHYR_AI_PROJECT_ROOT="$L" ZEPHYR_BASE="$L/tools/zephyr-index-src"
command -v node >/dev/null || PATH="$(ls -d "$HOME"/.nvm/versions/node/*/bin | tail -1):$PATH"
exec node "$L/tools/zephyr-ai/plugin/mcp/zephyr-mcp.mjs"
W
  chmod +x bin/zephyr-ai-mcp
  local n; for n in build-flash devicetree kconfig debugging testing; do
    [ -e ".claude/skills/zephyr-$n" ] || cp -r "tools/zephyr-ai/plugin/skills/zephyr-$n" .claude/skills/
  done
}

step "MCP Server"
optional zephyr-ai extra_zephyr_ai
optional wireshark-mcp extra_wireshark
optional embedded-debugger extra_debugger
step "7/7 MCP 配置"
python3 - "$DIR" <<'PY'
import json, os, sys
d = sys.argv[1]
s = {"serial": {"command": f"{d}/bin/serial-mcp", "args": ["--allowlist=/dev/ttyACM*,/dev/ttyUSB*,/dev/pts/*"]},
     "zephyr-docs": {"type": "http", "url": "https://zephyrproject.mcp.kapa.ai"}}
for name, args in (("wireshark-mcp", []), ("embedded-debugger-mcp", ["serve"]), ("zephyr-ai-mcp", [])):
    if os.path.exists(f"{d}/bin/{name}"):
        s[name.replace("-mcp-server", "").replace("-mcp", "")] = {"command": f"{d}/bin/{name}", "args": args}
p = f"{d}/.mcp.json"
cfg = json.load(open(p)) if os.path.exists(p) else {"mcpServers": {}}
new = [k for k in s if k not in cfg["mcpServers"]]   # 已有条目保持原样
for k in new:
    cfg["mcpServers"][k] = s[k]
json.dump(cfg, open(p, "w"), indent=2)
print("新增:", ", ".join(new) or "无")
PY

step "硬件访问与 Claude Code"
[ "$OWNER" = root ] || usermod -aG dialout,plugdev "$OWNER"
cat > /etc/udev/rules.d/60-zephyr-lab-espressif.rules <<'R'
# ESP32-S3 内置 USB-JTAG
SUBSYSTEM=="usb", ATTR{idVendor}=="303a", MODE="0660", GROUP="plugdev", TAG+="uaccess"
R
udevadm control --reload-rules 2>/dev/null || true
if ! su - "$OWNER" -c 'bash -ic "command -v claude"' >/dev/null 2>&1; then
  su - "$OWNER" -c 'curl -fsSL https://claude.ai/install.sh | bash' >logs/claude-install.log 2>&1 \
    || echo "  Claude Code 自动安装失败（见 logs/claude-install.log），请手动安装"
fi

[ "$OWNER" = root ] || chown -R "$OWNER:" "$DIR"

echo
if [ -n "$FAILED" ]; then echo "部署结束，但以下步骤失败：$FAILED"; exit 1; fi
cat <<MSG
部署完成：$DIR
下一步（用普通用户）：
  1. 注销并重新登录一次（串口权限生效）
  2. bash verify.sh            编译一个官方示例确认可用（可选）
  3. cd $DIR && source ./env.sh && claude   首次运行登录 Claude、批准 MCP，用 /mcp 登录 zephyr-docs
MSG

