SRC=~/invest/data          # 元データ
OUT=~/invest/txt           # 変換後txtの置き場

find "$SRC" -type f \( -iname '*.pptx' -o -iname '*.docx' -o -iname '*.xlsx' \) |
while read -r f; do
  rel="${f#$SRC/}"                      # SRCから見た相対パス
  dest="$OUT/$(dirname "$rel")"         # 出力先
  mkdir -p "$dest"
  soffice --headless \
    -env:UserInstallation=file:///tmp/lo_profile \
    --convert-to txt --outdir "$dest" "$f"
done