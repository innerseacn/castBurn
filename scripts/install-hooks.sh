#!/bin/bash
# 安装 castBurn 的 pre-commit 闸门。
#
# 为什么要有这个（2026-12-06 复盘）：本仓没有 lint / typecheck / CI，
# `swift build && swift run selftest` 是**唯一**的自动化检查，而它原先只靠自觉
# （AGENTS.md 只要求"真机实验前"跑）。实测整条链约 4 秒，值得每次提交都跑。
#
# 用法：./scripts/install-hooks.sh
# 绕过：git commit --no-verify（按 AGENTS.md，这不算过关）
set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
hook="$repo_root/.git/hooks/pre-commit"

if [ -e "$hook" ] && ! grep -q "castBurn pre-commit guardrail" "$hook"; then
    backup="$hook.bak-$(date +%Y%m%d%H%M%S)"
    mv "$hook" "$backup"
    echo "已有的 pre-commit 已备份到 $backup"
fi

cat > "$hook" <<'HOOK'
#!/bin/bash
# castBurn pre-commit guardrail —— 由 ./scripts/install-hooks.sh 安装。
# 只跑这一件事：swift build && swift run selftest（本仓唯一的自动化检查，约 4 秒）。
set -u

staged=$(git diff --cached --name-only --diff-filter=ACMR | grep -E '^(Sources/|Package\.swift)' || true)
if [ -z "$staged" ]; then
    exit 0   # 只动了文档/脚本，验证链不受影响
fi

if ! out=$(swift build 2>&1); then
    echo "$out" | grep -E 'error:' | head -20
    echo "pre-commit: swift build 失败，拒提交（修好再提交；--no-verify 不算过关）" >&2
    exit 1
fi

if ! out=$(swift run selftest 2>&1); then
    echo "$out" | grep -E '^❌' | head -20
    echo "$out" | tail -2
    echo "pre-commit: selftest 有失败项，拒提交（--no-verify 不算过关）" >&2
    exit 1
fi

echo "pre-commit: $(echo "$out" | grep -E '全部通过' | tail -1)"
HOOK

chmod +x "$hook"
echo "已安装 $hook"

# commit-msg：只警告不阻断（标题不符合 conventional commits 时，release.sh 可能算不出版本号）。
msg_hook="$repo_root/.git/hooks/commit-msg"
if [ -e "$msg_hook" ] && ! grep -q "castBurn commit-msg advisory" "$msg_hook"; then
    backup="$msg_hook.bak-$(date +%Y%m%d%H%M%S)"
    mv "$msg_hook" "$backup"
    echo "已有的 commit-msg 已备份到 $backup"
fi

cat > "$msg_hook" <<'HOOK'
#!/bin/bash
# castBurn commit-msg advisory —— 由 ./scripts/install-hooks.sh 安装。
# release.sh 靠 conventional commits 自动升位；不合规范只提示，不阻断提交。
set -u
subject="$(head -n1 "$1")"

# 合并/回滚提交由 git 生成，格式不在规范内。
if printf '%s' "$subject" | grep -qE '^(Merge |Revert )'; then
    exit 0
fi

if ! printf '%s' "$subject" | grep -qE '^[a-zA-Z]+(\([^)]*\))?!?: '; then
    echo "提示: 标题不符合 Conventional Commits（如 feat: ... / fix: ... / refactor!: ...）。" >&2
    echo "      本次仍允许提交；但 release.sh 自动升位只认 feat/fix/! 与 BREAKING CHANGE:。" >&2
fi
exit 0
HOOK

chmod +x "$msg_hook"
echo "已安装 $msg_hook"
