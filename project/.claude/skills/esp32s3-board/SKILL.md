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
