# 用法：source ./env.sh（bash、zsh 均可）
LAB="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
export ZEPHYR_BASE="$LAB/zephyr"
[ -d "$LAB/zephyr-sdk-1.0.1" ] && export ZEPHYR_SDK_INSTALL_DIR="$LAB/zephyr-sdk-1.0.1"
. "$LAB/.venv/bin/activate"
export PATH="$LAB/bin:$PATH"
