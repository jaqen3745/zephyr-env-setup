#!/usr/bin/env bash
set -ex

SRC=$(cd $(dirname $0) && pwd)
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

echo 'CompileFlags: {Remove: [-mfp16-format=*, -fno-reorder-functions]}' > zephyr/.clangd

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


cp -r $SRC/project/. .

usermod -aG dialout,plugdev $USER_NAME
echo 'SUBSYSTEM=="usb", ATTR{idVendor}=="303a", MODE="0660", GROUP="plugdev", TAG+="uaccess"' > /etc/udev/rules.d/60-zephyr-lab-espressif.rules
udevadm control --reload-rules
chown -R $USER_NAME: $DIR
echo "done: $DIR"
