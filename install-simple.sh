#!/usr/bin/env bash
set -ex

USER_NAME=${SUDO_USER:-root}
USER_HOME=$(getent passwd $USER_NAME | cut -d: -f6)
DIR=$USER_HOME/zephyr-lab

apt-get update
apt-get install -y git curl xz-utils build-essential cmake pkg-config ninja-build device-tree-compiler gperf ccache clangd libudev-dev tshark

mkdir -p $DIR/{apps,bin,tools/node,.home,.claude/skills}
cd $DIR
export HOME=$DIR/.home
export UV_PYTHON_INSTALL_DIR=$DIR/tools/uvpython UV_PYTHON_PREFERENCE=only-managed

NODE=$(curl -fsSL https://nodejs.org/dist/latest-v24.x/SHASUMS256.txt | grep -o 'node-v24[0-9.]*-linux-x64.tar.xz')
curl -fsSL https://nodejs.org/dist/latest-v24.x/$NODE | tar xJ -C tools/node --strip-components=1

curl -LsSf https://astral.sh/uv/install.sh | sh
export PATH=$DIR/.venv/bin:$DIR/tools/node/bin:$HOME/.local/bin:$PATH
uv venv --python 3.13 .venv
export VIRTUAL_ENV=$DIR/.venv
uv pip install pip west esptool

git init zephyr
git -C zephyr remote add origin https://github.com/zephyrproject-rtos/zephyr
git -C zephyr fetch --depth 1 origin 4e66dbffab0d56bca34990519c5d1cdcc98dcf36
git -C zephyr checkout FETCH_HEAD
git -C zephyr fetch --depth 2 origin 503407f26896769d3af8938c3bcdd6b207e47209
git -C zephyr diff FETCH_HEAD~1 FETCH_HEAD | git -C zephyr apply

uv pip install -r zephyr/scripts/requirements-base.txt -r zephyr/scripts/requirements-run-test.txt -r zephyr/scripts/requirements-build-test.txt
west init -l zephyr
west update --narrow -o=--depth=1 hostap mbedtls tf-psa-crypto picolibc cmsis cmsis_6 hal_espressif hal_nordic nrf_wifi
west packages pip --install
west blobs fetch hal_espressif
west blobs fetch nrf_wifi

curl -fL https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v1.0.1/zephyr-sdk-1.0.1_linux-x86_64_minimal.tar.xz | tar xJ
./zephyr-sdk-1.0.1/setup.sh -t xtensa-espressif_esp32s3_zephyr-elf -t arm-zephyr-eabi -h -c

curl -fL https://github.com/qarnet/serial-mcp/releases/download/v0.9.4/serial-mcp-x86_64-linux -o bin/serial-mcp
chmod +x bin/serial-mcp

UV_TOOL_DIR=$DIR/.uvtools UV_TOOL_BIN_DIR=$DIR/bin uv tool install wireshark-mcp

export RUSTUP_HOME=$DIR/tools/rustup CARGO_HOME=$DIR/tools/cargo
curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --no-modify-path
$CARGO_HOME/bin/cargo install --git https://github.com/Adancurusul/embedded-debugger-mcp --tag v0.4.0 embedded-debugger-mcp --locked --root $DIR --target-dir $DIR/tools/cargo-target
rm -rf tools/rustup tools/cargo tools/cargo-target

git clone https://github.com/mssaleh/zephyr-ai tools/zephyr-ai
git -C tools/zephyr-ai checkout 328693b
git -C zephyr worktree add --detach $DIR/tools/zephyr-index-src
sed -i -e 's/^  reg:$/&\n    type: array/' -e 's/^  spi-max-frequency:$/&\n    type: int/' tools/zephyr-index-src/dts/bindings/adc/ti,ads126x-common.yaml
node tools/zephyr-ai/plugin/mcp/zephyr-ingest.mjs --zephyr $DIR/tools/zephyr-index-src --project-root $DIR --plugin-data $DIR/tools/zephyr-ai-data --modules $DIR/modules/hal/espressif

git clone --depth 1 https://github.com/ksachdeva/zephyr-rtos-ai tools/zephyr-rtos-ai
for n in wifi net-socket netbuf shell-commands threading kernel-synchronization kernel-datapassing isr device-drivers; do cp -r tools/zephyr-rtos-ai/skills/zephyr-$n .claude/skills/; done
for n in build-flash devicetree kconfig debugging testing; do cp -r tools/zephyr-ai/plugin/skills/zephyr-$n .claude/skills/; done

echo 'CompileFlags: {Remove: [-mfp16-format=*, -fno-reorder-functions]}' > zephyr/.clangd
mkdir -p .claude/skills/esp32s3-board .claude/skills/firmware-loop

cat > .mcp.json <<EOF
{
  "mcpServers": {
    "serial": {"command": "$DIR/bin/serial-mcp", "args": ["--allowlist=/dev/ttyACM*,/dev/ttyUSB*,/dev/pts/*"]},
    "wireshark": {"command": "$DIR/bin/wireshark-mcp"},
    "embedded-debugger": {"command": "$DIR/bin/embedded-debugger-mcp", "args": ["serve"]},
    "zephyr-docs": {"type": "http", "url": "https://zephyrproject.mcp.kapa.ai"},
    "zephyr-ai": {
      "command": "$DIR/tools/node/bin/node",
      "args": ["$DIR/tools/zephyr-ai/plugin/mcp/zephyr-mcp.mjs"],
      "env": {
        "ZEPHYR_AI_PLUGIN_ROOT": "$DIR/tools/zephyr-ai/plugin",
        "CLAUDE_PLUGIN_ROOT": "$DIR/tools/zephyr-ai/plugin",
        "ZEPHYR_AI_PLUGIN_DATA": "$DIR/tools/zephyr-ai-data",
        "ZEPHYR_AI_PROJECT_ROOT": "$DIR",
        "ZEPHYR_BASE": "$DIR/tools/zephyr-index-src"
      }
    }
  }
}
EOF

cat > env.sh <<EOF
export ZEPHYR_BASE=$DIR/zephyr
export ZEPHYR_SDK_INSTALL_DIR=$DIR/zephyr-sdk-1.0.1
. $DIR/.venv/bin/activate
EOF

cat > AGENTS.md <<'EOF_AGENTS'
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

echo '@AGENTS.md' > CLAUDE.md

cat > .claude/settings.json <<'EOF_SETTINGS'
{
  "permissions": {
    "ask": ["Bash(west flash:*)", "Bash(esptool:*)"],
    "deny": ["Bash(espefuse:*)", "Bash(espefuse.py:*)", "Bash(esptool erase_flash:*)", "Bash(esptool erase-flash:*)", "Bash(west flash --erase:*)"]
  }
}
EOF_SETTINGS

cat > .claude/skills/esp32s3-board/SKILL.md <<'EOF_BOARD'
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

cat > .claude/skills/firmware-loop/SKILL.md <<'EOF_LOOP'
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

usermod -aG dialout,plugdev $USER_NAME
echo 'SUBSYSTEM=="usb", ATTR{idVendor}=="303a", MODE="0660", GROUP="plugdev", TAG+="uaccess"' > /etc/udev/rules.d/60-zephyr-lab-espressif.rules
udevadm control --reload-rules
chown -R $USER_NAME: $DIR
echo "done: $DIR"
