#!/usr/bin/env bash
# 推上 GitHub。Token 讀取次序：
#   1. 環境變數 GITHUB_TOKEN
#   2. 檔案 /root/.marketpos_token（一行，淨係個 token）
# 用完即刻刪走個 token 檔。
set -euo pipefail

GH_USER="tamatamagin"
REPO="marketpos"
DIR="/root/marketpos-deploy"
TOKFILE="/root/.marketpos_token"

TOKEN="${GITHUB_TOKEN:-}"
if [ -z "$TOKEN" ] && [ -f "$TOKFILE" ]; then
  TOKEN="$(tr -d '[:space:]' < "$TOKFILE")"
fi
if [ -z "$TOKEN" ]; then
  echo "✗ 冇 token。請將 token 寫入 $TOKFILE（一行），或 export GITHUB_TOKEN=..."
  exit 1
fi

cd "$DIR"

echo "==> 1/4 檢查 token 身份"
export GH_TOKEN="$TOKEN"
gh auth status >/dev/null 2>&1 || true
WHO=$(gh api user --jq .login 2>/dev/null || echo "")
if [ "$WHO" != "$GH_USER" ]; then
  echo "✗ token 屬於「${WHO:-無法辨認}」，唔係 $GH_USER。"
  echo "  請確認 token 係 $GH_USER 開嘅，而且有 marketpos repo 嘅 Contents: Read and write。"
  exit 1
fi
echo "    ✓ 身份：$WHO"

echo "==> 2/4 同步最新檔案"
cp /root/marketpos/index.html /root/marketpos/sw.js /root/marketpos/README.md "$DIR"/
git add -A index.html sw.js README.md
if git diff --cached --quiet; then
  echo "    冇新改動，跳過 commit"
else
  git -c user.name="Mei Wong" -c user.email="$GH_USER@users.noreply.github.com" \
      commit -q -m "更新市集開單（$(date +%Y-%m-%d\ %H:%M)）"
  echo "    ✓ commit：$(git log --oneline -1)"
fi

echo "==> 3/4 推送"
git remote remove origin >/dev/null 2>&1 || true
git remote add origin "https://${GH_USER}:${TOKEN}@github.com/${GH_USER}/${REPO}.git"
git branch -M main
git push -q origin main 2>&1 | tail -3
echo "    ✓ 已推"

echo "==> 4/4 等 GitHub Pages 生效"
URL="https://${GH_USER}.github.io/${REPO}/"
WANT=$(grep -o "marketpos-v[0-9]*" /root/marketpos/sw.js | head -1)
echo "    今次版本：$WANT"
for i in $(seq 1 30); do
  LIVE=$(curl -s --max-time 8 "$URL/sw.js" 2>/dev/null | grep -o "marketpos-v[0-9]*" | head -1 || echo "")
  if [ "$LIVE" = "$WANT" ]; then
    echo ""
    echo "✅ 上線，版本已對上：$WANT"
    echo "   $URL"
    for f in index.html sw.js manifest.webmanifest; do
      printf "   %-22s %s\n" "$f" "$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "$URL$f")"
    done
    exit 0
  fi
  echo "    第 $i 次：live=$LIVE  （等 10 秒）"
  sleep 10
done
echo "⚠️ 推完但 live 版本仲係舊。GitHub Pages 通常 1–3 分鐘，遲啲再開 $URL"
