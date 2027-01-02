#!/usr/bin/env bash
# TestFlight に送るのに要る 4 つの秘密情報があるか・形が正しいかを確かめる(値は表示しない)。
# 使い方: ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_KEY_P8=... APPLE_TEAM_ID=... check_testflight_secrets.sh
# 足りなければ、何をどこに登録するかを出して 1 で終わる。
set -uo pipefail

missing=()
bad=()
for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID; do
  if [ -z "${!name:-}" ]; then missing+=("$name"); fi
done

if [ "${#missing[@]}" -gt 0 ]; then
  echo "::error title=TestFlight の準備がまだです::リポジトリの秘密情報が足りません: ${missing[*]}"
  echo "TestFlight には送っていません(署名もしていません)。"
  echo "Owner が GitHub の fuma-ono/my-project → Settings → Secrets and variables → Actions → New repository secret で、"
  echo "次の 4 つを登録すると動きます(手順: docs/autonomous-hq/release/OWNER_ACTIONS.md の ①-3):"
  echo "  ASC_KEY_ID     App Store Connect API キーのキー ID(10 文字)"
  echo "  ASC_ISSUER_ID  発行者 ID(UUID の形)"
  echo "  ASC_KEY_P8     .p8 ファイルの中身をそのまま全部"
  echo "  APPLE_TEAM_ID  Apple Developer のチーム ID(10 文字)"
  exit 1
fi

# 前後の空白・改行は CI の側で取り除いて使うので、ここでも取り除いて確かめる
ASC_KEY_ID=$(printf '%s' "$ASC_KEY_ID" | tr -d '[:space:]')
ASC_ISSUER_ID=$(printf '%s' "$ASC_ISSUER_ID" | tr -d '[:space:]')
APPLE_TEAM_ID=$(printf '%s' "$APPLE_TEAM_ID" | tr -d '[:space:]')

# 形だけを確かめる(値そのものは出さない)
[[ "$ASC_KEY_ID" =~ ^[A-Z0-9]{10}$ ]] || bad+=("ASC_KEY_ID は英大文字と数字の 10 文字のはずです")
[[ "$ASC_ISSUER_ID" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]] \
  || bad+=("ASC_ISSUER_ID は UUID の形(xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)のはずです")
[[ "$APPLE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || bad+=("APPLE_TEAM_ID は英大文字と数字の 10 文字のはずです")
if ! printf '%s' "$ASC_KEY_P8" | grep -q -- '-----BEGIN PRIVATE KEY-----'; then
  # base64 にして登録された場合も受け付ける
  if ! printf '%s' "$ASC_KEY_P8" | base64 --decode 2>/dev/null | grep -q -- '-----BEGIN PRIVATE KEY-----'; then
    bad+=("ASC_KEY_P8 に .p8 の中身(-----BEGIN PRIVATE KEY----- で始まる文)がありません")
  fi
fi

if [ "${#bad[@]}" -gt 0 ]; then
  for m in "${bad[@]}"; do echo "::error title=秘密情報の形が違います::$m"; done
  echo "TestFlight には送っていません。値を確かめて登録し直してください(値はログに出していません)。"
  exit 1
fi

echo "TestFlight 用の秘密情報 4 つがそろっています(値は表示しません)。"
