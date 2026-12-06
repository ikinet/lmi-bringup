#!/usr/bin/env bash
# 语法检查：Shell 解析，有 shellcheck 就跑一遍。
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

mapfile -t sh < <(git ls-files '*.sh')
if (( ${#sh[@]} )); then
    for f in "${sh[@]}"; do bash -n "$f"; done
    echo "  bash -n: ${#sh[@]} 个文件通过"
fi
if command -v shellcheck >/dev/null 2>&1 && (( ${#sh[@]} )); then
    shellcheck -S warning "${sh[@]}"
    echo "  shellcheck: ok"
else
    echo "  shellcheck: 未安装，跳过"
fi
echo "check-syntax: ok"
