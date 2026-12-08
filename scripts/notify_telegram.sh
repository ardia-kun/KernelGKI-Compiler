#!/usr/bin/env bash
# ==============================================================================
# notify_telegram.sh - Notifikasi hasil build & upload artifact ke Telegram
# ==============================================================================
# Opsional: script ini keluar dengan status 0 secara senyap jika TG_BOT_TOKEN
# atau TG_CHAT_ID tidak diset.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

if [[ -z "${TG_BOT_TOKEN:-}" || -z "${TG_CHAT_ID:-}" ]]; then
  log_info "TG_BOT_TOKEN / TG_CHAT_ID tidak diset. Melewati notifikasi Telegram."
  exit 0
fi

html_escape() {
  local s="${1:-}"
  s="${s//&/&amp;}"
  s="${s//</&lt;}"
  s="${s//>/&gt;}"
  printf '%s' "${s}"
}

STATUS_ENV="${ARTIFACTS_DIR}/build-status.env"
BUILD_STATUS="UNKNOWN"
KERNEL_RELEASE="5.10"
BUILD_DURATION_SEC="0"
ANYKERNEL_ZIP=""

if [[ -f "${STATUS_ENV}" ]]; then
  # shellcheck disable=SC1090
  source "${STATUS_ENV}"
fi

CCACHE_SUMMARY=""
if [[ -f "${ARTIFACTS_DIR}/ccache-stats.txt" ]]; then
  CCACHE_SUMMARY="$(grep -E 'Hits:|Misses:|Cache size' "${ARTIFACTS_DIR}/ccache-stats.txt" | head -n 4 | sed 's/^[[:space:]]*//' || true)"
fi

CI_URL=""
if [[ -n "${CIRCLE_BUILD_URL:-}" ]]; then
  CI_URL="${CIRCLE_BUILD_URL}"
elif [[ -n "${GITHUB_SERVER_URL:-}" && -n "${GITHUB_REPOSITORY:-}" && -n "${GITHUB_RUN_ID:-}" ]]; then
  CI_URL="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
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
• <b>Variant:</b> <code>$(html_escape "${GKI_VARIANT}")</code> | <b>Clang:</b> <code>$(html_escape "${CLANG_VERSION}")</code>
• <b>Branch:</b> <code>$(html_escape "${KERNEL_BRANCH}")</code> | <b>Defconfig:</b> <code>$(html_escape "${DEFCONFIG}")</code>
• <b>LTO:</b> <code>$(html_escape "${LTO_MODE}")</code> | <b>KSU:</b> <code>$(html_escape "${ENABLE_KSU}")</code>
• <b>Durasi:</b> <code>$(html_escape "${BUILD_DURATION_SEC}")s</code>"

if [[ -n "${CCACHE_SUMMARY}" ]]; then
  MESSAGE="${MESSAGE}
• <b>ccache:</b>
<pre>$(html_escape "${CCACHE_SUMMARY}")</pre>"
fi

if [[ -n "${CI_URL}" ]]; then
  MESSAGE="${MESSAGE}
• <b>CI Log:</b> <a href=\"$(html_escape "${CI_URL}")\">Lihat Pipeline</a>"
fi

curl -fsS -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" \
  -d "chat_id=${TG_CHAT_ID}" \
  -d "parse_mode=HTML" \
  -d "disable_web_page_preview=true" \
  --data-urlencode "text=${MESSAGE}" >/dev/null || log_warn "Gagal mengirim pesan Telegram."

if [[ "${BUILD_STATUS}" == "SUCCESS" && -n "${ANYKERNEL_ZIP}" && -f "${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}" ]]; then
  zip_size="$(wc -c < "${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}")"
  # Batas upload Bot API standar adalah 50 MB (52428800 bytes)
  if [[ "${zip_size}" -le 52428800 ]]; then
    curl -fsS -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendDocument" \
      -F "chat_id=${TG_CHAT_ID}" \
      -F "document=@${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}" \
      -F "caption=${KERNEL_NAME} (${KERNEL_RELEASE})" >/dev/null || log_warn "Gagal mengunggah ZIP ke Telegram."
  else
    log_warn "Ukuran ${ANYKERNEL_ZIP} melebihi 50 MB (${zip_size} bytes). Unduh melalui tab Artifacts CircleCI."
  fi
elif [[ "${BUILD_STATUS}" != "SUCCESS" && -f "${ARTIFACTS_DIR}/build.log" ]]; then
  tail -n 200 "${ARTIFACTS_DIR}/build.log" > /tmp/build-error-tail.log || true
  curl -fsS -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendDocument" \
    -F "chat_id=${TG_CHAT_ID}" \
    -F "document=@/tmp/build-error-tail.log" \
    -F "caption=Log error terakhir (${BUILD_STATUS})" >/dev/null || true
  rm -f /tmp/build-error-tail.log
fi
