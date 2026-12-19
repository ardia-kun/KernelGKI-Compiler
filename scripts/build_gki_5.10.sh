#!/usr/bin/env bash
# ==============================================================================
# build_gki_5.10.sh - Kompilasi Kernel Android GKI 5.10 (ARM64 + AOSP Clang)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

log_section "Memulai Kompilasi Kernel Android GKI 5.10"

[[ -x "${TOOLCHAIN_DIR}/bin/clang" ]] || die "Toolchain Clang tidak ditemukan di ${TOOLCHAIN_DIR}/bin/clang. Jalankan ./scripts/setup_toolchain.sh terlebih dahulu."

# Pastikan ccache siap jika diaktifkan (mendukung eksekusi standalone maupun CI)
if [[ "${USE_CCACHE}" == "true" ]]; then
  if [[ ! -x "${CCACHE_WRAPPER_DIR}/clang" ]]; then
    "${SCRIPT_DIR}/setup_ccache.sh" init
  fi
  if [[ -z "${CCACHE_COMPILERCHECK:-}" ]]; then
    ver_line="$("${TOOLCHAIN_DIR}/bin/clang" --version | head -n 2 | tr '\n' ' ')"
    ver_hash="$(printf '%s' "${ver_line}" | sha256sum | awk '{print $1}' | cut -c1-16)"
    export CCACHE_COMPILERCHECK="string:${GKI_VARIANT}:${CLANG_CACHE_TAG}:${ver_hash}"
  fi
  export CCACHE_DIR CCACHE_MAXSIZE CCACHE_COMPRESS CCACHE_COMPRESSLEVEL
  export CCACHE_NOHASHDIR="${CCACHE_NOHASHDIR:-true}"
  export CCACHE_BASEDIR="${CCACHE_BASEDIR:-${WORK_DIR}}"
  export CCACHE_SLOPPINESS="${CCACHE_SLOPPINESS:-file_macro,locale,time_macros,include_file_mtime,include_file_ctime}"
  export PATH="${CCACHE_WRAPPER_DIR}:${TOOLCHAIN_DIR}/bin:${PATH}"
else
  export PATH="${TOOLCHAIN_DIR}/bin:${PATH}"
fi

export KBUILD_BUILD_USER KBUILD_BUILD_HOST KBUILD_BUILD_TIMESTAMP

mkdir -p "${WORK_DIR}" "${ARTIFACTS_DIR}"
BUILD_LOG="${ARTIFACTS_DIR}/build.log"
STATUS_ENV="${ARTIFACTS_DIR}/build-status.env"
BUILD_START_EPOCH="$(date -u +%s)"

write_status_env() {
  local status="$1"
  local exit_code="$2"
  local kernel_rel="${3:-unknown}"
  local end_epoch duration_s
  end_epoch="$(date -u +%s)"
  duration_s="$((end_epoch - BUILD_START_EPOCH))"

  cat > "${STATUS_ENV}" <<EOF
BUILD_STATUS=${status}
EXIT_CODE=${exit_code}
GKI_VARIANT=${GKI_VARIANT}
KERNEL_VERSION=5.10.${K_SUBLEVEL:-0}
KERNEL_RELEASE=${kernel_rel}
KERNEL_REPO=${KERNEL_REPO}
KERNEL_BRANCH=${KERNEL_BRANCH}
DEFCONFIG=${DEFCONFIG}
LTO_MODE=${LTO_MODE}
ENABLE_KSU=${ENABLE_KSU}
CLANG_VERSION=${CLANG_VERSION}
BUILD_DURATION_SEC=${duration_s}
EOF
}

# --- 1. Clone / Siapkan Source Code Kernel ---
log_section "1/5 Menyiapkan Source Code Kernel"
if [[ -d "${KERNEL_DIR}/.git" ]]; then
  current_remote="$(git -C "${KERNEL_DIR}" remote get-url origin 2>/dev/null || true)"
  if [[ "${current_remote}" == "${KERNEL_REPO}" ]]; then
    log_info "Menggunakan checkout yang ada dan mengambil commit terbaru dari ${KERNEL_BRANCH}..."
    git -C "${KERNEL_DIR}" fetch --depth=1 origin "${KERNEL_BRANCH}"
    git -C "${KERNEL_DIR}" checkout --detach FETCH_HEAD
    git -C "${KERNEL_DIR}" reset --hard FETCH_HEAD
    git -C "${KERNEL_DIR}" clean -fdx
  else
    log_info "Remote berubah (${current_remote} -> ${KERNEL_REPO}), mengkloning ulang..."
    rm -rf "${KERNEL_DIR}"
  fi
