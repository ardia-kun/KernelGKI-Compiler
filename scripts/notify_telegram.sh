#!/usr/bin/env bash
# ==============================================================================
# notify_telegram.sh - Notifikasi build kernel ke Telegram
# ==============================================================================
# Pemakaian:
#   ./scripts/notify_telegram.sh          Hasil build (+ upload ZIP / log error)
#   ./scripts/notify_telegram.sh start    Pemberitahuan build dimulai
#   ./scripts/notify_telegram.sh test     Pesan tes untuk mengecek token & chat ID
#   ./scripts/notify_telegram.sh release <url> <tag>   Pemberitahuan GitHub Release baru
#
# Variabel (set sebagai secret / environment variable di CI):
#   TG_BOT_TOKEN   Wajib. Token bot dari @BotFather
#   TG_CHAT_ID     Wajib. ID chat/grup/channel tujuan (grup/channel diawali -100)
#   TG_TOPIC_ID    Opsional. ID topik (message_thread_id) untuk grup dengan Topics
#   COMMIT_REF     Opsional. Commit/branch kernel yang ditampilkan (default: KERNEL_BRANCH)
#
# Notifikasi bersifat opsional: tanpa TG_BOT_TOKEN / TG_CHAT_ID script keluar
# dengan status 0, dan kegagalan kirim tidak pernah menggagalkan build
# (kecuali mode "test", yang keluar dengan status 1 agar kesalahan terlihat).
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

MODE="${1:-result}"

load_config

if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
  if [[ "${MODE}" == "test" ]]; then
    log_error "TG_BOT_TOKEN / TG_CHAT_ID belum diset. Tambahkan sebagai secret di CI."
    exit 1
  fi
  log_info "TG_BOT_TOKEN / TG_CHAT_ID tidak diset. Melewati notifikasi Telegram."
  exit 0
fi

TG_API="https://api.telegram.org/bot${TG_BOT_TOKEN}"
TG_FAILED=0

# Pakai sed, bukan ${s//</&lt;}: sejak bash 5.2 tanda & di sana berarti teks yang cocok.
html_escape() {
  printf '%s' "${1:-}" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g'
}

# Panggil Bot API dan tampilkan alasan dari Telegram jika gagal.
# Token tidak pernah dicetak ke log.
tg_call() {
  local method="$1"
  shift
  local response
  local -a extra=()
  if [[ -n "${TG_TOPIC_ID:-}" ]]; then
    extra=(--form-string "message_thread_id=${TG_TOPIC_ID}")
  fi
  response="$(curl -sS --max-time 120 -X POST "${TG_API}/${method}" \
    --form-string "chat_id=${TG_CHAT_ID}" \
    "${extra[@]}" \
    "$@" 2>&1)" || {
    log_warn "Telegram ${method}: koneksi gagal."
    TG_FAILED=1
    return 0
  }

  if [[ "${response}" != *'"ok":true'* ]]; then
    local desc
    desc="$(printf '%s' "${response}" | sed -n 's/.*"description":"\([^"]*\)".*/\1/p')"
    log_warn "Telegram ${method} ditolak: ${desc:-respon tidak dikenal}"
    case "${desc}" in
      *"chat not found"*)
        log_warn "Cek TG_CHAT_ID, dan pastikan sudah /start ke bot (atau bot sudah masuk grup/channel)." ;;
      *"Unauthorized"*)
        log_warn "TG_BOT_TOKEN salah atau sudah di-revoke. Ambil token baru dari @BotFather." ;;
      *"can't send messages to the bot"*)
        log_warn "TG_CHAT_ID berisi ID bot. Isi dengan ID akun/grup Anda (cek lewat @userinfobot), bukan angka di depan token." ;;
      *"message thread not found"*)
        log_warn "TG_TOPIC_ID tidak ditemukan di grup ini." ;;
    esac
    TG_FAILED=1
  fi
}

send_message() {
  tg_call sendMessage \
    --form-string "parse_mode=HTML" \
    --form-string "disable_web_page_preview=true" \
    --form-string "text=$1"
}

send_document() {
  local file="$1" caption="$2"
  tg_call sendDocument \
    -F "document=@${file}" \
    --form-string "caption=${caption}"
}

CI_URL=""
CI_NAME="Lokal"
if [[ -n "${CIRCLE_BUILD_URL:-}" ]]; then
  CI_URL="${CIRCLE_BUILD_URL}"
  CI_NAME="CircleCI #${CIRCLE_BUILD_NUM:-?}"
elif [[ -n "${GITHUB_SERVER_URL:-}" && -n "${GITHUB_REPOSITORY:-}" && -n "${GITHUB_RUN_ID:-}" ]]; then
  CI_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
  CI_NAME="GitHub Actions #${GITHUB_RUN_NUMBER:-?}"
fi

ci_link() {
  if [[ -n "${CI_URL}" ]]; then
    printf '\n• <b>CI:</b> <a href="%s">%s</a>' "$(html_escape "${CI_URL}")" "$(html_escape "${CI_NAME}")"
  fi
}

