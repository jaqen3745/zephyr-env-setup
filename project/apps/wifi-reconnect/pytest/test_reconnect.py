"""Wi-Fi 断线重连测试：1 号接口做 STA，2 号接口做 AP，都在同一个仿真固件里。"""
import os
import re
import time

from twister_harness import DeviceAdapter, Shell
import pytest

SSID, PSK, CHANNEL = 'loop-test', 'password123', 6
ROUNDS = int(os.environ.get('WIFI_ROUNDS', '10'))


def run_until(shell: Shell, dut: DeviceAdapter, cmd: str, regex: str, timeout: float) -> None:
    """执行命令并等待异步事件。

    事件可能已混在命令回显里，要先查命令输出，再继续读。异步输出前面带终端控制符，
    所以正则不要用 ^ 开头。
    """
    out = shell.exec_command(cmd)
    if not any(re.search(regex, line) for line in out):
        dut.readlines_until(regex=regex, timeout=timeout)


def status(shell: Shell) -> str:
    return '\n'.join(shell.get_filtered_output(shell.exec_command('wifi status -i 1')))


def connect(shell: Shell, dut: DeviceAdapter, psk: str = PSK,
            expect: str = r'Connected\s*$', timeout: float = 30.0) -> None:
    # 失败后驱动会自动重试，中途的 "Connection request failed" 不代表最终结果
    cmd = f'wifi connect -i 1 -s {SSID} -c {CHANNEL} -k 1 -p {psk}'
    run_until(shell, dut, cmd, expect, timeout)


def disconnect(shell: Shell, dut: DeviceAdapter) -> None:
    run_until(shell, dut, 'wifi disconnect -i 1',
              r'Disconnect requested|Disconnection request done', 15.0)


def ap_enable(shell: Shell, dut: DeviceAdapter) -> None:
    cmd = f'wifi ap enable -i 2 -s {SSID} -c {CHANNEL} -k 1 -p {PSK}'
    run_until(shell, dut, cmd, r'AP enabled', 15.0)


def ap_disable(shell: Shell, dut: DeviceAdapter, until: str, timeout: float) -> list[str]:
    """关掉 AP，返回直到出现 until 为止的全部输出（含固件的重连日志）。"""
    lines = shell.exec_command('wifi ap disable -i 2')
    if not any(re.search(until, line) for line in lines):
        lines += dut.readlines_until(regex=until, timeout=timeout)
    return lines


def retry_delays(lines: list[str]) -> list[int]:
    return [int(m.group(1)) for line in lines
            if (m := re.search(r'reconnect: retry in (\d+) s', line))]


def assert_stays_disconnected(shell: Shell, dut: DeviceAdapter, seconds: float) -> None:
    time.sleep(seconds)
    lines = dut.readlines()
    assert not any(re.search(r'reconnect: |Connected\s*$', line) for line in lines), lines
    assert 'State: COMPLETED' not in status(shell)


@pytest.fixture(scope='module', autouse=True)
def access_point(shell: Shell, dut: DeviceAdapter):
    ap_enable(shell, dut)


def test_reconnect(shell: Shell, dut: DeviceAdapter):
    for n in range(1, ROUNDS + 1):
        connect(shell, dut)
        out = status(shell)
        assert 'State: COMPLETED' in out, f'第 {n} 轮未连上：\n{out}'
        assert f'SSID: {SSID}' in out
        disconnect(shell, dut)
        assert 'State: COMPLETED' not in status(shell), f'第 {n} 轮未断开'


def test_wrong_psk_is_rejected(shell: Shell, dut: DeviceAdapter):
    """反向用例：必须等到"密码错误"事件，证明通过不是假阳性。"""
    connect(shell, dut, psk='wrong-password', expect=r'Wrong password')
    disconnect(shell, dut)
    assert 'State: COMPLETED' not in status(shell)


def test_recover_after_radio_outage(shell: Shell, dut: DeviceAdapter):
    """两个虚拟射频丢包 100% 时连接必须失败；恢复后必须能重新连上。"""
    for radio in (0, 1):
        shell.exec_command(f'hwsim loss {radio} 100')
    connect(shell, dut, expect=r'Connection request failed', timeout=60.0)
    assert 'State: COMPLETED' not in status(shell)
    disconnect(shell, dut)
    for radio in (0, 1):
        shell.exec_command(f'hwsim loss {radio} 0')
    connect(shell, dut)
    assert 'State: COMPLETED' in status(shell)
    disconnect(shell, dut)


def test_auto_reconnect_after_ap_restart(shell: Shell, dut: DeviceAdapter):
    """AP 关掉再打开，STA 不做任何操作自己连回来；退避翻倍，连上后复位。"""
    shell.exec_command(f'reconnect set {SSID} {PSK} {CHANNEL}')
    connect(shell, dut)

    # AP 一直关着，直到固件退避到 8 s：证明是固件在按 1、2、4、8 重试
    lines = ap_disable(shell, dut, r'reconnect: retry in 8 s', 60.0)
    assert retry_delays(lines) == [1, 2, 4, 8], lines
    assert 'State: COMPLETED' not in status(shell)

    # 从这里起只操作 AP，不碰 STA
    ap_enable(shell, dut)
    dut.readlines_until(regex=r'Connected\s*$', timeout=40.0)
    assert 'State: COMPLETED' in status(shell)

    # 连上后退避应复位到 1 s
    lines = ap_disable(shell, dut, r'reconnect: retry in \d+ s', 30.0)
    assert retry_delays(lines)[0] == 1, lines
    ap_enable(shell, dut)
    dut.readlines_until(regex=r'Connected\s*$', timeout=40.0)
    disconnect(shell, dut)


def test_no_reconnect_after_user_disconnect(shell: Shell, dut: DeviceAdapter):
    """连接状态下主动断开：AP 一直在，也不能连回去。"""
    shell.exec_command(f'reconnect set {SSID} {PSK} {CHANNEL}')
    connect(shell, dut)
    disconnect(shell, dut)
    # 用户断开和链路丢失共用 DISCONNECT_RESULT，固件可能先排一次重试再撤销
    time.sleep(0.5)
    dut.clear_buffer()
    assert_stays_disconnected(shell, dut, 10.0)


def test_user_disconnect_cancels_backoff(shell: Shell, dut: DeviceAdapter):
    """退避过程中主动断开：之后 AP 恢复也不能连回去。"""
    shell.exec_command(f'reconnect set {SSID} {PSK} {CHANNEL}')
    connect(shell, dut)
    ap_disable(shell, dut, r'reconnect: retry in 4 s', 60.0)
    disconnect(shell, dut)
    ap_enable(shell, dut)
    assert_stays_disconnected(shell, dut, 12.0)
