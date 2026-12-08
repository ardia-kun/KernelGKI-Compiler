#!/usr/bin/env bash
# ==============================================================================
# common.sh - Shared helper functions & configuration resolution
# ==============================================================================

if [[ -n "${_GKI_COMMON_SH_LOADED:-}" ]]; then
  return 0
fi
_GKI_COMMON_SH_LOADED=1

COMMON_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${COMMON_DIR}/.." && pwd)"
export COMMON_DIR REPO_ROOT

# --- Logging Helpers ---
_ts() {
  date -u +"%Y-%m-%d %H:%M:%S UTC"
}

log_info() {
  printf '[%s] [INFO] %s\n' "$(_ts)" "$*"
}

log_warn() {
  printf '[%s] [WARN] %s\n' "$(_ts)" "$*" >&2
}

log_error() {
  printf '[%s] [ERROR] %s\n' "$(_ts)" "$*" >&2
}

log_section() {
  printf '\n==============================================================================\n'
  printf '[%s] %s\n' "$(_ts)" "$*"
  printf '==============================================================================\n'
}

die() {
  log_error "$*"
  exit 1
}

normalize_bool() {
  local val="${1:-false}"
  case "${val,,}" in
    1|true|yes|y|on) echo "true" ;;
    0|false|no|n|off|"") echo "false" ;;
    *) die "Nilai boolean tidak valid: '${val}'" ;;
  esac
}

