#!/usr/bin/env bash
# 用法：GITHUB_TOKEN=ghp_xxx ./deploy.sh <你的GitHub用戶名> [repo名]
set -euo pipefail

GH_USER="${1:?需要 GitHub 用戶名}"
REPO="${2:-marketpos}"
TOKEN="${GITHUB_TOKEN:?需要 GITHUB_TOKEN 環境變數}"
DIR="/root/marketpos-deploy"

cd "$DIR"

echo "==> 1/5 建立 repo（若已存在則略過）"
export GH_TOKEN="$TOKEN"
if gh repo view "$GH_USER/$REPO" >/dev/null 2>&1; then
  echo "    repo 已存在，直接推"
else
  gh repo create "$GH_USER/$REPO" --public --source=. --remote=origin --description "市集開單 — 擺市集用嘅開單／埋數網頁 App（離線、單機）" 2>&1 | tail -2
fi

echo "==> 2/5 確保 remote"
git remote get-url origin >/dev/null 2>&1 || \
  git remote add origin "https://${GH_USER}:${TOKEN}@github.com/${GH_USER}/${REPO}.git"

echo "==> 3/5 推送"
git branch -M main
git push -u origin main 2>&1 | tail -3

echo "==> 4/5 開啟 GitHub Pages"
if gh api "repos/$GH_USER/$REPO/pages" >/dev/null 2>&1; then
  gh api -X PUT "repos/$GH_USER/$REPO/pages" \
    -f 'source[branch]=main' -f 'source[path]=/' >/dev/null 2>&1 && echo "    已更新" || echo "    需在網頁手動設定（見 README）"
else
  gh api -X POST "repos/$GH_USER/$REPO/pages" \
    -f 'source[branch]=main' -f 'source[path]=/' >/dev/null 2>&1 && echo "    已開啟" || echo "    需在網頁手動設定（見 README）"
fi

echo "==> 5/5 等待上線並驗證"
URL="https://${GH_USER}.github.io/${REPO}/"
for i in $(seq 1 20); do
  CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "$URL" || echo 000)
  echo "    第 ${i} 次：HTTP $CODE"
  if [ "$CODE" = "200" ]; then
    echo ""
    echo "✅ 上線：$URL"
    for f in manifest.webmanifest sw.js icon-192.png; do
      printf "   %-22s %s\n" "$f" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "$URL$f")"
    done
    exit 0
  fi
  sleep 10
done
echo "⚠️ 尚未上線。Pages 首次部署通常要 1–3 分鐘，稍後再開 $URL"