fi

if [[ ! -d "${KERNEL_DIR}/.git" ]]; then
  rm -rf "${KERNEL_DIR}"
  log_info "Mengkloning ${KERNEL_REPO} (branch/tag: ${KERNEL_BRANCH}, depth=1)..."
  if ! git clone --depth=1 --branch "${KERNEL_BRANCH}" --single-branch "${KERNEL_REPO}" "${KERNEL_DIR}"; then
    log_warn "Clone branch langsung gagal; mencoba fetch ref/SHA ${KERNEL_BRANCH}..."
    rm -rf "${KERNEL_DIR}"
    git init "${KERNEL_DIR}"
    git -C "${KERNEL_DIR}" remote add origin "${KERNEL_REPO}"
    git -C "${KERNEL_DIR}" fetch --depth=1 origin "${KERNEL_BRANCH}"
    git -C "${KERNEL_DIR}" checkout --detach FETCH_HEAD
  fi
fi

# Dukung layout kernel di root maupun di subdirektori common/
if [[ -f "${KERNEL_DIR}/Makefile" ]]; then
  KERNEL_SRC_DIR="${KERNEL_DIR}"
elif [[ -f "${KERNEL_DIR}/common/Makefile" ]]; then
  KERNEL_SRC_DIR="${KERNEL_DIR}/common"
else
  die "Makefile kernel tidak ditemukan di ${KERNEL_DIR} maupun ${KERNEL_DIR}/common."
fi

# --- 2. Validasi Versi Kernel GKI 5.10 ---
K_VERSION="$(awk -F= '/^VERSION[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' "${KERNEL_SRC_DIR}/Makefile")"
K_PATCHLEVEL="$(awk -F= '/^PATCHLEVEL[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' "${KERNEL_SRC_DIR}/Makefile")"
K_SUBLEVEL="$(awk -F= '/^SUBLEVEL[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' "${KERNEL_SRC_DIR}/Makefile")"
K_EXTRA="$(awk -F= '/^EXTRAVERSION[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}' "${KERNEL_SRC_DIR}/Makefile")"

log_info "Versi Kernel terdeteksi: ${K_VERSION}.${K_PATCHLEVEL}.${K_SUBLEVEL}${K_EXTRA}"
if [[ "${K_VERSION}" != "5" || "${K_PATCHLEVEL}" != "10" ]]; then
  write_status_env "FAILED" "1" "unsupported-${K_VERSION}.${K_PATCHLEVEL}"
  die "Workflow ini spesifik untuk kernel GKI 5.10, tetapi source yang dipilih adalah ${K_VERSION}.${K_PATCHLEVEL}.${K_SUBLEVEL}."
fi

# --- 3. Opsional: Patch Lokal & KernelSU ---
log_section "2/5 Integrasi Opsional (Patches & KernelSU)"

if [[ -d "${REPO_ROOT}/patches" ]]; then
  shopt -s nullglob
  PATCH_FILES=("${REPO_ROOT}/patches/"*.patch)
  shopt -u nullglob
  if [[ "${#PATCH_FILES[@]}" -gt 0 ]]; then
    for patch_file in "${PATCH_FILES[@]}"; do
      log_info "Menerapkan patch: $(basename "${patch_file}")"
      git -C "${KERNEL_SRC_DIR}" apply --whitespace=nowarn "${patch_file}"
    done
  else
    log_info "Tidak ada file *.patch di direktori patches/."
  fi
fi

KSU_MANUAL_HOOK_MODE="none"
if grep -qE 'ksu_handle_execve_ksud|ksu_handle_sys_read' \
  "${KERNEL_SRC_DIR}/fs/exec.c" "${KERNEL_SRC_DIR}/fs/read_write.c" 2>/dev/null; then
  KSU_MANUAL_HOOK_MODE="manual-v1.4"
