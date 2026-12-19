#!/usr/bin/env bash
# ==============================================================================
# package_anykernel.sh - Bungkus Image GKI 5.10 menjadi flashable AnyKernel3 ZIP
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

load_config

log_section "Packaging AnyKernel3 Flashable ZIP"

if [[ "${PACKAGE_ANYKERNEL3}" != "true" ]]; then
  log_info "PACKAGE_ANYKERNEL3=${PACKAGE_ANYKERNEL3}. Melewati packaging AnyKernel3."
  exit 0
fi

# Pilih image terbaik untuk GKI 5.10 (Image.lz4 > Image.gz > Image)
KERNEL_IMAGE=""
for candidate in "${ARTIFACTS_DIR}/Image.lz4" "${ARTIFACTS_DIR}/Image.gz" "${ARTIFACTS_DIR}/Image"; do
  if [[ -f "${candidate}" ]]; then
    KERNEL_IMAGE="${candidate}"
    break
  fi
done

[[ -n "${KERNEL_IMAGE}" ]] || die "Tidak ada kernel image (Image.lz4/Image.gz/Image) di ${ARTIFACTS_DIR}."

log_info "Menggunakan kernel image: $(basename "${KERNEL_IMAGE}")"

rm -rf "${ANYKERNEL_DIR}"
git clone --depth=1 --branch "${ANYKERNEL3_BRANCH}" "${ANYKERNEL3_REPO}" "${ANYKERNEL_DIR}"

if [[ "${ANYKERNEL3_AUTO_PATCH}" == "true" && -f "${ANYKERNEL_DIR}/anykernel.sh" ]]; then
  log_info "Menyesuaikan anykernel.sh untuk Android GKI 5.10 generic..."
  sed -i -E "s|^kernel\.string=.*|kernel.string=${KERNEL_NAME} GKI 5.10|g" "${ANYKERNEL_DIR}/anykernel.sh"
  sed -i -E "s|^do\.devicecheck=.*|do.devicecheck=0|g" "${ANYKERNEL_DIR}/anykernel.sh"
  sed -i -E "s|^device\.name[0-9]+=.*||g" "${ANYKERNEL_DIR}/anykernel.sh"
  # AnyKernel3 terbaru memakai BLOCK=/IS_SLOT_DEVICE= (huruf besar), versi lama
  # block=/is_slot_device=. Patch keduanya. Pakai "boot" (bukan "auto"): auto
  # memilih init_boot lebih dulu, padahal kernel GKI selalu berada di boot.
  sed -i -E "s|^(BLOCK\|block)=.*|\1=boot;|g" "${ANYKERNEL_DIR}/anykernel.sh"
  sed -i -E "s|^(IS_SLOT_DEVICE\|is_slot_device)=.*|\1=auto;|g" "${ANYKERNEL_DIR}/anykernel.sh"
  # Untuk GKI 5.10, biarkan ramdisk untouched jika hanya mengganti Image kernel
  sed -i -E "s|^do\.cleanup=.*|do.cleanup=1|g" "${ANYKERNEL_DIR}/anykernel.sh"

  # Pastikan patch benar-benar kena; jangan sampai path contoh omap ikut terbawa.
  if ! grep -qE "^(BLOCK|block)=boot;" "${ANYKERNEL_DIR}/anykernel.sh" || \
     ! grep -qE "^(IS_SLOT_DEVICE|is_slot_device)=auto;" "${ANYKERNEL_DIR}/anykernel.sh"; then
    die "Gagal menyesuaikan BLOCK/IS_SLOT_DEVICE di anykernel.sh (format AnyKernel3 berubah?)."
  fi
fi

cp -f "${KERNEL_IMAGE}" "${ANYKERNEL_DIR}/$(basename "${KERNEL_IMAGE}")"

KERNEL_RELEASE="5.10"
if [[ -f "${ARTIFACTS_DIR}/build-status.env" ]]; then
  # shellcheck disable=SC1090
  source "${ARTIFACTS_DIR}/build-status.env"
fi

TIMESTAMP="$(date -u +%Y%m%d-%H%M)"
SAFE_NAME="$(printf '%s' "${KERNEL_NAME}-${KERNEL_RELEASE}" | tr -cs 'A-Za-z0-9._-' '-' | sed 's/^-//;s/-$//')"
ZIP_NAME="${SAFE_NAME}-${TIMESTAMP}.zip"
ZIP_PATH="${ARTIFACTS_DIR}/${ZIP_NAME}"

(
  cd "${ANYKERNEL_DIR}"
  rm -rf .git .github README.md
  zip -r9 -q "${ZIP_PATH}" ./*
)

[[ -f "${ZIP_PATH}" ]] || die "Gagal membuat arsip AnyKernel3: ${ZIP_PATH}"

if [[ -f "${ARTIFACTS_DIR}/build-status.env" ]]; then
  printf 'ANYKERNEL_ZIP=%s\n' "${ZIP_NAME}" >> "${ARTIFACTS_DIR}/build-status.env"
fi

(
  cd "${ARTIFACTS_DIR}"
  sha256sum Image* "${ZIP_NAME}" 2>/dev/null > SHA256SUMS.txt || true
)

log_info "AnyKernel3 ZIP siap: ${ZIP_PATH} ($(du -h "${ZIP_PATH}" | awk '{print $1}'))"
