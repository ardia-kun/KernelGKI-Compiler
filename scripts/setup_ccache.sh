#!/usr/bin/env bash
# ==============================================================================
# setup_ccache.sh - Konfigurasi & checkpoint progres ccache untuk build GKI 5.10
# ==============================================================================
# Penggunaan:
#   ./scripts/setup_ccache.sh init         -> Inisialisasi ccache & snapshot awal
#   ./scripts/setup_ccache.sh checkpoint   -> Simpan statistik & deteksi progres
#   ./scripts/setup_ccache.sh stats        -> Tampilkan statistik ccache
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

ACTION="${1:-init}"

snapshot_ccache() {
  if [[ -d "${CCACHE_DIR}" ]]; then
    find "${CCACHE_DIR}" -type f \
      ! -name 'stats' \
      ! -name 'stats.lock' \
      ! -name '*.lock' \
      ! -name 'ccache.conf' \
      ! -name 'CACHEDIR.TAG' \
      ! -path "${CCACHE_DIR%/}/tmp/*" \
      -printf '%P %s\n' 2>/dev/null | sort | sha256sum | awk '{print $1}'
  else
    printf 'empty\n'
  fi
}

count_ccache_objects() {
  if [[ -d "${CCACHE_DIR}" ]]; then
    find "${CCACHE_DIR}" -type f \
      ! -name 'stats' \
      ! -name 'stats.lock' \
      ! -name '*.lock' \
      ! -name 'ccache.conf' \
      ! -name 'CACHEDIR.TAG' \
      ! -path "${CCACHE_DIR%/}/tmp/*" 2>/dev/null | wc -l | tr -d ' '
  else
    echo "0"
  fi
}

compute_compiler_check() {
  if [[ -x "${TOOLCHAIN_DIR}/bin/clang" ]]; then
    local ver_line ver_hash
    ver_line="$("${TOOLCHAIN_DIR}/bin/clang" --version | head -n 2 | tr '\n' ' ')"
    ver_hash="$(printf '%s' "${ver_line}" | sha256sum | awk '{print $1}' | cut -c1-16)"
    printf 'string:%s:%s:%s' "${GKI_VARIANT}" "${CLANG_CACHE_TAG}" "${ver_hash}"
  else
    printf 'string:%s:%s:unknown' "${GKI_VARIANT}" "${CLANG_CACHE_TAG}"
  fi
}