elif grep -qE 'ksu_execveat_hook|ksu_vfs_read_hook|ksu_handle_faccessat|ksu_handle_stat' \
  "${KERNEL_SRC_DIR}/fs/exec.c" "${KERNEL_SRC_DIR}/fs/read_write.c" \
  "${KERNEL_SRC_DIR}/fs/open.c" "${KERNEL_SRC_DIR}/fs/stat.c" 2>/dev/null; then
  KSU_MANUAL_HOOK_MODE="manual-legacy"
fi
KSU_INTEGRATED_VARIANT="${ENABLE_KSU}"

if [[ "${ENABLE_KSU}" == "official" || "${ENABLE_KSU}" == "next" ]]; then
  rm -rf "${KERNEL_SRC_DIR}/KernelSU" "${KERNEL_SRC_DIR}/KernelSU-Next"
  if [[ -L "${KERNEL_SRC_DIR}/drivers/kernelsu" && ! -e "${KERNEL_SRC_DIR}/drivers/kernelsu" ]]; then
    log_warn "Menghapus symlink rusak drivers/kernelsu sebelum integrasi KernelSU..."
    rm -f "${KERNEL_SRC_DIR}/drivers/kernelsu"
  fi

  if [[ "${KSU_MANUAL_HOOK_MODE}" != "none" ]]; then
    log_warn "Manual hook KernelSU terdeteksi pada source kernel (${KSU_MANUAL_HOOK_MODE}), yang tidak kompatibel dengan KernelSU v3.x (tiann/KernelSU@main atau KernelSU-Next@dev)."
    log_info "Menggunakan KernelSU-Next tag v1.1.1 secara otomatis (mendukung penuh simbol manual hook & CONFIG_KSU_KPROBES_HOOK=n)..."
    (
      cd "${KERNEL_SRC_DIR}"
      curl -fLSs "https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/dev/kernel/setup.sh" | bash -s v1.1.1
    )
    KSU_INTEGRATED_VARIANT="next-v1.1.1 (${KSU_MANUAL_HOOK_MODE})"
  elif [[ "${ENABLE_KSU}" == "official" ]]; then
    log_info "Mengintegrasikan KernelSU (official)..."
    (
      cd "${KERNEL_SRC_DIR}"
      curl -fLSs "https://raw.githubusercontent.com/tiann/KernelSU/main/kernel/setup.sh" | bash -
    )
  else
    log_info "Mengintegrasikan KernelSU-Next (dev)..."
    (
      cd "${KERNEL_SRC_DIR}"
      curl -fLSs "https://raw.githubusercontent.com/KernelSU-Next/KernelSU-Next/dev/kernel/setup.sh" | bash -s dev
    )
  fi

  if [[ ! -f "${KERNEL_SRC_DIR}/drivers/kernelsu/Kconfig" ]] || \
     [[ ! -f "${KERNEL_SRC_DIR}/drivers/kernelsu/Makefile" && ! -f "${KERNEL_SRC_DIR}/drivers/kernelsu/Kbuild" ]]; then
    die "Integrasi KernelSU (${KSU_INTEGRATED_VARIANT}) gagal: drivers/kernelsu/Kconfig atau Makefile/Kbuild tidak ditemukan."
  fi
else
  log_info "KernelSU dinonaktifkan (ENABLE_KSU=none)."
  if [[ -L "${KERNEL_SRC_DIR}/drivers/kernelsu" && ! -e "${KERNEL_SRC_DIR}/drivers/kernelsu" ]]; then
    log_warn "Menghapus symlink rusak drivers/kernelsu beserta referensinya di drivers/Kconfig & drivers/Makefile..."
    rm -f "${KERNEL_SRC_DIR}/drivers/kernelsu"
    sed -i '\|drivers/kernelsu/Kconfig|d' "${KERNEL_SRC_DIR}/drivers/Kconfig" 2>/dev/null || true
    sed -i '\|kernelsu|d' "${KERNEL_SRC_DIR}/drivers/Makefile" 2>/dev/null || true
  fi
