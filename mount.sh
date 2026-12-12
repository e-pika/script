#!/bin/bash
# ============================================================
# NAS マウント設定スクリプト（Ubuntu用）
#
# やること:
#   ・デスクトップ上に「nas」フォルダを作る
#   ・NAS の共有フォルダ（CIFS / SMB）をそこにマウントする
#   ・PC 起動時に自動でマウントされるよう /etc/fstab に登録する
#
# 使い方:
#   1) 下の「設定」欄の NAS_SHARE の IP アドレスを書き換える
#   2) chmod +x mount_nas.sh   # 実行権限を付ける（最初の1回だけ）
#   3) 実行する（先頭に sudo は付けない）
#
#      ./mount_nas.sh <NASユーザー名> [NASパスワード]
#
#      例) ./mount_nas.sh test-user test-password
#      例) ./mount_nas.sh test-user      ← パスワードは実行中に入力
#
#   ※ パスワードを引数で渡すと、コマンド履歴（~/.bash_history）や
#      ps コマンドの表示に残る。省略して実行中に入力するほうが安全。
# ============================================================

# エラーが起きたらその場で止める
#   -e : コマンドが失敗したら終了
#   -u : 未定義の変数を使ったら終了
#   -o pipefail : パイプ途中の失敗も検知
set -euo pipefail

# ============================================================
# 設定（ここを自分の環境に合わせて書き換える）
# ============================================================
NAS_SHARE="//192.168.XX.X/nas"   # NAS の共有フォルダ（XX.X を実際の値に）

# パスワードを保存するファイル（root だけが読める場所に置く）
NAS_CRED_FILE="/etc/samba/credentials-nas"

# ------------------------------------------------------------
# 引数の受け取り
#   $1 : NAS のユーザー名（必須）
#   $2 : NAS のパスワード（省略可。省略したら実行中に入力）
#   ${1:-} は「$1 が無ければ空文字」という意味（set -u 対策）
# ------------------------------------------------------------
usage() {
    echo "使い方: $0 <NASユーザー名> [NASパスワード]"
    echo "  例) $0 test-user test-password"
    echo "  例) $0 test-user        （パスワードは実行中に入力）"
}