# --- Configuration Resolution (PARAM_* > Environment Variables > config.env) ---
load_config() {
  if [[ -f "${REPO_ROOT}/config.env" ]]; then
    # shellcheck disable=SC1091
    source "${REPO_ROOT}/config.env"
  fi

  # 1) String pipeline parameters (override only when non-empty)
  [[ -n "${PARAM_KERNEL_REPO:-}" ]] && KERNEL_REPO="${PARAM_KERNEL_REPO}"
  [[ -n "${PARAM_KERNEL_BRANCH:-}" ]] && KERNEL_BRANCH="${PARAM_KERNEL_BRANCH}"
  [[ -n "${PARAM_DEFCONFIG:-}" ]] && DEFCONFIG="${PARAM_DEFCONFIG}"
  [[ -n "${PARAM_CCACHE_MAXSIZE:-}" ]] && CCACHE_MAXSIZE="${PARAM_CCACHE_MAXSIZE}"
  [[ -n "${PARAM_BUILD_TIME_LIMIT:-}" ]] && BUILD_TIME_LIMIT="${PARAM_BUILD_TIME_LIMIT}"
  [[ -n "${PARAM_KERNEL_NAME:-}" ]] && KERNEL_NAME="${PARAM_KERNEL_NAME}"
  [[ -n "${PARAM_LOCALVERSION:-}" ]] && LOCALVERSION="${PARAM_LOCALVERSION}"
  [[ -n "${PARAM_CLANG_URL:-}" ]] && CLANG_URL="${PARAM_CLANG_URL}"
  [[ -n "${PARAM_EXTRA_CONFIGS:-}" ]] && EXTRA_CONFIGS="${PARAM_EXTRA_CONFIGS}"

  # 2) Enum pipeline parameters (override only when non-empty and != "auto")
  if [[ -n "${PARAM_GKI_VARIANT:-}" && "${PARAM_GKI_VARIANT}" != "auto" ]]; then
    GKI_VARIANT="${PARAM_GKI_VARIANT}"
  fi
  if [[ -n "${PARAM_LTO_MODE:-}" && "${PARAM_LTO_MODE}" != "auto" ]]; then
    LTO_MODE="${PARAM_LTO_MODE}"
  fi
  if [[ -n "${PARAM_ENABLE_KSU:-}" && "${PARAM_ENABLE_KSU}" != "auto" ]]; then
    ENABLE_KSU="${PARAM_ENABLE_KSU}"
  fi
  if [[ -n "${PARAM_RESOURCE_CLASS:-}" && "${PARAM_RESOURCE_CLASS}" != "auto" ]]; then
    RESOURCE_CLASS="${PARAM_RESOURCE_CLASS}"
  fi

  # 3) Boolean pipeline parameters (override when provided)
  [[ -n "${PARAM_USE_CCACHE:-}" ]] && USE_CCACHE="${PARAM_USE_CCACHE}"
  [[ -n "${PARAM_CLEAR_CCACHE:-}" ]] && CLEAR_CCACHE="${PARAM_CLEAR_CCACHE}"
  [[ -n "${PARAM_PACKAGE_ANYKERNEL3:-}" ]] && PACKAGE_ANYKERNEL3="${PARAM_PACKAGE_ANYKERNEL3}"

  # Normalize booleans
  USE_CCACHE="$(normalize_bool "${USE_CCACHE:-true}")"
  CLEAR_CCACHE="$(normalize_bool "${CLEAR_CCACHE:-false}")"
  PACKAGE_ANYKERNEL3="$(normalize_bool "${PACKAGE_ANYKERNEL3:-true}")"
  CCACHE_COMPRESS="$(normalize_bool "${CCACHE_COMPRESS:-true}")"
  ANYKERNEL3_AUTO_PATCH="$(normalize_bool "${ANYKERNEL3_AUTO_PATCH:-true}")"

  # Resolve GKI_VARIANT
  if [[ -z "${GKI_VARIANT:-}" || "${GKI_VARIANT}" == "auto" ]]; then
    if [[ "${KERNEL_BRANCH:-}" == *android13* || "${KERNEL_BRANCH:-}" == *android-13* ]]; then
      GKI_VARIANT="android13-5.10"
    else
      GKI_VARIANT="android12-5.10"
    fi
  fi

  case "${GKI_VARIANT}" in
    android12-5.10)
      CLANG_DEFAULT_VERSION="r416183b"
      CLANG_PRIMARY_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android12-release/clang-r416183b.tar.gz"
      CLANG_FALLBACK_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/tags/android-12.0.0_r0.35/clang-r416183b.tar.gz"
      ;;
    android13-5.10)
      CLANG_DEFAULT_VERSION="r450784e"
      CLANG_PRIMARY_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android14-release/clang-r450784e.tar.gz"
      CLANG_FALLBACK_URL="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/tags/android-14.0.0_r40/clang-r450784e.tar.gz"
      ;;
    *)
      die "GKI_VARIANT tidak valid: '${GKI_VARIANT}'. Pilihan yang didukung: android12-5.10, android13-5.10"
      ;;
  esac

  if [[ -n "${CLANG_URL:-}" ]]; then
    local url_hash
    url_hash="$(printf '%s' "${CLANG_URL}" | sha256sum | awk '{print $1}' | cut -c1-12)"
    CLANG_VERSION="${CLANG_VERSION:-custom-${url_hash}}"
    CLANG_CACHE_TAG="custom-${url_hash}"
  else
    CLANG_VERSION="${CLANG_VERSION:-${CLANG_DEFAULT_VERSION}}"
    CLANG_CACHE_TAG="aosp-clang-${CLANG_VERSION}"
  fi

  # Validate LTO_MODE and ENABLE_KSU
  case "${LTO_MODE:-thin}" in
    thin|none|full|defconfig) ;;
    *) die "LTO_MODE tidak valid: '${LTO_MODE}'. Pilihan: thin, none, full, defconfig" ;;
  esac

  case "${ENABLE_KSU:-none}" in
    none|official|next) ;;
    *) die "ENABLE_KSU tidak valid: '${ENABLE_KSU}'. Pilihan: none, official, next" ;;
  esac

  # Directories & job count
  WORK_DIR="${WORK_DIR:-${REPO_ROOT}/work}"
  TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-${REPO_ROOT}/toolchains/clang}"
  ARTIFACTS_DIR="${ARTIFACTS_DIR:-${REPO_ROOT}/artifacts}"
  CCACHE_DIR="${CCACHE_DIR:-${HOME}/.ccache}"
  KERNEL_DIR="${KERNEL_DIR:-${WORK_DIR}/kernel}"
  OUT_DIR="${OUT_DIR:-${WORK_DIR}/out}"
  ANYKERNEL_DIR="${ANYKERNEL_DIR:-${WORK_DIR}/AnyKernel3}"
  CCACHE_WRAPPER_DIR="${CCACHE_WRAPPER_DIR:-${WORK_DIR}/ccache-bin}"

  if [[ -z "${MAKE_JOBS:-}" ]]; then
    MAKE_JOBS="$(nproc 2>/dev/null || echo 4)"
  fi

  export \
    KERNEL_REPO KERNEL_BRANCH GKI_VARIANT DEFCONFIG \
    KERNEL_NAME LOCALVERSION LTO_MODE ENABLE_KSU EXTRA_CONFIGS \
    KBUILD_BUILD_USER KBUILD_BUILD_HOST KBUILD_BUILD_TIMESTAMP \
    CLANG_URL CLANG_VERSION CLANG_DEFAULT_VERSION \
    CLANG_PRIMARY_URL CLANG_FALLBACK_URL CLANG_CACHE_TAG \
    USE_CCACHE CLEAR_CCACHE CCACHE_MAXSIZE CCACHE_COMPRESS CCACHE_COMPRESSLEVEL \
    BUILD_TIME_LIMIT PACKAGE_ANYKERNEL3 ANYKERNEL3_REPO ANYKERNEL3_BRANCH ANYKERNEL3_AUTO_PATCH \
    WORK_DIR TOOLCHAIN_DIR ARTIFACTS_DIR CCACHE_DIR \
    KERNEL_DIR OUT_DIR ANYKERNEL_DIR CCACHE_WRAPPER_DIR MAKE_JOBS
}