cmd_init() {
  log_section "Inisialisasi ccache (Progress-Saving Build Cache)"

  if [[ "${USE_CCACHE}" != "true" ]]; then
    log_info "USE_CCACHE=${USE_CCACHE}. Fitur ccache dinonaktifkan."
    return 0
  fi

  command -v ccache >/dev/null 2>&1 || die "ccache tidak terinstall. Jalankan ./scripts/setup_env.sh terlebih dahulu."

  mkdir -p "${CCACHE_DIR}" "${CCACHE_WRAPPER_DIR}" "${ARTIFACTS_DIR}"

  if [[ "${CLEAR_CCACHE}" == "true" ]]; then
    log_warn "CLEAR_CCACHE=true -> Membersihkan isi ${CCACHE_DIR}..."
    rm -rf "${CCACHE_DIR:?}"/*
  fi

  local compiler_check
  compiler_check="$(compute_compiler_check)"

  export CCACHE_DIR="${CCACHE_DIR}"
  export CCACHE_MAXSIZE="${CCACHE_MAXSIZE}"
  export CCACHE_COMPRESS="${CCACHE_COMPRESS}"
  export CCACHE_COMPRESSLEVEL="${CCACHE_COMPRESSLEVEL}"
  export CCACHE_NOHASHDIR="true"
  export CCACHE_BASEDIR="${WORK_DIR}"
  export CCACHE_SLOPPINESS="file_macro,locale,time_macros,include_file_mtime,include_file_ctime"
  export CCACHE_COMPILERCHECK="${compiler_check}"

  ccache -M "${CCACHE_MAXSIZE}" >/dev/null

  # Buat masquerade wrapper clang & clang++ agar make CC=clang otomatis memakai ccache
  # tanpa spasi di CC dan tanpa merusak Kbuild $(cc-option) / HOSTCC.
  local ccache_bin
  ccache_bin="$(command -v ccache)"
  ln -sf "${ccache_bin}" "${CCACHE_WRAPPER_DIR}/clang"
  ln -sf "${ccache_bin}" "${CCACHE_WRAPPER_DIR}/clang++"

  # Reset counter statistik untuk run saat ini (isi cache tetap utuh)
  ccache -z >/dev/null || true

  local obj_count before_hash
  obj_count="$(count_ccache_objects)"
  before_hash="$(snapshot_ccache)"
  printf '%s\n' "${before_hash}" > /tmp/.ccache-before-snapshot

  if [[ ! -f /tmp/.ccache-progress-rev ]]; then
    printf 'initial\n' > /tmp/.ccache-progress-rev
  fi

  # Ekspor ke BASH_ENV bila dijalankan di CircleCI
  if [[ -n "${BASH_ENV:-}" ]]; then
    {
      printf 'export CCACHE_DIR=%q\n' "${CCACHE_DIR}"
      printf 'export CCACHE_MAXSIZE=%q\n' "${CCACHE_MAXSIZE}"
      printf 'export CCACHE_COMPRESS=%q\n' "${CCACHE_COMPRESS}"
      printf 'export CCACHE_COMPRESSLEVEL=%q\n' "${CCACHE_COMPRESSLEVEL}"
      printf 'export CCACHE_NOHASHDIR=%q\n' "true"
      printf 'export CCACHE_BASEDIR=%q\n' "${WORK_DIR}"
      printf 'export CCACHE_SLOPPINESS=%q\n' "${CCACHE_SLOPPINESS}"
      printf 'export CCACHE_COMPILERCHECK=%q\n' "${compiler_check}"
      printf 'export CCACHE_WRAPPER_DIR=%q\n' "${CCACHE_WRAPPER_DIR}"
    } >> "${BASH_ENV}"
  fi

  log_info "Konfigurasi ccache aktif:"
  log_info "  - CCACHE_DIR           : ${CCACHE_DIR}"
  log_info "  - CCACHE_MAXSIZE       : ${CCACHE_MAXSIZE}"
  log_info "  - CCACHE_COMPILERCHECK : ${compiler_check}"
  log_info "  - CCACHE_WRAPPER_DIR   : ${CCACHE_WRAPPER_DIR}"
  log_info "  - Objek cache dipulihkan: ${obj_count} file"
  ccache -s || true
}

cmd_checkpoint() {
  log_section "Checkpoint Progres ccache"

  if [[ "${USE_CCACHE}" != "true" ]]; then
    log_info "USE_CCACHE=${USE_CCACHE}. Melewati checkpoint ccache."
    return 0
  fi

  mkdir -p "${ARTIFACTS_DIR}"
  export CCACHE_DIR="${CCACHE_DIR}"

  local stats_file="${ARTIFACTS_DIR}/ccache-stats.txt"
  if command -v ccache >/dev/null 2>&1; then
    ccache -s | tee "${stats_file}" || true
  fi

  local before_hash="none"
  if [[ -f /tmp/.ccache-before-snapshot ]]; then
    before_hash="$(cat /tmp/.ccache-before-snapshot)"
  fi

  local after_hash obj_count
  after_hash="$(snapshot_ccache)"
  obj_count="$(count_ccache_objects)"

  if [[ "${obj_count}" -gt 0 && "${after_hash}" != "${before_hash}" ]]; then
    local rev_tag
    rev_tag="rev-${CIRCLE_BUILD_NUM:-local}-$(date -u +%s)"
    printf '%s\n' "${rev_tag}" > /tmp/.ccache-progress-rev
    log_info "Progres ccache terdeteksi berubah (${obj_count} file cache)."
    log_info "Revision cache baru ditulis ke /tmp/.ccache-progress-rev: ${rev_tag}"
    log_info "CircleCI save_cache akan mengunggah progres build ini agar run berikutnya dapat melanjutkannya."
  else
    log_info "Tidak ada perubahan objek ccache baru (${obj_count} file cache)."
    if [[ ! -f /tmp/.ccache-progress-rev ]]; then
      printf 'initial\n' > /tmp/.ccache-progress-rev
    fi
  fi
}

cmd_stats() {
  export CCACHE_DIR="${CCACHE_DIR}"
  ccache -s
}

case "${ACTION}" in
  init) cmd_init ;;
  checkpoint) cmd_checkpoint ;;
  stats) cmd_stats ;;
  *) die "Argumen tidak dikenal untuk setup_ccache.sh: '${ACTION}'. Gunakan: init | checkpoint | stats" ;;
esac
