#!/bin/bash
# ============================================================
# 開発・調査用ツール一括インストールスクリプト（Ubuntu用）
#
# インストールするもの:
#   1. VS Code       ... snap
#   2. Tor Browser   ... apt（torbrowser-launcher 経由）
#   3. Wireshark     ... apt
#   4. Google Chrome ... Google公式の .deb
#
# 使い方:
#   chmod +x install_tools.sh   # 実行権限を付ける（最初の1回だけ）
#   ./install_tools.sh          # 実行する（先頭に sudo は付けない）
# ============================================================

# エラーが起きたらその場で止める
#   -e : コマンドが失敗したら終了
#   -u : 未定義の変数を使ったら終了
#   -o pipefail : パイプ途中の失敗も検知
set -euo pipefail

# ------------------------------------------------------------
# sudo を付けて実行されたら止める
#   スクリプト全体を root で動かすと $USER が root になり、
#   Wireshark のグループ設定が自分のユーザーに付かないため。
# ------------------------------------------------------------
if [ "$(id -u)" -eq 0 ]; then
    echo "エラー: sudo を付けずに ./install_tools.sh で実行してください。"
    exit 1
fi

echo "=== ツールのインストールを開始します ==="

# ------------------------------------------------------------
# 0. 管理者パスワードの入力
#    sudo -v で最初にパスワードを聞いておく。
#    インストールに時間がかかって途中で再入力を求められないよう、
#    裏で60秒ごとに sudo の有効期限を延長し続ける。
#    スクリプトが終わったら（trap）、その延長処理も止める。
# ------------------------------------------------------------
echo "[0/5] 管理者パスワードを入力してください"
sudo -v
while true; do sudo -n true; sleep 60; done 2>/dev/null &
SUDO_KEEPALIVE_PID=$!

# 作業用の一時フォルダ（Chrome の .deb を置く場所）
WORK_DIR="$(mktemp -d)"

# スクリプト終了時（成功・失敗どちらでも）に後片付けをする
cleanup() {
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# ------------------------------------------------------------
# 1. パッケージ一覧の更新と、必要な基本ツールの準備
#    wget        : Chrome のダウンロードに使う
#    ca-certificates : HTTPS の証明書検証に使う
# ------------------------------------------------------------
echo "[1/5] パッケージ一覧を更新しています (apt update)..."
sudo apt update
sudo apt install -y wget ca-certificates

# snap が無ければ入れる（通常のUbuntuには最初から入っている）
if ! command -v snap > /dev/null 2>&1; then
    echo "snap が見つからないため、snapd をインストールします..."
    sudo apt install -y snapd
fi

# ------------------------------------------------------------
# 2. VS Code（snap）
# ------------------------------------------------------------
echo "[2/5] VS Code をインストールしています..."
if snap list code > /dev/null 2>&1; then
    echo "  → すでにインストール済みです。スキップします。"
else
    sudo snap install code --classic
fi

# ------------------------------------------------------------
# 3. Tor Browser（torbrowser-launcher）
#    Ubuntu の公式リポジトリにある torbrowser-launcher は、
#    初回起動時に Tor Project の公式サイトから最新の Tor Browser を
#    ダウンロードし、署名を検証してから起動してくれるツール。
#    ※ 本体のダウンロードは「初回起動時」に行われる。
# ------------------------------------------------------------
echo "[3/5] Tor Browser（torbrowser-launcher）をインストールしています..."
if dpkg -s torbrowser-launcher > /dev/null 2>&1; then
    echo "  → すでにインストール済みです。スキップします。"
else
    sudo apt install -y torbrowser-launcher
fi

# ------------------------------------------------------------
# 4. Wireshark
#    インストール中に「一般ユーザーでもパケットキャプチャできるようにするか」
#    という確認画面が出るので、あらかじめ「はい」と回答しておく
#    （debconf-set-selections）。
#    そのうえで、自分のユーザーを wireshark グループに追加する。
# ------------------------------------------------------------
echo "[4/5] Wireshark をインストールしています..."
if dpkg -s wireshark > /dev/null 2>&1; then
    echo "  → すでにインストール済みです。スキップします。"
else
    echo "wireshark-common wireshark-common/install-setuid boolean true" \
        | sudo debconf-set-selections
    sudo DEBIAN_FRONTEND=noninteractive apt install -y wireshark
fi

# wireshark グループに自分を追加（すでに入っていれば何もしない）
if id -nG "$USER" | grep -qw wireshark; then
    echo "  → $USER はすでに wireshark グループに入っています。"
else
    sudo usermod -aG wireshark "$USER"
    NEED_RELOGIN=1
fi

# ------------------------------------------------------------
# 5. Google Chrome（公式 .deb）
#    Chrome は Ubuntu のリポジトリにも snap にも無いので、
#    Google 公式の .deb をダウンロードして入れる。
#    インストール時に Google のリポジトリが自動登録されるため、
#    以後は apt upgrade で更新される。
#    ※ Google が配布しているのは 64bit Intel/AMD（amd64）版のみ。
# ------------------------------------------------------------
echo "[5/5] Google Chrome をインストールしています..."
if dpkg -s google-chrome-stable > /dev/null 2>&1; then
    echo "  → すでにインストール済みです。スキップします。"
elif [ "$(dpkg --print-architecture)" != "amd64" ]; then
    echo "  → この PC は amd64 ではないため、Chrome はスキップします。"
    echo "     （代わりに 'sudo snap install chromium' で Chromium を使えます）"
else
    wget -O "$WORK_DIR/google-chrome.deb" \
        https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
    sudo apt install -y "$WORK_DIR/google-chrome.deb"
fi

# ------------------------------------------------------------
# 完了メッセージ
# ------------------------------------------------------------
echo ""
echo "=== すべて完了しました ==="
echo "  VS Code     : ターミナルで 'code'"
echo "  Tor Browser : ターミナルで 'torbrowser-launcher'（初回は本体をダウンロード）"
echo "  Wireshark   : ターミナルで 'wireshark'"
echo "  Chrome      : ターミナルで 'google-chrome'"

if [ "${NEED_RELOGIN:-0}" -eq 1 ]; then
    echo ""
    echo "【重要】Wireshark で sudo なしにキャプチャするには、"
    echo "        一度ログアウトしてログインし直してください（再起動でもOK）。"
fi