fi

# Hilangkan suffix '-dirty' pada versi kernel
if [[ ! -f "${KERNEL_SRC_DIR}/.scmversion" ]]; then
  touch "${KERNEL_SRC_DIR}/.scmversion"
fi

# --- 4. Konfigurasi Defconfig GKI 5.10 ---
log_section "3/5 Konfigurasi Defconfig (${DEFCONFIG})"

rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}"

HOSTCC_BIN="gcc"
HOSTCXX_BIN="g++"
if ! command -v gcc >/dev/null 2>&1; then
  HOSTCC_BIN="clang"
  HOSTCXX_BIN="clang++"
fi

MAKE_ARGS=(
  -C "${KERNEL_SRC_DIR}"
  "O=${OUT_DIR}"
  "ARCH=arm64"
  "SUBARCH=arm64"
  "LLVM=1"
  "LLVM_IAS=1"
  "CROSS_COMPILE=aarch64-linux-gnu-"
  "CC=clang"
  "HOSTCC=${HOSTCC_BIN}"
  "HOSTCXX=${HOSTCXX_BIN}"
  "KCFLAGS=-D__ANDROID_COMMON_KERNEL__"
  "DEPMOD=depmod"
  # LOCALVERSION diekspor sebagai environment variable oleh common.sh. Tanpa
  # baris ini Kbuild ikut menempelkannya setelah CONFIG_LOCALVERSION, sehingga
  # nama kernel dobel (mis. 5.10.275-aosp-5.10-aosp-5.10).
  "LOCALVERSION="
)

if command -v dtc >/dev/null 2>&1; then
  MAKE_ARGS+=("DTC=dtc")
fi

# Mendukung DEFCONFIG tunggal (mis. gki_defconfig) maupun gabungan fragment
read -r -a DEFCONFIG_TARGETS <<< "${DEFCONFIG}"
log_info "Menjalankan make ${DEFCONFIG_TARGETS[*]}..."
make "${MAKE_ARGS[@]}" "${DEFCONFIG_TARGETS[@]}"

CFG_TOOL="${KERNEL_SRC_DIR}/scripts/config"
CFG_FILE="${OUT_DIR}/.config"