source_line() {
  printf '• <b>Source:</b> <code>%s</code> @ <code>%s</code>' \
    "$(html_escape "${KERNEL_REPO##*/}")" "$(html_escape "${KERNEL_BRANCH}")"
}

# Commit terakhir source kernel: judul, hash, penulis dan deskripsi.
# Diambil lewat git (tanpa file source), jadi tidak kena batas GitHub API.
# Kalau gagal, notifikasi tetap dikirim tanpa blok ini.
COMMIT_DESC_MAX=900
commit_block() {
  local ref="${COMMIT_REF:-${KERNEL_BRANCH}}" tmp sha author subject body hash_html
  tmp="$(mktemp -d)" || return 0
  if ! { git init -q "${tmp}" &&
    GIT_TERMINAL_PROMPT=0 timeout 90 git -C "${tmp}" fetch -q --depth=1 \
      --filter=tree:0 "${KERNEL_REPO}" "${ref}"; } >/dev/null 2>&1; then
    log_warn "Info commit ${ref} tidak bisa diambil. Notifikasi dikirim tanpa info commit." >&2
    rm -rf "${tmp}"
    return 0
  fi
  sha="$(git -C "${tmp}" log -1 --format=%H FETCH_HEAD)"
  author="$(git -C "${tmp}" log -1 --format=%an FETCH_HEAD)"
  subject="$(git -C "${tmp}" log -1 --format=%s FETCH_HEAD)"
  # Buang baris trailer (Signed-off-by, Change-Id, dst.) agar ringkas di Telegram.
  body="$(git -C "${tmp}" log -1 --format=%b FETCH_HEAD |
    sed -E '/^(Signed-off-by|Reviewed-by|Acked-by|Tested-by|Reported-by|Suggested-by|Co-developed-by|Co-authored-by|Cc|Change-Id|Link|Bug): /d')"
  rm -rf "${tmp}"

  hash_html="<code>${sha:0:9}</code>"
  if [[ "${KERNEL_REPO}" == https://github.com/* ]]; then
    hash_html="<a href=\"$(html_escape "${KERNEL_REPO%.git}/commit/${sha}")\">${sha:0:9}</a>"
  fi
  printf '\n\n📝 <b>Commit terakhir:</b> %s\n<b>%s</b>\n👤 %s' \
    "${hash_html}" "$(html_escape "${subject:0:200}")" "$(html_escape "${author}")"
  # Pesan Telegram maksimal 4096 karakter. Potong sebelum di-escape agar entitas HTML utuh.
  if (( ${#body} > COMMIT_DESC_MAX )); then
    # iconv membuang sisa karakter yang terpotong kalau locale bukan UTF-8.
    body="$(printf '%s' "${body:0:COMMIT_DESC_MAX}" | iconv -c -f UTF-8 -t UTF-8 || true)…"
  fi
  if [[ -n "${body//[[:space:]]/}" ]]; then
    printf '\n<blockquote expandable>%s</blockquote>' "$(html_escape "${body}")"
  fi
}

# ------------------------------------------------------------------------------
# Mode: test
# ------------------------------------------------------------------------------
if [[ "${MODE}" == "test" ]]; then
  send_message "🔔 <b>Tes notifikasi KernelGKI-Compiler</b>
Bot sudah tersambung ke chat ini.
$(source_line)$(ci_link)$(commit_block)"
  if [[ "${TG_FAILED}" -ne 0 ]]; then
    log_error "Tes Telegram gagal. Lihat peringatan di atas."
    exit 1
  fi
  log_info "Tes Telegram berhasil dikirim."
  exit 0
fi

# ------------------------------------------------------------------------------
# Mode: release <url> <tag>
# ------------------------------------------------------------------------------
if [[ "${MODE}" == "release" ]]; then
  REL_URL="${2:-}"
  REL_TAG="${3:-}"
  [[ -n "${REL_URL}" ]] || exit 0
  send_message "📦 <b>Rilis baru:</b> <code>$(html_escape "${KERNEL_NAME}")</code> <code>$(html_escape "${REL_TAG}")</code>
<a href=\"$(html_escape "${REL_URL}")\">Buka GitHub Release</a>$(ci_link)$(commit_block)"
  exit 0
fi

# ------------------------------------------------------------------------------
# Mode: start
# ------------------------------------------------------------------------------
if [[ "${MODE}" == "start" ]]; then
  send_message "🚀 <b>Build dimulai:</b> <code>$(html_escape "${KERNEL_NAME}")</code>
$(source_line)
• <b>Variant:</b> <code>$(html_escape "${GKI_VARIANT}")</code> | <b>LTO:</b> <code>$(html_escape "${LTO_MODE}")</code> | <b>KSU:</b> <code>$(html_escape "${ENABLE_KSU}")</code>$(ci_link)$(commit_block)"
  exit 0
fi

# ------------------------------------------------------------------------------
# Mode: result (default)
# ------------------------------------------------------------------------------
STATUS_ENV="${ARTIFACTS_DIR}/build-status.env"
BUILD_STATUS="UNKNOWN"
KERNEL_RELEASE="5.10"
BUILD_DURATION_SEC="0"
ANYKERNEL_ZIP=""

if [[ -f "${STATUS_ENV}" ]]; then
  # shellcheck disable=SC1090
  source "${STATUS_ENV}"
fi

format_duration() {
  local s="${1:-0}"
  [[ "${s}" =~ ^[0-9]+$ ]] || { printf '%s' "${s}"; return; }
  if (( s >= 3600 )); then
    printf '%dj %dm %dd' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
  elif (( s >= 60 )); then
    printf '%dm %dd' $((s / 60)) $((s % 60))
  else
    printf '%dd' "${s}"
  fi
}

CCACHE_SUMMARY=""
if [[ -f "${ARTIFACTS_DIR}/ccache-stats.txt" ]]; then
  CCACHE_SUMMARY="$(grep -E 'Hits:|Misses:|Cache size' "${ARTIFACTS_DIR}/ccache-stats.txt" | head -n 4 | sed 's/^[[:space:]]*//' || true)"
fi

case "${BUILD_STATUS}" in
  SUCCESS)
    ICON="✅"
    TITLE="Build Kernel GKI 5.10 SUKSES"
    ;;
  CHECKPOINT)
    ICON="⏸️"
    TITLE="Build Checkpoint (Progres ccache Disimpan)"
    ;;
  *)
    ICON="❌"
    TITLE="Build Kernel GKI 5.10 GAGAL (${BUILD_STATUS})"
    ;;
esac

MESSAGE="${ICON} <b>$(html_escape "${TITLE}")</b>
• <b>Kernel:</b> <code>$(html_escape "${KERNEL_NAME}")</code> (<code>$(html_escape "${KERNEL_RELEASE}")</code>)
$(source_line)
• <b>Variant:</b> <code>$(html_escape "${GKI_VARIANT}")</code> | <b>Clang:</b> <code>$(html_escape "${CLANG_VERSION:-?}")</code>
• <b>Defconfig:</b> <code>$(html_escape "${DEFCONFIG}")</code> | <b>LTO:</b> <code>$(html_escape "${LTO_MODE}")</code> | <b>KSU:</b> <code>$(html_escape "${ENABLE_KSU}")</code>
• <b>Durasi:</b> <code>$(html_escape "$(format_duration "${BUILD_DURATION_SEC}")")</code>"

if [[ -n "${CCACHE_SUMMARY}" ]]; then
  MESSAGE="${MESSAGE}
• <b>ccache:</b>
<pre>$(html_escape "${CCACHE_SUMMARY}")</pre>"
fi

MESSAGE="${MESSAGE}$(ci_link)$(commit_block)"

send_message "${MESSAGE}"

if [[ "${BUILD_STATUS}" == "SUCCESS" && -n "${ANYKERNEL_ZIP}" && -f "${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}" ]]; then
  zip_size="$(wc -c < "${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}")"
  # Batas upload Bot API standar adalah 50 MB (52428800 bytes)
  if [[ "${zip_size}" -le 52428800 ]]; then
    sha=""
    if [[ -f "${ARTIFACTS_DIR}/SHA256SUMS.txt" ]]; then
      sha="$(grep -F "${ANYKERNEL_ZIP}" "${ARTIFACTS_DIR}/SHA256SUMS.txt" | awk '{print $1}' | head -n 1 || true)"
    fi
    send_document "${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}" \
      "${KERNEL_NAME} (${KERNEL_RELEASE})${sha:+
SHA256: ${sha}}"
  else
    log_warn "Ukuran ${ANYKERNEL_ZIP} melebihi 50 MB (${zip_size} bytes). Unduh melalui Artifacts CI."
    send_message "⚠️ ZIP <code>$(html_escape "${ANYKERNEL_ZIP}")</code> lebih dari 50 MB, tidak bisa dikirim bot. Unduh dari Artifacts CI.$(ci_link)"
  fi
elif [[ "${BUILD_STATUS}" != "SUCCESS" && -f "${ARTIFACTS_DIR}/build.log" ]]; then
  tail_log="$(mktemp --suffix=.log)"
  # Baris error biasanya berada di akhir log; sertakan juga baris "error:" pertama.
  {
    echo "=== Baris error pertama ==="
    grep -n -m 20 -E '(^|[^a-z])error:|Error [0-9]+' "${ARTIFACTS_DIR}/build.log" || echo "(tidak ditemukan)"
    echo
    echo "=== 200 baris terakhir ==="
    tail -n 200 "${ARTIFACTS_DIR}/build.log"
  } > "${tail_log}" || true
  send_document "${tail_log}" "Log error (${BUILD_STATUS}) - ${KERNEL_NAME}"
  rm -f "${tail_log}"
fi

if [[ "${TG_FAILED}" -ne 0 ]]; then
  log_warn "Sebagian notifikasi Telegram gagal dikirim (build tidak terpengaruh)."
fi
exit 0
