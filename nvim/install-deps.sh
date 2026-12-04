#!/usr/bin/env bash
# 一键安装 nvim 配置依赖的外部工具:
#   必装: ripgrep(rg), global(gtags), tree-sitter-cli(>=0.26.1), C编译器
#   可选(默认不装): fd, clang-format, prettier
# 用法: ./install-deps.sh [--fd] [--clang-format] [--prettier] [--all]
set -euo pipefail

TS_MIN="0.26.1"          # nvim-treesitter main 分支的最低要求
TS_VERSION="0.27.2"      # GitHub 预编译版本(兜底用, 免 root)
RG_VERSION="14.1.1"
LOCAL_BIN="$HOME/.local/bin"
WITH_FD=0
WITH_CLANG_FORMAT=0
WITH_PRETTIER=0

log()  { printf '\033[32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m警告:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m错误:\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

for arg in "$@"; do
    case "$arg" in
        --fd)           WITH_FD=1 ;;
        --clang-format) WITH_CLANG_FORMAT=1 ;;
        --prettier)     WITH_PRETTIER=1 ;;
        --all)          WITH_FD=1; WITH_CLANG_FORMAT=1; WITH_PRETTIER=1 ;;
        -h|--help)      sed -n '2,5p' "$0"; exit 0 ;;
        *) die "未知参数: $arg (支持 --fd / --clang-format / --prettier / --all / --help)" ;;
    esac
done

# ---------- 包管理器检测 ----------
PKG=none
for pm in apt-get dnf pacman brew; do
    if have "$pm"; then PKG="$pm"; break; fi
done

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
    have sudo && SUDO=sudo
fi
# 无 root 且无 sudo 时跳过系统包安装, 直接走免 root 兜底
CAN_PKG=1
[ "$(id -u)" -ne 0 ] && [ -z "$SUDO" ] && CAN_PKG=0

pkg_install() {
    [ "$CAN_PKG" -eq 1 ] || return 1
    case "$PKG" in
        apt-get) $SUDO apt-get update -qq && $SUDO apt-get install -y "$@" ;;
        dnf)     $SUDO dnf install -y "$@" ;;
        pacman)  $SUDO pacman -S --needed --noconfirm "$@" ;;
        brew)    brew install "$@" ;;
        *)       return 1 ;;
    esac
}

# ---------- 免 root 兜底: GitHub 预编译二进制 ----------
fetch() { # fetch <url> <输出文件>
    if have curl; then curl -fL --retry 3 -o "$2" "$1"
    elif have wget; then wget -O "$2" "$1"
    else die "需要 curl 或 wget 来下载 $1"; fi
}

install_ts_binary() {
    local os arch
    case "$(uname -s)" in
        Linux)  os=linux ;;
        Darwin) os=macos ;;
        *) die "tree-sitter 预编译包不支持 $(uname -s), 请手动安装" ;;
    esac
    case "$(uname -m)" in
        x86_64)        arch=x64 ;;
        aarch64|arm64) arch=arm64 ;;
        armv7l)        arch=arm ;;
        i686|i386)     arch=x86 ;;
        *) die "tree-sitter 预编译包不支持 $(uname -m), 请手动安装" ;;
    esac
    local tmp; tmp=$(mktemp -d)
    # shellcheck disable=SC2064
    trap "rm -rf '$tmp'" RETURN
    log "下载 tree-sitter v$TS_VERSION ($os-$arch) 到 $LOCAL_BIN"
    fetch "https://github.com/tree-sitter/tree-sitter/releases/download/v$TS_VERSION/tree-sitter-$os-$arch.gz" "$tmp/ts.gz"
    gunzip -f "$tmp/ts.gz"
    mkdir -p "$LOCAL_BIN"
    install -m 755 "$tmp/ts" "$LOCAL_BIN/tree-sitter"
}

install_rg_binary() {
    local target
    case "$(uname -s)-$(uname -m)" in
        Linux-x86_64)         target=x86_64-unknown-linux-musl ;;
        Linux-aarch64)        target=aarch64-unknown-linux-gnu ;;
        Darwin-x86_64)        target=x86_64-apple-darwin ;;
        Darwin-arm64)         target=aarch64-apple-darwin ;;
        *) die "ripgrep 预编译包不支持 $(uname -s)-$(uname -m), 请手动安装" ;;
    esac
    local tmp; tmp=$(mktemp -d)
    # shellcheck disable=SC2064
    trap "rm -rf '$tmp'" RETURN
    log "下载 ripgrep v$RG_VERSION ($target) 到 $LOCAL_BIN"
    fetch "https://github.com/BurntSushi/ripgrep/releases/download/$RG_VERSION/ripgrep-$RG_VERSION-$target.tar.gz" "$tmp/rg.tar.gz"
    tar -xzf "$tmp/rg.tar.gz" -C "$tmp"
    mkdir -p "$LOCAL_BIN"
    install -m 755 "$tmp/ripgrep-$RG_VERSION-$target/rg" "$LOCAL_BIN/rg"
}

