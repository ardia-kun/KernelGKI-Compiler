#!/usr/bin/env bash
# ==============================================================================
# prune_artifacts.sh - Buang kernel image mentah dari artifacts
# ==============================================================================
# Image (~36 MB), Image.gz dan Image.lz4 sudah ada di dalam ZIP AnyKernel3,
# jadi menyimpannya lagi hanya membuat artifact CI membengkak (~60 MB -> ~20 MB).
# Image mentah hanya dihapus jika ZIP AnyKernel3 benar-benar ada; kalau build
# atau packaging gagal, semuanya tetap disimpan untuk debugging.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

ANYKERNEL_ZIP=""
if [[ -f "${ARTIFACTS_DIR}/build-status.env" ]]; then
  # shellcheck disable=SC1090
  source "${ARTIFACTS_DIR}/build-status.env"
fi

if [[ -z "${ANYKERNEL_ZIP}" || ! -f "${ARTIFACTS_DIR}/${ANYKERNEL_ZIP}" ]]; then
  log_info "ZIP AnyKernel3 tidak ditemukan; kernel image mentah tetap disimpan."
  exit 0
fi

for f in Image Image.gz Image.lz4; do
  if [[ -f "${ARTIFACTS_DIR}/${f}" ]]; then
    log_info "Menghapus ${f} ($(du -h "${ARTIFACTS_DIR}/${f}" | awk '{print $1}')) dari artifacts (sudah ada di ${ANYKERNEL_ZIP})."
    rm -f "${ARTIFACTS_DIR}/${f}"
  fi
done

log_info "Ukuran artifacts sekarang: $(du -sh "${ARTIFACTS_DIR}" | awk '{print $1}')"
