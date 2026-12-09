#!/bin/bash
# 路线 B 实验：cdrecord（cdrtools）multi-session 首写 + 追刻
# 用法: experiments/rtb-multisession.sh <dev|auto> <目录1> [目录2] [--dummy|--image-only]
#   dev 例: IODVDServices/0   (cdrecord dev= 语法，见 `cdrecord dev=help`)
#   --dummy       只与光驱对话、不真正落盘（省盘，先验证光驱可达）
#                 ⚠ 实测本机 hp GP60NB50 的 -dummy **会真写盘**，别指望省盘
#   --image-only  只生成镜像不烧（无光驱也能跑通 mkisofs 一半）
#
# 实测要点（2026-09-30，DVD-R + hp GP60NB50，详见 AGENTS.md 踩坑 16-20）：
#   * 首写不加 -force；第 2 段起必须 -force（cdrecord drv_dvd.c 读 rzone size 归零，
#     报 "Data does not fit on current disk"，官方已知 bug）
#   * 每段写完必须 `cdrecord -force -fix`，否则 session 结构不落盘——未 fixate 的
#     session 会在下次写入/重载后凭空消失（实测 S2 未 fix 时写 S3 后只剩 S1）
#   * 烧录前必须解挂盘上卷：macOS 在解挂后 <1s 自动重挂，diskarbitrationd 会
#     抢占设备导致 cdrecord 报 "Unable to get exclusive access"
set -euo pipefail

usage() {
  echo "用法: $0 <dev|auto> <目录1> [目录2] [--dummy] [--image-only]" >&2
  exit "${1:-2}"
}

DEV_ARG=""; DIR1=""; DIR2=""; DUMMY=0; IMAGE_ONLY=0
for a in "$@"; do
  case "$a" in
    --dummy) DUMMY=1 ;;
    --image-only) IMAGE_ONLY=1 ;;
    -h|--help) usage 0 ;;
    *)
      if [ -z "$DEV_ARG" ]; then DEV_ARG="$a"
      elif [ -z "$DIR1" ]; then DIR1="$a"
      elif [ -z "$DIR2" ]; then DIR2="$a"
      else usage; fi ;;
  esac
done
[ -n "$DIR1" ] || usage
[ -d "$DIR1" ] || { echo "错误：不是目录 $DIR1" >&2; exit 1; }
if [ -n "$DIR2" ]; then [ -d "$DIR2" ] || { echo "错误：不是目录 $DIR2" >&2; exit 1; }; fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMG="${IMGDIR:-/tmp/castburn-rtb}"
PROBE="$ROOT/.build/debug/castburn-probe"
mkdir -p "$IMG"

resolve_dev() {
  if [ "$DEV_ARG" != "auto" ]; then printf '%s' "$DEV_ARG"; return 0; fi
  local c out
  for c in IODVDServices/0 IOCompactDiscServices/0 IODVDServices/1 IOCompactDiscServices/1; do
    out="$(cdrecord "dev=$c" -inq 2>&1 || true)"
    if printf '%s' "$out" | grep -qi "model\|vendor\|HL-DT\|TSST\|MATSHITA\|ASUS\|LG\|hp"; then
      printf '%s' "$c"; return 0
    fi
  done
  echo "错误：auto 未找到设备（光驱插好了吗？）" >&2
  cdrecord -scanbus 2>&1 | tail -5 >&2 || true
  return 1
}

# 解挂所有 udf/cd9660 卷，把设备让给 cdrecord（macOS 会在 <1s 内自动重挂，
# 所以调用后必须立刻烧）
unmount_optical() {
  local dev fs
  mount | sed -n 's|^\(/dev/disk[0-9]*\) on \(/Volumes/[^ ]*\) (\([a-z0-9]*\),.*|\1 \3|p' \
  | while read -r dev fs; do
      case "$fs" in
        udf|cd9660|iso9660)
          echo "   解挂 $dev ($fs) —— 必须在重挂前完成烧录"
          diskutil unmountDisk "$dev" >/dev/null 2>&1 || true ;;
      esac
    done
}