ts_version_ok() {
    have tree-sitter || return 1
    local v; v=$(tree-sitter --version 2>/dev/null | awk '{print $2}')
    [ -n "$v" ] || return 1
    [ "$(printf '%s\n%s\n' "$TS_MIN" "$v" | sort -V | head -1)" = "$TS_MIN" ]
}

# ---------- 必装工具 ----------
# C 编译器 (treesitter 编译 parser 用)
if have cc || have gcc || have clang; then
    log "C 编译器已存在, 跳过"
elif [ "$(uname -s)" = Darwin ]; then
    warn "macOS 请先执行 xcode-select --install 安装编译器"
else
    pkg_install gcc || die "无法安装 C 编译器, 请手动安装 gcc 或 clang"
fi

# ripgrep (snacks grep / 找文件)
if have rg; then
    log "rg 已存在, 跳过"
else
    pkg_install ripgrep || install_rg_binary
fi

# global / gtags (gtags.vim)
if have gtags; then
    log "gtags 已存在, 跳过"
else
    pkg_install global || die "无法安装 global(gtags), 请手动安装: apt install global / brew install global"
fi

# tree-sitter CLI (多数发行版仓库没有或版本过旧, 统一用官方预编译包, 免 root)
if ts_version_ok; then
    log "tree-sitter $(tree-sitter --version | awk '{print $2}') 已满足 >= $TS_MIN, 跳过"
else
    install_ts_binary
fi

# ---------- 可选工具 (默认不装, 按需加参数) ----------
# fd (snacks 找文件的首选, 没有则自动用 rg --files)
if [ "$WITH_FD" -eq 1 ]; then
    if have fd || have fdfind; then
        log "fd 已存在, 跳过"
    else
        case "$PKG" in
            apt-get) pkg_install fd-find || warn "fd 安装失败, snacks 会退回用 rg" ;;
            dnf)     pkg_install fd-find || warn "fd 安装失败, snacks 会退回用 rg" ;;
            pacman)  pkg_install fd      || warn "fd 安装失败, snacks 会退回用 rg" ;;
            brew)    brew install fd     || warn "fd 安装失败, snacks 会退回用 rg" ;;
            *)       warn "无可用包管理器, 跳过 fd" ;;
        esac
    fi
fi
# clang-format (formatter.nvim C/C++)
if [ "$WITH_CLANG_FORMAT" -eq 1 ]; then
    if have clang-format; then
        log "clang-format 已存在, 跳过"
    else
        case "$PKG" in
            apt-get) pkg_install clang-format       || warn "clang-format 安装失败" ;;
            dnf)     pkg_install clang-tools-extra  || warn "clang-format 安装失败" ;;
            pacman)  pkg_install clang              || warn "clang-format 安装失败" ;;
            brew)    brew install clang-format      || warn "clang-format 安装失败" ;;
            *)       warn "无可用包管理器, 跳过 clang-format" ;;
        esac
    fi
fi
# prettier (formatter.nvim markdown), 装到 ~/.local 免 root
if [ "$WITH_PRETTIER" -eq 1 ]; then
    if have prettier; then
        log "prettier 已存在, 跳过"
    elif have npm; then
        npm install -g --prefix "$HOME/.local" prettier || warn "prettier 安装失败"
    else
        warn "未找到 npm, 跳过 prettier (需要先安装 nodejs/npm)"
    fi
fi

# ---------- 结果汇总 ----------
echo
log "依赖检查汇总:"
missing=0
for tool in rg gtags tree-sitter; do
    if have "$tool"; then
        printf '  %-14s %s\n' "$tool" "$(command -v "$tool")"
    else
        printf '  %-14s 缺失!\n' "$tool"; missing=1
    fi
done
if have cc || have gcc || have clang; then
    printf '  %-14s %s\n' "cc" "$(command -v cc || command -v gcc || command -v clang)"
else
    printf '  %-14s 缺失!\n' "cc"; missing=1
fi
for tool in fd fdfind clang-format prettier; do
    if have "$tool"; then
        printf '  %-14s %s (可选)\n' "$tool" "$(command -v "$tool")"
    fi
done

case ":$PATH:" in
    *":$LOCAL_BIN:"*) ;;
    *) warn "$LOCAL_BIN 不在 PATH 中, 请在 ~/.bashrc 追加: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
esac

[ "$missing" -eq 0 ] && log "完成, 打开 nvim 等待插件安装即可" || die "仍有工具缺失, 请按上面提示手动处理"