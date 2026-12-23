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
