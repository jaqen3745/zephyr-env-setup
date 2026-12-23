# Zephyr ENV Setup

一键装好用 Claude Code 开发 Zephyr 的环境：**ESP32-S3-DevKitC + Zephyr v4.5.1**，Ubuntu x86_64，约 15 GB 磁盘。

```bash
git clone https://github.com/jaqen3745/zephyr-env-setup.git
cd zephyr-env-setup
sudo bash install.sh
bash verify.sh        # 可选：编译一个官方示例确认工具链可用
```

装到当前用户的 `~/zephyr-lab`，之后：

```bash
cd ~/zephyr-lab && source ./env.sh && claude
```

`CLAUDE.md`、Skills、权限和本地 MCP 开箱即用。需要你自己做的只有：登录 Claude、首次进目录时确认信任该文件夹、用 `/mcp` 登录 `zephyr-docs`；串口权限要注销重登一次才生效。

| 文件 | 说明 |
|---|---|
| `install.sh` | 完整版，中断后直接重跑，带下载重试 |
| `install-simple.sh` | 精简版，顺序执行无判断；要求网络正常、Claude Code 已装、`~/zephyr-lab` 不存在 |
| `project/` | 装进工作区的内容：`AGENTS.md`、`CLAUDE.md`、`.claude/`（设置与 Skills）、起步应用 |
| `verify.sh` | 装后检查 |
| `install.md` | 不跑脚本时，让 Claude 照着装 |

## 装了什么

- Zephyr 源码与模块、Zephyr SDK 1.0.1、ESP32 固件 blob
- MCP：`zephyr-ai`、`serial`、`zephyr-docs`、`wireshark`、`embedded-debugger`
- Skills、`AGENTS.md`、Claude Code 权限设置

对系统的改动：安装 `apt` 包，把用户加入 `dialout`、`plugdev` 组，写一条乐鑫 USB 的 udev 规则。

## 验证状态

两个安装脚本由一套在 Ubuntu 24.04 上跑通过的脚本合并、精简而来，**合并后的版本没有整机运行过**。烧录、串口、JTAG、射频等硬件部分未在真板上验证。

国内网络可先 `export UV_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple`，再用 `sudo -E bash install.sh`。

部分 Skill 为第三方内容，见 `third_party/`；其他第三方组件在安装时从各自仓库下载。