# Penyesuaian LTO (penting untuk stabilitas RAM pada runner CircleCI)
if [[ -x "${CFG_TOOL}" ]]; then
  case "${LTO_MODE}" in
    thin)
      log_info "Mengatur mode LTO: ThinLTO (disarankan untuk GKI 5.10 di CI)"
      "${CFG_TOOL}" --file "${CFG_FILE}" -d LTO_NONE -e LTO_CLANG -e LTO_CLANG_THIN -d LTO_CLANG_FULL
      ;;
    none)
      log_info "Mengatur mode LTO: None (menonaktifkan LTO & CFI_CLANG)"
      "${CFG_TOOL}" --file "${CFG_FILE}" -e LTO_NONE -d LTO_CLANG -d LTO_CLANG_THIN -d LTO_CLANG_FULL -d CFI_CLANG
      ;;
    full)
      log_info "Mengatur mode LTO: Full LTO (membutuhkan RAM besar)"
      "${CFG_TOOL}" --file "${CFG_FILE}" -d LTO_NONE -e LTO_CLANG -d LTO_CLANG_THIN -e LTO_CLANG_FULL
      ;;
    defconfig)
      log_info "Mempertahankan konfigurasi LTO bawaan defconfig."
      ;;
  esac

  if [[ "${ENABLE_KSU}" != "none" ]]; then
    log_info "Mengaktifkan opsi Kconfig wajib untuk KernelSU..."
    "${CFG_TOOL}" --file "${CFG_FILE}" -e KSU -e KPROBES -e HAVE_KPROBES -e KPROBE_EVENTS -e OVERLAY_FS
    if [[ "${KSU_MANUAL_HOOK_MODE}" != "none" ]]; then
      log_info "Manual hook KernelSU terdeteksi (${KSU_MANUAL_HOOK_MODE}): menonaktifkan CONFIG_KSU_KPROBES_HOOK agar simbol manual hook terkompilasi."
      "${CFG_TOOL}" --file "${CFG_FILE}" -d KSU_KPROBES_HOOK
    fi
  else
    log_info "Menonaktifkan CONFIG_KSU pada .config..."
    "${CFG_TOOL}" --file "${CFG_FILE}" -d KSU
  fi

  if [[ -n "${LOCALVERSION:-}" ]]; then
    log_info "Mengatur CONFIG_LOCALVERSION=${LOCALVERSION}"
    "${CFG_TOOL}" --file "${CFG_FILE}" --set-str LOCALVERSION "${LOCALVERSION}"
  fi

  # Terapkan fragment dari config_fragments/*.config jika ada
  if [[ -d "${REPO_ROOT}/config_fragments" ]]; then
    shopt -s nullglob
    FRAGMENT_FILES=("${REPO_ROOT}/config_fragments/"*.config)
    shopt -u nullglob
    if [[ "${#FRAGMENT_FILES[@]}" -gt 0 && -x "${KERNEL_SRC_DIR}/scripts/kconfig/merge_config.sh" ]]; then
      log_info "Menggabungkan fragment dari config_fragments/..."
      ARCH=arm64 "${KERNEL_SRC_DIR}/scripts/kconfig/merge_config.sh" -m -O "${OUT_DIR}" "${CFG_FILE}" "${FRAGMENT_FILES[@]}"
    fi
  fi

  # Terapkan EXTRA_CONFIGS (format: CONFIG_FOO=y CONFIG_BAR=n CONFIG_BAZ="str")
  if [[ -n "${EXTRA_CONFIGS:-}" ]]; then
    log_info "Menerapkan EXTRA_CONFIGS: ${EXTRA_CONFIGS}"
    read -r -a EXTRA_ARR <<< "${EXTRA_CONFIGS}"
    for item in "${EXTRA_ARR[@]}"; do
      key="${item%%=*}"
      val="${item#*=}"
      key="${key#CONFIG_}"
      case "${val}" in
        y|Y) "${CFG_TOOL}" --file "${CFG_FILE}" -e "${key}" ;;
        m|M) "${CFG_TOOL}" --file "${CFG_FILE}" -m "${key}" ;;
        n|N) "${CFG_TOOL}" --file "${CFG_FILE}" -d "${key}" ;;
        *)
          val="${val%\"}"
          val="${val#\"}"
          "${CFG_TOOL}" --file "${CFG_FILE}" --set-str "${key}" "${val}"
          ;;
      esac
    done
  fi
fi

log_info "Menjalankan make olddefconfig..."
make "${MAKE_ARGS[@]}" olddefconfig

# --- 5. Kompilasi Kernel GKI 5.10 ---
log_section "4/5 Kompilasi Kernel GKI 5.10 (-j${MAKE_JOBS}, limit=${BUILD_TIME_LIMIT})"

BUILD_TARGETS=("Image" "Image.gz")
if grep -q 'Image\.lz4' "${KERNEL_SRC_DIR}/arch/arm64/Makefile" 2>/dev/null; then
  BUILD_TARGETS+=("Image.lz4")
fi

log_info "Target build: ${BUILD_TARGETS[*]}"
log_info "Compiler yang digunakan: $(command -v clang) ($(clang --version | head -n1))"

set +e
if [[ -n "${BUILD_TIME_LIMIT:-}" && "${BUILD_TIME_LIMIT}" != "0" && "${BUILD_TIME_LIMIT}" != "none" ]]; then
  timeout --signal=TERM --kill-after=30s "${BUILD_TIME_LIMIT}" \
    make "${MAKE_ARGS[@]}" -j"${MAKE_JOBS}" "${BUILD_TARGETS[@]}" 2>&1 | tee "${BUILD_LOG}"
  BUILD_RC=${PIPESTATUS[0]}
else
  make "${MAKE_ARGS[@]}" -j"${MAKE_JOBS}" "${BUILD_TARGETS[@]}" 2>&1 | tee "${BUILD_LOG}"
  BUILD_RC=${PIPESTATUS[0]}
fi
set -e

