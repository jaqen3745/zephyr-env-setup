#!/usr/bin/env bash
# 装完后确认工具链可用：把一个 Zephyr 官方 Wi-Fi 示例编译到 ESP32-S3。用普通用户运行。
#   bash verify.sh [安装目录，默认 ~/zephyr-lab]
set -euo pipefail
DIR="${1:-$HOME/zephyr-lab}"
[ -f "$DIR/env.sh" ] || { echo "找不到 $DIR/env.sh，请先运行 install.sh" >&2; exit 1; }
cd "$DIR"
. ./env.sh
west build -p -b esp32s3_devkitc/esp32s3/procpu -d out/wifi-shell zephyr/samples/net/wifi/shell
echo "编译通过：$DIR/out/wifi-shell/zephyr/zephyr.bin"
