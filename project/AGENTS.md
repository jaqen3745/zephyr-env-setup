# Zephyr Wi-Fi 开发（ESP32-S3-DevKitC，Zephyr v4.5.1）

每条 Bash 命令前先 `source ./env.sh`。

## 目录
- `apps/`：应用，一个子目录一个。起步应用 `apps/wifi-reconnect`（STA 断线指数退避重连，带仿真测试）。
- `zephyr/`、`modules/`、`tools/`、`zephyr-sdk-*`：上游代码和工具链，不要改。
- `out/`：构建产物，每块板、每个应用单独目录。

## 命令
| 目的 | 命令 |
|---|---|
| 单个应用仿真测试 | `ZEPHYR_TOOLCHAIN_VARIANT=host west twister -p native_sim/native/64 -T apps/<app> -O out/twister -c -i` |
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
