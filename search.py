#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
リークデータ調査スクリプト
----------------------------------------
やること:
  1. ~/invest/data 以下の全ファイルを一覧化
  2. 各ファイルを Apache Tika でテキスト化(pptx/PDF/Office/zip/画像OCRに対応)
  3. 抽出テキストをワードリストと照合(部分一致。設定で単語単位に切替可)
  4. ヒット結果を一覧にフラグ+ヒット語+スニペットとして記録
  5. ヒットしたものを先頭に並べ、通し番号(No)を振る
  6. ヒットファイルを ~/invest/hits に「No_元のファイル名」でコピー
  7. 一覧を ~/invest/filelist.tsv に出力

前提:
  - 別ターミナルで Tika サーバーを起動しておくこと(手順書を参照)
  - Tesseract(tesseract-ocr, tesseract-ocr-jpn)を入れておくと画像OCRが有効になる
"""

import csv
import shutil
import pathlib
import datetime
import re
import sys

import requests  # Tikaサーバーとの通信に使う(事前に pip install requests)

# ============================================================
# 設定(ここだけ変えれば挙動を調整できる)
# ============================================================
BASE     = pathlib.Path.home() / "invest"   # 作業の基準フォルダ
DATA_DIR = BASE / "data"                      # 調査対象(読むだけ・変更しない)
TXT_DIR  = BASE / "txt"                        # 抽出テキストの保存先(構造を保つ)
HITS_DIR = BASE / "hits"                       # ヒットファイルのコピー先
WORDLIST = BASE / "wordlist.txt"               # 検索ワード(1行1語)
OUTPUT   = BASE / "filelist.tsv"               # 最終成果物の一覧
INDEX    = HITS_DIR / "_index.txt"             # 連番ファイル名と元パスの対応表

TIKA_URL = "http://localhost:9998/rmeta/text"  # Tikaサーバーの再帰抽出エンドポイント
OCR_LANG = "jpn+eng"                            # OCRの言語(日本語+英語)
TIMEOUT  = 300                                   # 1ファイルあたりの最大待ち時間(秒)

WORD_BOUNDARY = False   # False=部分一致(apple が pineapple にも当たる)
                        # True =単語単位(apple 単独のときだけ当たる)

SNIPPET_PAD = 30        # ヒット箇所の前後に何文字を記録するか
# ============================================================


def load_wordlist():
    """ワードリストを読み込み、空行を除いてリストで返す"""
    if not WORDLIST.exists():
        sys.exit(f"[エラー] ワードリストが見つかりません: {WORDLIST}")
    words = []
    for line in WORDLIST.read_text(encoding="utf-8", errors="ignore").splitlines():
        w = line.strip()
        if w:
            words.append(w)
    if not words:
        sys.exit("[エラー] ワードリストが空です")
    return words


def build_patterns(words):
    """検索語を正規表現に変換(部分一致 or 単語単位)。大文字小文字は無視"""
    patterns = {}
    for w in words:
        escaped = re.escape(w)                 # 記号を含む語でも誤作動しないようにする
        if WORD_BOUNDARY:
            escaped = r"\b" + escaped + r"\b"  # 単語単位
        patterns[w] = re.compile(escaped, re.IGNORECASE)
    return patterns


def extract_text(path):
    """Tikaサーバーにファイルを渡してテキストを取り出す。
    rmeta/text は zip の中身や PDF/pptx 内の画像(OCR)まで再帰的に抽出する。
    戻り値: (テキスト, エラー文字列 or None)"""
    try:
        with open(path, "rb") as f:
            resp = requests.put(
                TIKA_URL,
                data=f,
                headers={
                    "Accept": "application/json",
                    "X-Tika-OCRLanguage": OCR_LANG,  # OCRの言語指定
                },
                timeout=TIMEOUT,
            )
        resp.raise_for_status()
        # rmeta は「埋め込み文書ごと」の配列を返すので、全部の本文をつなぐ
        parts = [doc.get("X-TIKA:content", "") for doc in resp.json()]
        text = "\n".join(p for p in parts if p)
        return text, None
    except Exception as e:
        return "", str(e)


def clean(s):
    """TSVが崩れないよう、タブと改行を空白に置き換える"""
    return re.sub(r"[\t\r\n]+", " ", s).strip()


def search(text, patterns):
    """テキストを全パターンで検索。
    戻り値: (ヒットした語のリスト, スニペットのリスト)"""
    hit_words = []
    snippets = []
    for word, pat in patterns.items():
        m = pat.search(text)
        if m:
            hit_words.append(word)
            start = max(0, m.start() - SNIPPET_PAD)
            end = min(len(text), m.end() + SNIPPET_PAD)
            snippet = clean(text[start:end])
            snippets.append(f"{word}: …{snippet}…")
    return hit_words, snippets


def main():
    words = load_wordlist()
    patterns = build_patterns(words)
    mode = "単語単位" if WORD_BOUNDARY else "部分一致"
    print(f"[設定] マッチ方式={mode} / OCR言語={OCR_LANG}")
    print(f"[設定] 対象={DATA_DIR}")

    if not DATA_DIR.exists():
        sys.exit(f"[エラー] 対象フォルダがありません: {DATA_DIR}")

    TXT_DIR.mkdir(parents=True, exist_ok=True)
    HITS_DIR.mkdir(parents=True, exist_ok=True)

    rows = []
    total = hit_count = err_count = 0

    # --- 全ファイルを走査 ---
    for path in sorted(DATA_DIR.rglob("*")):
        if not path.is_file():
            continue
        total += 1
        rel = path.relative_to(DATA_DIR)
        print(f"  処理中 ({total}): {rel}")

        # テキスト抽出
        text, err = extract_text(path)

        # 抽出テキストを構造を保って保存
        dest_txt = TXT_DIR / rel
        dest_txt = dest_txt.with_name(dest_txt.name + ".txt")
        dest_txt.parent.mkdir(parents=True, exist_ok=True)
        dest_txt.write_text(text, encoding="utf-8", errors="ignore")

        # ヒット判定
        if err:
            flag = "ERROR"
            hit_words, snippets = [], [f"抽出失敗: {clean(err)}"]
            err_count += 1
        else:
            found, snips = search(text, patterns)
            if found:
                flag = "YES"
                hit_words, snippets = found, snips
                hit_count += 1
            else:
                flag = "NO"
                hit_words, snippets = [], []

        try:
            mtime = datetime.datetime.fromtimestamp(path.stat().st_mtime)
            mtime_str = mtime.strftime("%Y-%m-%d %H:%M:%S")
            size = path.stat().st_size
        except OSError:
            mtime_str, size = "", ""

        rows.append({
            "name": path.name,
            "ext": path.suffix,
            "path": str(path),
            "size": size,
            "mtime": mtime_str,
            "hit": flag,
            "words": ",".join(hit_words),
            "snippet": " | ".join(snippets),
        })

    # --- ヒットを先頭に並べ替え(YES→ERROR→NO、各グループ内は元の順) ---
    order = {"YES": 0, "ERROR": 1, "NO": 2}
    rows.sort(key=lambda r: order.get(r["hit"], 3))

    # --- 通し番号(No)を振る ---
    width = max(3, len(str(len(rows))))  # 件数に応じた桁数(最低3桁)
    for i, r in enumerate(rows, start=1):
        r["no"] = i

    # --- TSV出力 ---
    with open(OUTPUT, "w", encoding="utf-8", newline="") as f:
        writer = csv.writer(f, delimiter="\t", lineterminator="\n")
        writer.writerow(["No", "ファイル名", "拡張子", "フォルダパス",
                         "サイズ", "最終更新日時", "ヒット", "ヒット語", "スニペット"])
        for r in rows:
            writer.writerow([r["no"], r["name"], r["ext"], r["path"],
                             r["size"], r["mtime"], r["hit"], r["words"], r["snippet"]])

    # --- ヒットファイルを連番付きでコピー + 対応表 ---
    with open(INDEX, "w", encoding="utf-8") as idx:
        for r in rows:
            if r["hit"] != "YES":
                continue
            prefix = str(r["no"]).zfill(width)
            dest_name = f"{prefix}_{r['name']}"
            dest = HITS_DIR / dest_name
            try:
                shutil.copy2(r["path"], dest)  # copy2 は更新日時も保持
                idx.write(f"{dest_name}\t<=\t{r['path']}\n")
            except OSError as e:
                print(f"  [コピー失敗] {r['path']}: {e}")

    # --- サマリ表示 ---
    print("\n==== 完了 ====")
    print(f"総ファイル数 : {total}")
    print(f"ヒット       : {hit_count}")
    print(f"抽出エラー   : {err_count}")
    print(f"一覧         : {OUTPUT}")
    print(f"ヒットコピー : {HITS_DIR}")


if __name__ == "__main__":
    main()