# burn <镜像> <force?>
burn() {
  local img="$1" force="${2:-0}" try
  for try in 1 2 3; do
    unmount_optical
    if [ "$force" = "1" ]; then
      # shellcheck disable=SC2086
      if cdrecord -force -multi -data "dev=$DEV" -v "$img"; then return 0; fi
    else
      # shellcheck disable=SC2086
      if cdrecord -multi -data "dev=$DEV" -v "$img"; then return 0; fi
    fi
    echo "   第 $try 次烧录失败（多半是 exclusive 抢占），重试" >&2
    sleep 1
  done
  return 1
}

# fixate <force?> —— 把刚写的 session 结构落盘；实测不关盘（仍 appendable）
fixate() {
  local force="${1:-0}" try
  for try in 1 2 3; do
    unmount_optical
    if [ "$force" = "1" ]; then
      if cdrecord -force -fix "dev=$DEV"; then return 0; fi
    else
      if cdrecord -fix "dev=$DEV"; then return 0; fi
    fi
    sleep 1
  done
  return 1
}

# 读下一个 session 起点：优先 cdrecord -msinfo；失败则从 probe 的不可见 track 兜底
next_msinfo() {
  local out
  unmount_optical
  out="$(cdrecord "dev=$DEV" -msinfo 2>/dev/null | tail -1 | tr -d '[:space:]' || true)"
  if printf '%s' "$out" | grep -q '^[0-9]*,[0-9]*$'; then printf '%s' "$out"; return 0; fi
  if [ -x "$PROBE" ]; then
    local s
    s="$("$PROBE" disc 2>/dev/null | sed -n 's/.*DRTrackTypeInvisible start=\([0-9]*\).*/\1/p' | tail -1)"
    if [ -n "$s" ]; then printf '0,%s' "$s"; return 0; fi
  fi
  return 1
}

if [ "$IMAGE_ONLY" -eq 0 ]; then
  DEV="$(resolve_dev)"
  echo "== 设备: dev=$DEV"
else
  DEV="(image-only)"
  echo "== image-only：跳过设备发现"
fi

echo "== session 1 镜像: mkisofs -J (Joliet)"
mkisofs -J -r -V CASTBURN -o "$IMG/s1.iso" "$DIR1"
ls -lh "$IMG/s1.iso"

if [ "$IMAGE_ONLY" -eq 1 ]; then
  echo "== image-only 完成（未烧录）"
  exit 0
fi

if [ "$DUMMY" -eq 1 ]; then
  echo "!! 警告：--dummy 在本机光驱上实测会真写盘，不省盘" >&2
fi

echo "== session 1 烧录: cdrecord -multi"
burn "$IMG/s1.iso" 0

echo "== 读取 multi-session info"
MSINFO="$(next_msinfo)" || { echo "错误：读不到 msinfo" >&2; exit 1; }
echo "msinfo=$MSINFO"

if [ -n "$DIR2" ]; then
  # session 2 自包含：把 session 1 的目录也塞进去（读端只认一个 session 时才看得到全量）
  echo "== session 2 镜像: mkisofs -J -C $MSINFO（含 session 1 目录，自包含）"
  mkisofs -J -r -V CASTBURN -C "$MSINFO" -o "$IMG/s2.iso" "$DIR1" "$DIR2"
  ls -lh "$IMG/s2.iso"
  echo "== session 2 烧录: cdrecord -force -multi（-force 规避 drv_dvd.c 几何 bug）"
  burn "$IMG/s2.iso" 1
  echo "== session 2 fixate（否则 session 结构会丢）"
  fixate 1
else
  echo "== 未给目录2，只写首 session（盘应保持未关闭）"
fi

echo "== 烧录后盘状态"
if [ -x "$PROBE" ]; then
  "$PROBE" disc || true
else
  echo "（$PROBE 不存在，先 swift build）"
fi
drutil status 2>/dev/null | grep -E "Sessions|Space Used|Writability|Space Free" || true
