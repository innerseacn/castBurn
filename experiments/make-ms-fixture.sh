#!/bin/bash
# make-ms-fixture.sh — 本地合成一个多 session 的「盘镜像」文件（不碰光驱、不碰真盘）
#
# 用途：读盘功能（xorriso -indev -load session N -find / -exec lsdl）的开发/验证 fixture。
#   用 xorriso 的 growing 模式（-dev <file>，非 -indev/-outdev 的 modifying 模式）
#   对普通文件追加 session；xorriso 对文件做 TOC 模拟，-toc/-load session N 都可用。
#
# 用法：./experiments/make-ms-fixture.sh [输出路径] [session 数，默认 3]
# 产物：默认 experiments/work/fixture-ms.iso，每段都是自包含合并树：
#   S1: a.txt sub/b.txt
#   S2: a.txt(改) sub/b.txt c.txt
#   S3: a.txt(改) sub/b.txt c.txt sub/d.txt
#
# 验证：
#   xorriso -indev <out> -toc
#   xorriso -indev <out> -load session 2 -find / -exec lsdl --

set -euo pipefail

OUT="${1:-experiments/work/fixture-ms.iso}"
NSESS="${2:-3}"
WORK="experiments/work/fixture-src"

command -v xorriso >/dev/null || { echo "需要 xorriso（brew install xorriso）" >&2; exit 1; }

rm -rf "$WORK" "$OUT"
mkdir -p "$WORK"

# 第 N 段的快照树
make_tree() {
  local n=$1 dir="$WORK/tree-$n"
  mkdir -p "$dir/sub"
  echo "session $n a" > "$dir/a.txt"
  echo "session $n b" > "$dir/sub/b.txt"
  echo "session $n space" > "$dir/weird name.txt"
  if [ "$n" -ge 2 ]; then echo "session $n c" > "$dir/c.txt"; fi
  if [ "$n" -ge 2 ]; then echo "session $n quote" > "$dir/it's.txt"; fi
  if [ "$n" -ge 3 ]; then echo "session $n d" > "$dir/sub/d.txt"; fi
}

for n in $(seq 1 "$NSESS"); do
  make_tree "$n"
  tree="$WORK/tree-$n"
  ARGS=()
  for entry in "$tree"/*; do
    ARGS+=(-map "$entry" "/$(basename "$entry")")
  done
  if [ "$n" -eq 1 ]; then
    xorriso -dev "$OUT" "${ARGS[@]}" -volid FIXTURE -close off -commit -end >/dev/null 2>&1
  else
    xorriso -dev "$OUT" "${ARGS[@]}" -close off -commit -end >/dev/null 2>&1
  fi
  echo "session $n 写入"
done

echo "fixture: $OUT ($(du -h "$OUT" | cut -f1))"
echo "试试："
echo "  xorriso -indev $OUT -toc"
echo "  xorriso -indev $OUT -load session 2 -find / -exec lsdl --"
