#!/usr/bin/env bash
# convert.sh のテスト
#
# 実行方法:  bash tests/test_convert.sh
#
# 仕組み:
#   - HOME を一時ディレクトリに差し替えて、本物の ~/invest には触れない
#   - soffice を「偽物(モック)」に差し替えて、LibreOffice が無くても動くようにする
#     偽 soffice は「呼ばれた引数を記録」し「.txt を作ったふり」をするだけ

set -u

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/convert.sh"
PASS=0
FAIL=0

# ---------- 小さなテスト用ヘルパー ----------
ok()   { PASS=$((PASS+1)); echo "  [OK]   $1"; }
ng()   { FAIL=$((FAIL+1)); echo "  [FAIL] $1"; }

assert_file_exists() {      # ファイルがあれば OK
  if [ -f "$1" ]; then ok "$2"; else ng "$2 (無い: $1)"; fi
}
assert_file_not_exists() {  # ファイルが無ければ OK
  if [ ! -e "$1" ]; then ok "$2"; else ng "$2 (あってはいけない: $1)"; fi
}
assert_eq() {               # 期待値 実際値 説明
  if [ "$1" = "$2" ]; then ok "$3"; else ng "$3 (期待: '$1' / 実際: '$2')"; fi
}

# ---------- テストごとの環境を作る ----------
setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  SRC="$HOME/invest/data"
  OUT="$HOME/invest/txt"
  mkdir -p "$SRC"

  # 偽 soffice を作って PATH の先頭に置く
  mkdir -p "$TMP/bin"
  LOG="$TMP/soffice.log"
  cat > "$TMP/bin/soffice" <<MOCK
#!/usr/bin/env bash
# 引数を1行にまとめて記録
printf '%s\n' "\$*" >> "$LOG"
# --outdir の次の値と、最後の引数(入力ファイル)を取り出す
outdir=""; prev=""
for a in "\$@"; do
  [ "\$prev" = "--outdir" ] && outdir="\$a"
  prev="\$a"
done
in="\${@: -1}"
base="\$(basename "\$in")"
touch "\$outdir/\${base%.*}.txt"
MOCK
  chmod +x "$TMP/bin/soffice"
  export PATH="$TMP/bin:$PATH"
}

teardown() { rm -rf "$TMP"; }

run_script() { bash "$SCRIPT" >/dev/null 2>&1; }

call_count() { [ -f "$LOG" ] && wc -l < "$LOG" | tr -d ' ' || echo 0; }

# ================= テストケース =================

test_converts_office_files() {
  echo "■ docx / pptx / xlsx が変換される"
  setup
  touch "$SRC/a.docx" "$SRC/b.pptx" "$SRC/c.xlsx"
  run_script
  assert_file_exists "$OUT/a.txt" "a.docx -> a.txt"
  assert_file_exists "$OUT/b.txt" "b.pptx -> b.txt"
  assert_file_exists "$OUT/c.txt" "c.xlsx -> c.txt"
  assert_eq 3 "$(call_count)" "soffice が3回呼ばれる"
  teardown
}

test_ignores_other_files() {
  echo "■ 対象外の拡張子は無視される"
  setup
  touch "$SRC/memo.txt" "$SRC/image.png" "$SRC/old.doc" "$SRC/report.pdf"
  run_script
  assert_eq 0 "$(call_count)" "soffice は1回も呼ばれない"
  teardown
}

test_uppercase_extension() {
  echo "■ 大文字の拡張子(.DOCX)も対象になる (-iname)"
  setup
  touch "$SRC/UPPER.DOCX"
  run_script
  assert_file_exists "$OUT/UPPER.txt" "UPPER.DOCX -> UPPER.txt"
  teardown
}

test_keeps_directory_structure() {
  echo "■ サブディレクトリ構造が出力先でも保たれる"
  setup
  mkdir -p "$SRC/2024/Q1" "$SRC/2025"
  touch "$SRC/2024/Q1/x.docx" "$SRC/2025/y.pptx" "$SRC/top.xlsx"
  run_script
  assert_file_exists "$OUT/2024/Q1/x.txt" "2024/Q1/x.docx -> 2024/Q1/x.txt"
  assert_file_exists "$OUT/2025/y.txt"    "2025/y.pptx -> 2025/y.txt"
  assert_file_exists "$OUT/top.txt"       "top.xlsx -> top.txt (直下)"
  teardown
}

test_filename_with_spaces() {
  echo "■ 空白や日本語を含むファイル名でも動く"
  setup
  mkdir -p "$SRC/決算 資料"
  touch "$SRC/決算 資料/第1四半期 報告.docx"
  run_script
  assert_file_exists "$OUT/決算 資料/第1四半期 報告.txt" "空白+日本語のパス"
  teardown
}

test_soffice_arguments() {
  echo "■ soffice に正しい引数が渡される"
  setup
  touch "$SRC/a.docx"
  run_script
  args="$(cat "$LOG")"
  case "$args" in *--headless*)          ok "--headless あり";;         *) ng "--headless なし";; esac
  case "$args" in *"--convert-to txt"*)  ok "--convert-to txt あり";;   *) ng "--convert-to txt なし";; esac
  case "$args" in *"--outdir $OUT/."*|*"--outdir $OUT "*) ok "--outdir が OUT";; *) ng "--outdir が想定外: $args";; esac
  teardown
}

test_empty_source() {
  echo "■ 元データが空でもエラーにならない"
  setup
  bash "$SCRIPT" >/dev/null 2>&1
  assert_eq 0 "$?" "終了コード 0"
  assert_eq 0 "$(call_count)" "soffice は呼ばれない"
  teardown
}

# ================= 実行 =================
test_converts_office_files
test_ignores_other_files
test_uppercase_extension
test_keeps_directory_structure
test_filename_with_spaces
test_soffice_arguments
test_empty_source

echo
echo "結果: 成功 $PASS / 失敗 $FAIL"
[ "$FAIL" -eq 0 ]
