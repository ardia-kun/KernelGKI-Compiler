#!/usr/bin/env bash
# ==============================================================================
# setup_env.sh - Install dependencies untuk build kernel Android GKI 5.10
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

log_section "Menyiapkan Environment & Dependencies Host"

if command -v apt-get >/dev/null 2>&1; then
  SUDO=""
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    if command -v sudo >/dev/null 2>&1; then
      SUDO="sudo"
    else
      die "Script membutuhkan hak root atau 'sudo' untuk menjalankan apt-get."
    fi
  fi

  export DEBIAN_FRONTEND=noninteractive

  log_info "Memperbarui indeks paket apt..."
  ${SUDO} apt-get update -qq

  BASE_PACKAGES=(
    build-essential
    bc
    bison
    flex
    libssl-dev
    libelf-dev
    zlib1g-dev
    dwarves
    lz4
    zstd
    xz-utils
    cpio
    kmod
    device-tree-compiler
    python3
    python-is-python3
    perl
    ccache
    git
    curl
    wget
    rsync
    zip
    unzip
    jq
    file
    ca-certificates
    binutils-aarch64-linux-gnu
  )

  # Tambahkan library kompatibilitas ncurses/tinfo jika tersedia di repo Ubuntu
  # (AOSP clang-r416183b pada Ubuntu 22.04 kadang memerlukan libtinfo5/libncurses5)
  OPTIONAL_PACKAGES=(
    libncurses5
    libtinfo5
    libncurses-dev
  )

  for pkg in "${OPTIONAL_PACKAGES[@]}"; do
    if apt-cache show "${pkg}" >/dev/null 2>&1; then
      BASE_PACKAGES+=("${pkg}")
    fi
  done

  log_info "Menginstall paket dependencies kernel GKI 5.10..."
  ${SUDO} apt-get install -y --no-install-recommends "${BASE_PACKAGES[@]}"

  log_info "Membersihkan cache apt untuk menghemat ruang disk..."
  ${SUDO} apt-get clean >/dev/null 2>&1 || true
else
  log_warn "apt-get tidak ditemukan. Memverifikasi tool wajib sudah tersedia..."
  for tool in make gcc g++ git curl tar lz4 ccache python3 bc bison flex dtc pahole; do
    command -v "${tool}" >/dev/null 2>&1 || die "Tool '${tool}' tidak ditemukan di PATH."
  done
fi

log_info "Verifikasi versi tool build utama:"
log_info "  - git     : $(git --version)"
log_info "  - make    : $(make --version | head -n1)"
log_info "  - ccache  : $(ccache --version | head -n1)"
log_info "  - lz4     : $(lz4 --version 2>&1 | head -n1)"
log_info "  - pahole  : $(pahole --version 2>/dev/null || echo 'installed')"
log_info "  - dtc     : $(dtc --version 2>/dev/null || echo 'installed')"
log_info "  - python3 : $(python3 --version)"
