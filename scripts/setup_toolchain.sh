#!/usr/bin/env bash
# ==============================================================================
# setup_toolchain.sh - Download & verifikasi AOSP Clang untuk GKI 5.10
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

log_section "Menyiapkan Toolchain AOSP Clang (${GKI_VARIANT} / ${CLANG_VERSION})"

TAG_FILE="${TOOLCHAIN_DIR}/.clang-cache-tag"

if [[ -x "${TOOLCHAIN_DIR}/bin/clang" && -f "${TAG_FILE}" ]] && [[ "$(cat "${TAG_FILE}")" == "${CLANG_CACHE_TAG}" ]]; then
  log_info "Toolchain cache valid ditemukan di ${TOOLCHAIN_DIR} (${CLANG_CACHE_TAG}). Melewati download."
  "${TOOLCHAIN_DIR}/bin/clang" --version | head -n 2
  exit 0
fi

log_info "Menyiapkan direktori toolchain bersih: ${TOOLCHAIN_DIR}"
rm -rf "${TOOLCHAIN_DIR}"
mkdir -p "${TOOLCHAIN_DIR}"

STAGING_DIR="${WORK_DIR}/toolchain-staging"
rm -rf "${STAGING_DIR}"
mkdir -p "${STAGING_DIR}"

cleanup_staging() {
  rm -rf "${STAGING_DIR}"
}
trap cleanup_staging EXIT

download_and_extract() {
  local url="$1"
  local dest_extract="$2"
  local archive_file="${STAGING_DIR}/clang-toolchain.archive"

  log_info "Mengunduh toolchain dari: ${url}"
  if ! curl -fSL --retry 3 --retry-delay 5 --connect-timeout 30 -o "${archive_file}" "${url}"; then
    return 1
  fi

  local file_desc
  file_desc="$(file -b "${archive_file}" || true)"
  log_info "Format arsip terdeteksi: ${file_desc}"

  if [[ "${url}" == *.tar.gz || "${url}" == *.tgz || "${file_desc}" == *gzip* ]]; then
    tar -xzf "${archive_file}" -C "${dest_extract}"
  elif [[ "${url}" == *.tar.xz || "${file_desc}" == *XZ* ]]; then
    tar -xJf "${archive_file}" -C "${dest_extract}"
  elif [[ "${url}" == *.tar.zst || "${file_desc}" == *Zstandard* ]]; then
    tar --zstd -xf "${archive_file}" -C "${dest_extract}"
  elif [[ "${url}" == *.tar.bz2 || "${file_desc}" == *bzip2* ]]; then
    tar -xjf "${archive_file}" -C "${dest_extract}"
  elif [[ "${url}" == *.zip || "${file_desc}" == *Zip* ]]; then
    unzip -q "${archive_file}" -d "${dest_extract}"
  else
    log_warn "Mencoba ekstraksi tar otomatis..."
    tar -xf "${archive_file}" -C "${dest_extract}"
  fi

  rm -f "${archive_file}"
}

if [[ -n "${CLANG_URL:-}" ]]; then
  if [[ "${CLANG_URL}" == *.git ]]; then
    log_info "Mengkloning toolchain via git: ${CLANG_URL}"
    git clone --depth=1 "${CLANG_URL}" "${STAGING_DIR}/extracted"
  else
    mkdir -p "${STAGING_DIR}/extracted"
    download_and_extract "${CLANG_URL}" "${STAGING_DIR}/extracted" || die "Gagal mengunduh/ekstrak custom CLANG_URL: ${CLANG_URL}"
  fi
else
  mkdir -p "${STAGING_DIR}/extracted"
  if ! download_and_extract "${CLANG_PRIMARY_URL}" "${STAGING_DIR}/extracted"; then
    log_warn "Download dari URL utama gagal, mencoba URL fallback..."
    rm -rf "${STAGING_DIR}/extracted"
    mkdir -p "${STAGING_DIR}/extracted"
    download_and_extract "${CLANG_FALLBACK_URL}" "${STAGING_DIR}/extracted" || die "Gagal mengunduh AOSP Clang (${CLANG_VERSION}) dari URL utama maupun fallback."
  fi
fi

# Deteksi root toolchain (lokasi yang berisi bin/clang)
CLANG_BIN_PATH="$(find "${STAGING_DIR}/extracted" -maxdepth 3 -type f -path '*/bin/clang' | head -n 1 || true)"
[[ -n "${CLANG_BIN_PATH}" ]] || die "Binary bin/clang tidak ditemukan setelah ekstraksi toolchain."

TOOLCHAIN_SRC_ROOT="$(cd -- "$(dirname -- "${CLANG_BIN_PATH}")/.." && pwd)"
log_info "Memindahkan toolchain dari ${TOOLCHAIN_SRC_ROOT} ke ${TOOLCHAIN_DIR}..."

shopt -s dotglob nullglob
mv "${TOOLCHAIN_SRC_ROOT}"/* "${TOOLCHAIN_DIR}/"
shopt -u dotglob nullglob

# Pastikan executable permissions tetap terjaga
chmod +x "${TOOLCHAIN_DIR}/bin/"* 2>/dev/null || true

[[ -x "${TOOLCHAIN_DIR}/bin/clang" ]] || die "bin/clang tidak dapat dieksekusi di ${TOOLCHAIN_DIR}/bin/clang"
[[ -x "${TOOLCHAIN_DIR}/bin/ld.lld" ]] || log_warn "ld.lld tidak ditemukan di ${TOOLCHAIN_DIR}/bin (pastikan toolchain lengkap)."

printf '%s\n' "${CLANG_CACHE_TAG}" > "${TAG_FILE}"

log_info "Toolchain berhasil disiapkan:"
"${TOOLCHAIN_DIR}/bin/clang" --version | head -n 3
if [[ -x "${TOOLCHAIN_DIR}/bin/ld.lld" ]]; then
  "${TOOLCHAIN_DIR}/bin/ld.lld" --version | head -n 1
fi
