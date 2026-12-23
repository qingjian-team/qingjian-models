#!/usr/bin/env bash
# 把一个模型目录打成 tar.gz、按 50MB 切块，写 manifest.json。用法见 docs/maintaining.md。
set -euo pipefail

MODEL=${1:?模型名，如 zhiyi/long-l12、zhiyi/feather-onnx、zhiyi/flash、zhiyi/pumpkin、hanzhang/tongbian、hanzhang/zhangju/full、hanzhang/zhangju/lite、lm}
VERSION=${2:?版本号，日期 YYYY-MM-DD（如 2026-11-30）或 主.次.修订（如 1.0.0）}
SOURCE=${3:?模型目录}
PART_BYTES=$((50 * 1000 * 1000))

single_match() {
  local pattern="$1"
  local matches=()
  while IFS= read -r -d '' f; do
    matches+=("$(basename "$f")")
  done < <(find "$SOURCE" -maxdepth 1 -type f -name "$pattern" -print0 | sort -z)
  if [[ ${#matches[@]} -ne 1 ]]; then
    echo "期望在 $SOURCE 下恰好找到 1 个 $pattern，实际找到 ${#matches[@]} 个" >&2
    exit 1
  fi
  FILES=("${matches[0]}")
}

LICENSE_DIR="$MODEL"
OPTIONAL_FILES=()
case "$MODEL" in
  zhiyi/long-l12)
    FILES=(model.safetensors config.json tokenizer.json unified_vocab.json README.md) ;;
  zhiyi/long-l12-onnx)
    LICENSE_DIR="zhiyi/long-l12"
    FILES=(laya.int8g.onnx tokenizer.json unified_vocab.json rl_agent_config.json) ;;
  zhiyi/feather)
    FILES=(model.safetensors config.json tokenizer.json unified_vocab.json README.md)
    OPTIONAL_FILES=(next_rows.json) ;;
  zhiyi/feather-onnx)
    LICENSE_DIR="zhiyi/feather"
    FILES=(laya.int8g.onnx tokenizer.json unified_vocab.json rl_agent_config.json) ;;
  zhiyi/flash)
    FILES=(model.safetensors config.json tokenizer.json unified_vocab.json README.md)
    OPTIONAL_FILES=(next_rows.json) ;;
  zhiyi/pumpkin)
    FILES=(model.safetensors config.json tokenizer.json unified_vocab.json README.md)
    OPTIONAL_FILES=(next_rows.json) ;;
  hanzhang/tongbian)
    FILES=(hanzhang-tongbian-small.qjm) ;;
  hanzhang/zhiwei)
    FILES=(hanzhang-zhiwei-small.qjm) ;;
  hanzhang/zhangju/full)
    LICENSE_DIR="hanzhang/zhangju"
    single_match 'zhangju-full-*.qjm' ;;
  hanzhang/zhangju/lite)
    LICENSE_DIR="hanzhang/zhangju"
    single_match 'zhangju-lite-*.qjm' ;;
  lm)
    FILES=(lm.qj) ;;
  *) echo "不认识的模型：$MODEL" >&2; exit 1 ;;
esac

ROOT=$(cd "$(dirname "$0")" && pwd)
if [[ "$VERSION" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}(\.[0-9]+)?$ ]]; then
  TAG="${MODEL//\//-}-$VERSION"
elif [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  TAG="${MODEL//\//-}-v$VERSION"
else
  echo "版本号要是 YYYY-MM-DD（可选 .N）或 主.次.修订：$VERSION" >&2
  exit 1
fi
OUT="$ROOT/dist/$TAG"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$STAGE/$MODEL"
for f in "${FILES[@]}"; do
  [[ -f "$SOURCE/$f" ]] || { echo "缺少 $SOURCE/$f" >&2; exit 1; }
  cp "$SOURCE/$f" "$STAGE/$MODEL/$f"
done
for f in "${OPTIONAL_FILES[@]}"; do
  [[ -f "$SOURCE/$f" ]] && cp "$SOURCE/$f" "$STAGE/$MODEL/$f"
done
[[ -f "$ROOT/models/$LICENSE_DIR/LICENSE" ]] && cp "$ROOT/models/$LICENSE_DIR/LICENSE" "$STAGE/$MODEL/LICENSE"

rm -rf "$OUT" && mkdir -p "$OUT"
COPYFILE_DISABLE=1 tar -czf "$STAGE/$TAG.tar.gz" -C "$STAGE" "$MODEL"
split -b "$PART_BYTES" -a 1 "$STAGE/$TAG.tar.gz" "$OUT/$TAG.tar.gz.part"
# split 的后缀是 a b c，改成 1 2 3
index=1
for part in "$OUT/$TAG.tar.gz.part"?; do
  mv "$part" "$OUT/$TAG.tar.gz.part$index"
  index=$((index + 1))
done

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
size() { stat -f%z "$1" 2>/dev/null || stat -c%s "$1"; }
{
  printf '{\n  "model": "%s",\n  "version": "%s",\n  "tag": "%s",\n  "archive": {"bytes": %s, "sha256": "%s"},\n  "parts": [\n' \
    "$MODEL" "$VERSION" "$TAG" "$(size "$STAGE/$TAG.tar.gz")" "$(sha "$STAGE/$TAG.tar.gz")"
  first=1
  for ((i = 1; i < index; i++)); do
    part="$OUT/$TAG.tar.gz.part$i"
    [[ $first == 1 ]] || printf ',\n'
    printf '    {"name": "%s", "bytes": %s, "sha256": "%s"}' "$(basename "$part")" "$(size "$part")" "$(sha "$part")"
    first=0
  done
  printf '\n  ]\n}\n'
} > "$OUT/manifest.json"

cat "$OUT/$TAG.tar.gz.part"* | shasum -a 256 | cut -d' ' -f1 | grep -qx "$(sha "$STAGE/$TAG.tar.gz")" \
  || { echo "拼回来的压缩包对不上" >&2; exit 1; }
cat "$OUT/manifest.json"