init_cache_markers() {
  mkdir -p "${CCACHE_DIR}" "${TOOLCHAIN_DIR}" "${ARTIFACTS_DIR}" "${WORK_DIR}"

  printf '%s\n' "${CLANG_CACHE_TAG}-linux-x86_64" > /tmp/.toolchain-key
  printf 'gki-5.10|%s|%s|%s|%s|%s|%s|%s\n' \
    "${GKI_VARIANT}" \
    "${CLANG_CACHE_TAG}" \
    "${DEFCONFIG}" \
    "${LTO_MODE}" \
    "${ENABLE_KSU}" \
    "${KERNEL_REPO}" \
    "${KERNEL_BRANCH}" > /tmp/.ccache-scope

  if [[ ! -f /tmp/.ccache-progress-rev ]]; then
    printf 'initial\n' > /tmp/.ccache-progress-rev
  fi
}

export_ci_env() {
  local vars=(
    KERNEL_REPO KERNEL_BRANCH GKI_VARIANT DEFCONFIG
    KERNEL_NAME LOCALVERSION LTO_MODE ENABLE_KSU EXTRA_CONFIGS
    KBUILD_BUILD_USER KBUILD_BUILD_HOST KBUILD_BUILD_TIMESTAMP
    CLANG_URL CLANG_VERSION CLANG_DEFAULT_VERSION
    CLANG_PRIMARY_URL CLANG_FALLBACK_URL CLANG_CACHE_TAG
    USE_CCACHE CLEAR_CCACHE CCACHE_MAXSIZE CCACHE_COMPRESS CCACHE_COMPRESSLEVEL
    BUILD_TIME_LIMIT PACKAGE_ANYKERNEL3 ANYKERNEL3_REPO ANYKERNEL3_BRANCH ANYKERNEL3_AUTO_PATCH
    WORK_DIR TOOLCHAIN_DIR ARTIFACTS_DIR CCACHE_DIR
    KERNEL_DIR OUT_DIR ANYKERNEL_DIR CCACHE_WRAPPER_DIR MAKE_JOBS
  )

  if [[ -n "${BASH_ENV:-}" ]]; then
    local v val
    for v in "${vars[@]}"; do
      val="${!v:-}"
      printf 'export %s=%q\n' "${v}" "${val}" >> "${BASH_ENV}"
    done
  fi
}

print_config_summary() {
  log_section "Ringkasan Konfigurasi Kernel GKI 5.10"
  log_info "KERNEL_REPO      : ${KERNEL_REPO}"
  log_info "KERNEL_BRANCH    : ${KERNEL_BRANCH}"
  log_info "GKI_VARIANT      : ${GKI_VARIANT}"
  log_info "DEFCONFIG        : ${DEFCONFIG}"
  log_info "LTO_MODE         : ${LTO_MODE}"
  log_info "ENABLE_KSU       : ${ENABLE_KSU}"
  log_info "CLANG_VERSION    : ${CLANG_VERSION} (${CLANG_CACHE_TAG})"
  log_info "USE_CCACHE       : ${USE_CCACHE} (MAXSIZE=${CCACHE_MAXSIZE}, CLEAR=${CLEAR_CCACHE})"
  log_info "BUILD_TIME_LIMIT : ${BUILD_TIME_LIMIT}"
  log_info "PACKAGE_AK3      : ${PACKAGE_ANYKERNEL3}"
  log_info "MAKE_JOBS        : ${MAKE_JOBS}"
  log_info "WORK_DIR         : ${WORK_DIR}"
  log_info "TOOLCHAIN_DIR    : ${TOOLCHAIN_DIR}"
  log_info "CCACHE_DIR       : ${CCACHE_DIR}"
  log_info "ARTIFACTS_DIR    : ${ARTIFACTS_DIR}"
}

# Jika common.sh dijalankan langsung dengan argumen --init-ci, resolusi dan ekspor ke CI env
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  set -euo pipefail
  load_config
  init_cache_markers
  if [[ "${1:-}" == "--init-ci" ]]; then
    export_ci_env
  fi
  print_config_summary
fi
