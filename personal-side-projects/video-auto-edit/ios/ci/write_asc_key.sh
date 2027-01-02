#!/usr/bin/env bash
# App Store Connect API キー(.p8)を、持ち主だけが読める一時ファイルに書く。値は表示しない。
# 使い方: ASC_KEY_ID=... ASC_KEY_P8=... write_asc_key.sh <書き出すディレクトリ>
# 書いたファイルのパスを 1 行出す(パスは秘密ではない)。
set -euo pipefail
dir="${1:?書き出すディレクトリを指定してください}"
umask 077
mkdir -p "$dir"
chmod 700 "$dir"
key_id=$(printf '%s' "$ASC_KEY_ID" | tr -d '[:space:]')
key_path="$dir/AuthKey_${key_id}.p8"
if printf '%s' "$ASC_KEY_P8" | grep -q -- '-----BEGIN PRIVATE KEY-----'; then
  printf '%s\n' "$ASC_KEY_P8" > "$key_path"
else
  printf '%s' "$ASC_KEY_P8" | base64 --decode > "$key_path"
fi
chmod 600 "$key_path"
echo "$key_path"
