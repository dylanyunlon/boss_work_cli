#!/bin/bash
# ================================================================
# boss-zhipin-scraper-tui 一键安装脚本 v4
# 修复:
#   1. PROJECT_DIR 改为脚本自身所在目录,不再硬编码路径
#   2. Chrome 检测改用 command -v,兼容 snap 包装脚本
#   3. 修复 boss_cdp_raw.py: snap chromium profile 路径 + 去掉 --no-sandbox
#   4. 启动前自动清理占用 9222 端口的旧进程
#   5. 消除 VIRTUAL_ENV 警告
# ================================================================
set -e

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "========================================================"
echo " 步骤 1: 先退出当前虚拟环境"
echo "========================================================"
deactivate 2>/dev/null && echo "已退出" || echo "无虚拟环境, 跳过"

echo ""
echo "========================================================"
echo " 步骤 2: 安装 uv (via snap, 无需代理)"
echo "========================================================"
if command -v uv &>/dev/null; then
    echo "✅ uv 已存在: $(uv --version)"
else
    sudo snap install astral-uv --classic
    export PATH="/snap/bin:$PATH"
    echo "✅ uv 安装完成: $(uv --version)"
fi
export PATH="/snap/bin:$HOME/.local/bin:$HOME/.cargo/bin:$PATH"

echo ""
echo "========================================================"
echo " 步骤 3: 用 uv 下载 Python 3.11 (绕过 apt/PPA)"
echo "========================================================"
if uv python list 2>/dev/null | grep -q "3\.11"; then
    echo "✅ Python 3.11 已存在"
else
    echo "正在下载 Python 3.11 独立构建包..."
    uv python install 3.11
    echo "✅ Python 3.11 安装完成"
fi

echo ""
echo "========================================================"
echo " 步骤 4: uv sync 安装项目依赖"
echo "========================================================"
cd "$PROJECT_DIR"
VIRTUAL_ENV="" uv sync --python 3.11
echo "✅ 依赖同步完成"

echo ""
echo "========================================================"
echo " 步骤 5: 安装 Chrome (如未安装)"
echo "========================================================"
CHROME_BIN=""
for name in google-chrome chromium-browser chromium google-chrome-stable; do
    if command -v "$name" &>/dev/null; then
        CHROME_BIN="$(command -v $name)"
        echo "✅ 已找到 Chrome: $CHROME_BIN"
        break
    fi
done

if [ -z "$CHROME_BIN" ]; then
    echo "未找到 Chrome, 尝试安装 chromium..."
    sudo snap install chromium 2>/dev/null || \
    sudo apt install -y chromium-browser 2>/dev/null || \
    {
        echo ""
        echo "⚠️  自动安装 Chrome 失败。请手动执行以下任一命令后重新运行本脚本:"
        echo "    sudo snap install chromium"
        echo "    或者"
        echo "    wget -q https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb"
        echo "    sudo dpkg -i google-chrome-stable_current_amd64.deb && sudo apt-get install -f -y"
        exit 1
    }
    echo "✅ Chrome/Chromium 安装完成"
fi

echo ""
echo "========================================================"
echo " 步骤 6: 修复 boss_cdp_raw.py"
echo "========================================================"
SCRIPT="$PROJECT_DIR/scripts/boss_cdp_raw.py"

python3 - "$SCRIPT" << 'PYEOF'
import sys, shutil, os

path = sys.argv[1]
text = open(path).read()
changed = False

# 修复1: profile 路径兼容 snap chromium 沙盒
old1 = 'DEFAULT_CDP_DATA_DIR = os.path.expanduser("~/.boss-zhipin-scraper/chrome-profile")\nDEFAULT_RESULT_DIR = os.path.expanduser("~/.boss-zhipin-scraper/job-result")'
new1 = '''def _default_cdp_data_dir():
    # snap 版 chromium 沙盒限制，只能访问 ~/snap/chromium/current/ 下的目录
    snap_chromium = os.path.expanduser("~/snap/chromium/current")
    if os.path.isdir(snap_chromium) and shutil.which("chromium-browser"):
        return os.path.join(snap_chromium, ".boss-zhipin-scraper", "chrome-profile")
    return os.path.expanduser("~/.boss-zhipin-scraper/chrome-profile")

def _default_result_dir():
    snap_chromium = os.path.expanduser("~/snap/chromium/current")
    if os.path.isdir(snap_chromium) and shutil.which("chromium-browser"):
        return os.path.join(snap_chromium, ".boss-zhipin-scraper", "job-result")
    return os.path.expanduser("~/.boss-zhipin-scraper/job-result")

DEFAULT_CDP_DATA_DIR = _default_cdp_data_dir()
DEFAULT_RESULT_DIR = _default_result_dir()'''