if [ $# -lt 1 ] || [ $# -gt 2 ] || [ -z "${1:-}" ]; then
    usage
    exit 1
fi
NAS_USER="$1"
NAS_PASSWORD="${2:-}"

# ------------------------------------------------------------
# 事前チェック
# ------------------------------------------------------------
# sudo を付けて実行されたら止める
#   root で動かすと、デスクトップの場所やファイルの持ち主が
#   自分ではなく root になってしまうため。
if [ "$(id -u)" -eq 0 ]; then
    echo "エラー: sudo を付けずに ./mount_nas.sh で実行してください。"
    exit 1
fi

# IP アドレスが書き換えられていなければ止める
if [[ "$NAS_SHARE" == *"XX"* ]]; then
    echo "エラー: スクリプト上部の NAS_SHARE の IP アドレス（XX.X）を書き換えてください。"
    exit 1
fi

# ------------------------------------------------------------
# マウント先: デスクトップ上の「nas」フォルダ
#   xdg-user-dir DESKTOP は、日本語環境なら ~/デスクトップ、
#   英語環境なら ~/Desktop のように、その PC のデスクトップの場所を返す。
#   使えない環境では ~/Desktop にする。
# ------------------------------------------------------------
if command -v xdg-user-dir > /dev/null 2>&1; then
    DESKTOP_DIR="$(xdg-user-dir DESKTOP)"
else
    DESKTOP_DIR="$HOME/Desktop"
fi
NAS_MOUNT_POINT="$DESKTOP_DIR/nas"

# パスワードが渡されていなければ、ここで入力してもらう
#   read -s : 入力した文字を画面に表示しない
if [ -z "$NAS_PASSWORD" ]; then
    read -r -s -p "NAS ($NAS_USER) のパスワードを入力してください: " NAS_PASSWORD
    echo ""
fi

echo "=== NAS のマウント設定を開始します ==="
echo "  共有フォルダ : $NAS_SHARE"
echo "  マウント先   : $NAS_MOUNT_POINT"

# ------------------------------------------------------------
# 1. 管理者パスワードの入力
# ------------------------------------------------------------
echo "[1/5] 管理者パスワードを入力してください"
sudo -v

# ------------------------------------------------------------
# 2. 必要なツールのインストール
#    cifs-utils : Windows共有（SMB）をマウントするためのツール
# ------------------------------------------------------------
echo "[2/5] cifs-utils をインストールしています..."
sudo apt update
sudo apt install -y cifs-utils

# ------------------------------------------------------------
# 3. マウント先フォルダ（デスクトップ/nas）を作る
#    自分のホームフォルダ内なので sudo は付けない
#    （sudo で作ると root の持ち物になってしまうため）
# ------------------------------------------------------------
echo "[3/5] マウント先フォルダを作成しています..."
mkdir -p "$NAS_MOUNT_POINT"

# ------------------------------------------------------------
# 4. 認証情報ファイルを作る
#    パスワードは /etc/fstab に直接書かず、root だけが読める
#    専用ファイル（$NAS_CRED_FILE）に分けて保存する。
#    （/etc/fstab は誰でも読めるファイルのため）
#
#    install -m 600 : 「所有者（root）だけが読み書きできる」権限で空ファイルを作る
#    そのあと中身を書き込む（printf はシェル内蔵コマンドなので、
#    パスワードが ps コマンドなどで他人に見えることはない）
# ------------------------------------------------------------
echo "[4/5] 認証情報を保存しています..."
sudo mkdir -p "$(dirname "$NAS_CRED_FILE")"
sudo install -m 600 -o root -g root /dev/null "$NAS_CRED_FILE"
printf 'username=%s\npassword=%s\n' "$NAS_USER" "$NAS_PASSWORD" \
    | sudo tee "$NAS_CRED_FILE" > /dev/null

# 使い終わったパスワードは変数から消しておく
unset NAS_PASSWORD

# ------------------------------------------------------------
# 5. /etc/fstab に登録してマウントする
#    credentials   : 認証情報ファイルの場所
#    uid / gid     : マウントしたファイルの持ち主を自分にする
#    iocharset     : 日本語のファイル名を正しく扱う
#    _netdev       : ネットワークが使えるようになってからマウントする
#    nofail        : NAS に繋がらなくても PC の起動を止めない
#
#    ※ /etc/fstab では空白が区切り文字なので、
#       フォルダ名に空白があれば \040 に置き換える
# ------------------------------------------------------------
echo "[5/5] /etc/fstab に登録してマウントしています..."
FSTAB_MOUNT_POINT="${NAS_MOUNT_POINT// /\\040}"
FSTAB_LINE="$NAS_SHARE $FSTAB_MOUNT_POINT cifs credentials=$NAS_CRED_FILE,uid=$(id -u),gid=$(id -g),iocharset=utf8,file_mode=0644,dir_mode=0755,_netdev,nofail 0 0"

if grep -qF "$NAS_SHARE $FSTAB_MOUNT_POINT " /etc/fstab; then
    echo "  → /etc/fstab にはすでに登録されています。スキップします。"
else
    # 万一に備えて、変更前の /etc/fstab をバックアップしておく
    sudo cp /etc/fstab "/etc/fstab.bak.$(date +%Y%m%d%H%M%S)"
    echo "$FSTAB_LINE" | sudo tee -a /etc/fstab > /dev/null
    echo "  → /etc/fstab に登録しました（バックアップ: /etc/fstab.bak.*）"
fi

# 設定を反映して、今すぐマウントしてみる
#   NAS に繋がらなくても、異常終了はさせずに警告だけ出す
sudo systemctl daemon-reload
if mountpoint -q "$NAS_MOUNT_POINT"; then
    echo "  → すでにマウントされています。"
elif sudo mount "$NAS_MOUNT_POINT"; then
    echo "  → $NAS_MOUNT_POINT にマウントしました。"
else
    echo "  → 警告: マウントに失敗しました。IP アドレス・共有名・ユーザー名・"
    echo "     パスワード、NAS の電源やネットワークを確認してください。"
    echo "     設定は保存済みなので、直したあと 'sudo mount \"$NAS_MOUNT_POINT\"' で再試行できます。"
    exit 1
fi

echo ""
echo "=== 完了しました ==="
echo "  デスクトップの「nas」フォルダから NAS のファイルを開けます。"
