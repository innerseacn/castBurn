#!/bin/bash
# castBurn 一键发布：闸门 → 算版本 → 打包 → 部署 /Applications → annotated tag → push → GitHub Release。
#
# 用法：
#   ./scripts/release.sh              # 由「最近可达 tag → HEAD」的 conventional commits 自动升位
#   ./scripts/release.sh 0.2.0        # 显式指定（必须 SemVer 三段，且大于最近 tag）
#
# 版本号唯一真源是 git tag；Info.plist 的两个版本字段都由它注入（package-app.sh）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

TARGET="/Applications/castBurn.app"
SEMVER_RE='^[0-9]+\.[0-9]+\.[0-9]+$'

die() { echo "发布中止: $*" >&2; exit 1; }

# 段版本比较：a > b 返回 0，否则返回 1。非三段按缺项补 0（兼容旧包 0.1）。
version_gt() {
    local -a x y
    IFS=. read -r -a x <<< "$1"
    IFS=. read -r -a y <<< "$2"
    local i xi yi
    for i in 0 1 2; do
        xi="${x[$i]:-0}"
        yi="${y[$i]:-0}"
        if [ "$xi" -gt "$yi" ]; then return 0; fi
        if [ "$xi" -lt "$yi" ]; then return 1; fi
    done
    return 1
}

[ $# -le 1 ] || die "用法: ./scripts/release.sh [主.次.修订]"

# 1. 闸门：工作区干净 + 唯一验证链全绿。
[ -z "$(git status --porcelain)" ] || die "工作区不干净，先提交或暂存改动"
echo "== 验证链 =="
swift build || die "swift build 失败"
swift run selftest || die "selftest 失败"

# 2. 确定提交区间基准（最近可达的 tag）。
LATEST="$(git describe --tags --abbrev=0 2>/dev/null || true)"
if [ -z "$LATEST" ]; then
    LATEST="0.0.0"
    BASE="$(git rev-list --max-parents=0 HEAD)"
else
    BASE="$LATEST..HEAD"
fi

# 3. 算版本号：显式指定 > conventional commits 自动升位。
if [ $# -eq 1 ]; then
    VERSION="$1"
    printf '%s' "$VERSION" | grep -qE "$SEMVER_RE" || die "版本必须是三段 SemVer（如 0.2.0）"
    version_gt "$VERSION" "$LATEST" || die "版本 $VERSION 不大于最近 tag $LATEST"
    echo "显式指定版本: $VERSION"
else
    breaking=0; feat=0; fix=0
    for sha in $(git log "$BASE" --format=%H); do
        msg="$(git log -1 --format=%B "$sha")"
        subject="$(printf '%s\n' "$msg" | head -n1)"
        if printf '%s\n' "$msg" | grep -qE 'BREAKING[ -]CHANGE:'; then breaking=1; fi
        if printf '%s' "$subject" | grep -qE '^[a-zA-Z]+(\([^)]*\))?!:'; then breaking=1; fi
        if printf '%s' "$subject" | grep -qE '^feat(\([^)]*\))?:'; then feat=1; fi
        if printf '%s' "$subject" | grep -qE '^fix(\([^)]*\))?:'; then fix=1; fi
    done
    IFS=. read -r -a lv <<< "$LATEST"
    ma="${lv[0]:-0}"; mi="${lv[1]:-0}"; pa="${lv[2]:-0}"
    if [ "$breaking" -eq 1 ]; then
        VERSION="$((ma + 1)).0.0"
    elif [ "$feat" -eq 1 ]; then
        VERSION="$ma.$((mi + 1)).0"
    elif [ "$fix" -eq 1 ]; then
        VERSION="$ma.$mi.$((pa + 1))"
    else
        die "$LATEST 以来没有 feat/fix/破坏性提交，无法自动升位；请显式指定版本号（如 ./scripts/release.sh 0.2.0）"
    fi
    echo "自动升位: $LATEST → $VERSION"
fi

# 4. 部署前置检查：app 不能在运行；已装版本不能 >= 新版本。
if pgrep -f '/Applications/castBurn\.app/Contents/MacOS/castBurn' >/dev/null 2>&1; then
    die "castBurn.app 正在运行，请先退出再发布"
fi
if [ -f "$TARGET/Contents/Info.plist" ]; then
    installed="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TARGET/Contents/Info.plist" 2>/dev/null || echo 0.0.0)"
    installed_base="${installed%%-*}"
    version_gt "$VERSION" "$installed_base" || die "已安装版本 $installed >= $VERSION，拒绝降级安装"
fi

# 5. 本地提交必须已推到 upstream；脚本只推 tag，不替用户推代码。
upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
[ -n "$upstream" ] || die "当前分支没有 upstream，先设置后再发布"
ahead="$(git rev-list --count "$upstream..HEAD")"
[ "$ahead" = "0" ] || die "本地有 $ahead 个提交尚未推送，请先 git push 后再发布"

# 6. 打包（版本由参数注入 bundle，ad-hoc 签名）。
echo "== 打包 $VERSION =="
./scripts/package-app.sh "$VERSION"
APP="$ROOT/dist/castBurn.app"

# 7. 部署：直接覆盖（无备份），先放暂存 bundle 再原子换名，避免半写入状态。
echo "== 部署到 $TARGET =="
STAGE="/Applications/.castBurn.deploy.$$.app"
cleanup() { rm -rf "$STAGE"; }
trap cleanup EXIT
rm -rf "$STAGE"
cp -R "$APP" "$STAGE"
codesign --force --sign - "$STAGE" >/dev/null 2>&1 || die "ad-hoc 签名失败"
rm -rf "$TARGET"
mv "$STAGE" "$TARGET"
trap - EXIT

# 8. 部署成功后才冻结版本：annotated tag，带本次发布区间。
notes="$(git log "$BASE" --pretty=format:'- %s')"
git tag -a "$VERSION" -m "castBurn $VERSION" -m "$notes"

# 9. 推 tag + 建 GitHub Release（附 zip）。
echo "== 推送 tag $VERSION =="
git push origin "$VERSION"
command -v gh >/dev/null 2>&1 || die "tag 已推送，但未找到 gh，Release 未创建"
ZIP="$ROOT/dist/castBurn-$VERSION.zip"
ditto -c -k --keepParent "$TARGET" "$ZIP"
gh release create "$VERSION" "$ZIP" --title "castBurn $VERSION" --notes "$notes"

echo "发布完成: $VERSION → $TARGET"