if [[ "${BUILD_RC}" -eq 124 || "${BUILD_RC}" -eq 137 || "${BUILD_RC}" -eq 143 ]]; then
  log_warn "Kompilasi mencapai batas waktu (${BUILD_TIME_LIMIT}, exit=${BUILD_RC})."
  log_warn "Progres kompilasi sejauh ini tetap ada di ccache dan akan disimpan oleh langkah checkpoint!"
  log_warn "Jalankan ulang pipeline di CircleCI untuk melanjutkan kompilasi dari ccache."
  write_status_env "CHECKPOINT" "${BUILD_RC}" "5.10.${K_SUBLEVEL}"
  cp -f "${CFG_FILE}" "${ARTIFACTS_DIR}/.config" 2>/dev/null || true
  exit 124
elif [[ "${BUILD_RC}" -ne 0 ]]; then
  log_error "Kompilasi gagal dengan kode keluar ${BUILD_RC}. 40 baris terakhir build.log:"
  tail -n 40 "${BUILD_LOG}" >&2 || true
  write_status_env "FAILED" "${BUILD_RC}" "5.10.${K_SUBLEVEL}"
  cp -f "${CFG_FILE}" "${ARTIFACTS_DIR}/.config" 2>/dev/null || true
  exit "${BUILD_RC}"
fi

# --- 6. Verifikasi & Pengumpulan Artifacts ---
log_section "5/5 Mengumpulkan Artifacts Build GKI 5.10"

BOOT_DIR="${OUT_DIR}/arch/arm64/boot"
[[ -f "${BOOT_DIR}/Image" ]] || {
  write_status_env "FAILED" "1" "5.10.${K_SUBLEVEL}"
  die "Kompilasi selesai tetapi ${BOOT_DIR}/Image tidak ditemukan!"
}

if [[ ! -f "${BOOT_DIR}/Image.lz4" ]] && command -v lz4 >/dev/null 2>&1; then
  log_info "Membuat Image.lz4 dari Image menggunakan lz4..."
  lz4 -l -12 --favor-decSpeed -f "${BOOT_DIR}/Image" "${BOOT_DIR}/Image.lz4"
fi

KERNEL_RELEASE="5.10.${K_SUBLEVEL}"
if [[ -f "${OUT_DIR}/include/config/kernel.release" ]]; then
  KERNEL_RELEASE="$(cat "${OUT_DIR}/include/config/kernel.release")"
fi

for f in Image Image.lz4 Image.gz; do
  if [[ -f "${BOOT_DIR}/${f}" ]]; then
    cp -f "${BOOT_DIR}/${f}" "${ARTIFACTS_DIR}/${f}"
    log_info "Artifact tersimpan: ${ARTIFACTS_DIR}/${f} ($(du -h "${ARTIFACTS_DIR}/${f}" | awk '{print $1}'))"
  fi
done

cp -f "${CFG_FILE}" "${ARTIFACTS_DIR}/.config"
[[ -f "${OUT_DIR}/System.map" ]] && cp -f "${OUT_DIR}/System.map" "${ARTIFACTS_DIR}/System.map"
[[ -f "${OUT_DIR}/Module.symvers" ]] && cp -f "${OUT_DIR}/Module.symvers" "${ARTIFACTS_DIR}/Module.symvers"

write_status_env "SUCCESS" "0" "${KERNEL_RELEASE}"

cat > "${ARTIFACTS_DIR}/build-info.txt" <<EOF
Kernel Name    : ${KERNEL_NAME}
Kernel Release : ${KERNEL_RELEASE}
GKI Variant    : ${GKI_VARIANT}
Kernel Repo    : ${KERNEL_REPO}
Kernel Branch  : ${KERNEL_BRANCH}
Defconfig      : ${DEFCONFIG}
LTO Mode       : ${LTO_MODE}
KernelSU       : ${KSU_INTEGRATED_VARIANT}
Clang Version  : ${CLANG_VERSION}
Built By       : ${KBUILD_BUILD_USER}@${KBUILD_BUILD_HOST}
Build Date UTC : $(date -u +"%Y-%m-%d %H:%M:%S UTC")
EOF

log_info "Build GKI 5.10 SUKSES! Kernel Release: ${KERNEL_RELEASE}"