if old1 in text:
    text = text.replace(old1, new1)
    changed = True
    print("✅ 修复1完成: snap chromium profile 路径")
else:
    print("⏭️  修复1已应用，跳过")

# 修复2: Chrome 路径检测改用 shutil.which
old2 = '''    candidates = [
        "/usr/bin/google-chrome",
        "/usr/bin/chromium-browser",
        "/usr/bin/chromium",
        "/snap/bin/chromium",
    ]
    for candidate in candidates:
        if os.path.exists(candidate):
            return candidate
    return candidates[0]'''
new2 = '''    for name in ("google-chrome", "chromium-browser", "chromium", "google-chrome-stable"):
        found = shutil.which(name)
        if found:
            return found
    candidates = [
        "/usr/bin/google-chrome",
        "/usr/bin/chromium-browser",
        "/usr/bin/chromium",
        "/snap/bin/chromium",
    ]
    for candidate in candidates:
        if os.path.exists(candidate):
            return candidate
    return candidates[0]'''

if old2 in text:
    text = text.replace(old2, new2)
    changed = True
    print("✅ 修复2完成: Chrome 路径检测")
else:
    print("⏭️  修复2已应用，跳过")

# 修复3: 去掉 --no-sandbox（snap chromium 不支持，加了反而导致权限错误）
for no_sandbox_variant in [
    '        "--no-sandbox",               # Linux/Ubuntu 必须，否则 snap chromium 静默失败\n',
    '        "--no-sandbox",               # Linux/Ubuntu 必须,否则 snap chromium 静默失败\n',
    '        "--no-sandbox",\n',
]:
    if no_sandbox_variant in text:
        text = text.replace(no_sandbox_variant, "")
        changed = True
        print("✅ 修复3完成: 移除 --no-sandbox")
        break
else:
    print("⏭️  修复3已应用，跳过")

# 修复4: 确保有 --disable-dev-shm-usage
if '"--disable-dev-shm-usage"' not in text:
    text = text.replace(
        '"--remote-allow-origins=*",',
        '"--remote-allow-origins=*",\n        "--disable-dev-shm-usage",'
    )
    changed = True
    print("✅ 修复4完成: 添加 --disable-dev-shm-usage")
else:
    print("⏭️  修复4已应用，跳过")

if changed:
    open(path, 'w').write(text)
PYEOF

echo ""
echo "========================================================"
echo " 步骤 7: 清理占用 CDP 端口 9222 的旧进程"
echo "========================================================"
CDP_PORT=9222
PIDS=$(lsof -ti tcp:$CDP_PORT 2>/dev/null || true)
if [ -n "$PIDS" ]; then
    echo "发现占用端口 $CDP_PORT 的进程: $PIDS"
    echo "$PIDS" | xargs kill -9 2>/dev/null || true
    sleep 1
    echo "✅ 已清理旧进程"
else
    echo "✅ 端口 $CDP_PORT 未被占用"
fi

echo ""
echo "========================================================"
echo " 步骤 8: 执行 --setup-chrome"
echo "========================================================"
cd "$PROJECT_DIR"

# VSCode Remote 终端没有 $DISPLAY，需要手动补上才能打开 Chrome 窗口
if [ -z "$DISPLAY" ]; then
    for d in /tmp/.X11-unix/X*; do
        [ -S "$d" ] && export DISPLAY=":${d##*X}" && break
    done
    [ -z "$DISPLAY" ] && export DISPLAY=":0"
    echo "ℹ️  VSCode 终端无 DISPLAY，已自动设置: DISPLAY=$DISPLAY"
fi

VIRTUAL_ENV="" uv run python3 scripts/boss_cdp_raw.py --setup-chrome

echo ""
echo "========================================================"
echo " ✅ 全部完成!"
echo "========================================================"