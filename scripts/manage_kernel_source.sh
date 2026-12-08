#!/usr/bin/env bash
# ==============================================================================
# manage_kernel_source.sh - Kelola profil source kernel GKI 5.10 (sources/*.env)
# ==============================================================================
# Penggunaan:
#   ./scripts/manage_kernel_source.sh <add|use|remove|list>
#   atau melalui env var ACTION=add|use|remove|list
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

ACTION="${1:-${ACTION:-list}}"
SOURCES_DIR="${REPO_ROOT}/sources"
CONFIG_ENV_FILE="${REPO_ROOT}/config.env"

mkdir -p "${SOURCES_DIR}"

validate_profile_name() {
  local raw="${1:-}"
  raw="${raw%.env}"
  if [[ -z "${raw}" ]]; then
    die "profile_name wajib diisi untuk aksi '${ACTION}'."
  fi
  if [[ ! "${raw}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ ]]; then
    die "Nama profile tidak valid: '${raw}'. Gunakan huruf/angka di awal, lalu maks 64 karakter [A-Za-z0-9._-]."
  fi
  printf '%s' "${raw}"
}

validate_url() {
  local url="${1:-}"
  [[ -n "${url}" ]] || die "kernel_repo wajib diisi."
  if [[ "${url}" =~ [[:space:]] ]]; then
    die "URL kernel_repo tidak boleh mengandung spasi atau baris baru."
  fi
  case "${url}" in
    https://*|http://*|ssh://*|git@*|file://*) ;;
    *) die "Format URL kernel_repo tidak didukung: '${url}'. Gunakan https://, http://, ssh://, git@, atau file://." ;;
  esac
}

validate_branch_input() {
  local branch="${1:-}"
  [[ -n "${branch}" ]] || die "kernel_branch wajib diisi."
  if [[ "${branch}" =~ [[:space:]] ]]; then
    die "kernel_branch tidak boleh mengandung spasi atau baris baru."
  fi
}

parse_makefile_version() {
  local mf_content="$1"
  local k_ver k_patch k_sub
  k_ver="$(printf '%s\n' "${mf_content}" | awk -F= '/^VERSION[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}')"
  k_patch="$(printf '%s\n' "${mf_content}" | awk -F= '/^PATCHLEVEL[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}')"
  k_sub="$(printf '%s\n' "${mf_content}" | awk -F= '/^SUBLEVEL[[:space:]]*=/{gsub(/[[:space:]]/, "", $2); print $2; exit}')"

  if [[ -z "${k_ver}" || -z "${k_patch}" ]]; then
    return 1
  fi

  DETECTED_KERNEL_VERSION="${k_ver}.${k_patch}.${k_sub:-0}"
  if [[ "${k_ver}" != "5" || "${k_patch}" != "10" ]]; then
    die "Source kernel terdeteksi sebagai Linux ${DETECTED_KERNEL_VERSION}. Compiler ini khusus untuk kernel Android GKI 5.10!"
  fi
  return 0
}

fetch_makefile_fast() {
  local repo="$1"
  local branch="$2"
  local clean_repo="${repo%.git}"
  local mf_text=""

  # 1) Fast path: GitHub raw URL
  if [[ "${clean_repo}" =~ ^https://github\.com/([^/]+/[^/]+)$ ]]; then
    local slug="${BASH_REMATCH[1]}"
    local path_candidate
    for path_candidate in "Makefile" "common/Makefile"; do
      if mf_text="$(curl -fsSL --connect-timeout 10 --max-time 20 "https://raw.githubusercontent.com/${slug}/${branch}/${path_candidate}" 2>/dev/null || true)" && [[ "${mf_text}" == *"VERSION ="* || "${mf_text}" == *"VERSION="* ]]; then
        printf '%s' "${mf_text}"
        return 0
      fi
    done
  fi

  # 2) Fast path: Google Gitiles (?format=TEXT -> base64)
  if [[ "${clean_repo}" == *"googlesource.com/"* ]]; then
    local path_candidate
    for path_candidate in "Makefile" "common/Makefile"; do
      if mf_text="$(curl -fsSL --connect-timeout 10 --max-time 20 "${clean_repo}/+/${branch}/${path_candidate}?format=TEXT" 2>/dev/null | base64 -d 2>/dev/null || true)" && [[ "${mf_text}" == *"VERSION ="* || "${mf_text}" == *"VERSION="* ]]; then
        printf '%s' "${mf_text}"
        return 0
      fi
    done
  fi

  # 3) Fallback: partial shallow clone without checkout (works on GitHub, GitLab, Gitea, file://)
  local tmp_repo
  tmp_repo="$(mktemp -d)"
  local ok="false"

  if GIT_TERMINAL_PROMPT=0 git clone --depth=1 --filter=blob:none --no-checkout --branch "${branch}" --single-branch "${repo}" "${tmp_repo}" >/dev/null 2>&1; then
    ok="true"
  elif GIT_TERMINAL_PROMPT=0 git clone --depth=1 --no-checkout --branch "${branch}" --single-branch "${repo}" "${tmp_repo}" >/dev/null 2>&1; then
    ok="true"
  elif [[ "${branch}" =~ ^[0-9a-fA-F]{7,40}$ ]]; then
    if git init "${tmp_repo}" >/dev/null 2>&1 && git -C "${tmp_repo}" remote add origin "${repo}" >/dev/null 2>&1; then
      if GIT_TERMINAL_PROMPT=0 git -C "${tmp_repo}" fetch --depth=1 --filter=blob:none origin "${branch}" >/dev/null 2>&1 \
         || GIT_TERMINAL_PROMPT=0 git -C "${tmp_repo}" fetch --depth=1 origin "${branch}" >/dev/null 2>&1; then
        git -C "${tmp_repo}" checkout --detach FETCH_HEAD >/dev/null 2>&1 || true
        ok="true"
      fi
    fi
  fi

  if [[ "${ok}" == "true" ]]; then
    local ref_target="HEAD"
    local path_candidate
    for path_candidate in "Makefile" "common/Makefile"; do
      if mf_text="$(git -C "${tmp_repo}" show "${ref_target}:${path_candidate}" 2>/dev/null || true)" && [[ -n "${mf_text}" ]]; then
        rm -rf "${tmp_repo}"
        printf '%s' "${mf_text}"
        return 0
      fi
    done
  fi

  rm -rf "${tmp_repo}"
  return 1
}

validate_repo_and_version() {
  local repo="$1"
  local branch="$2"
  DETECTED_KERNEL_VERSION="unknown"

  log_info "Memvalidasi akses repository & branch: ${repo} (${branch})..."
  local ls_ok="false"
  if GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code "${repo}" "${branch}" >/dev/null 2>&1; then
    ls_ok="true"
  elif [[ "${branch}" =~ ^[0-9a-fA-F]{7,40}$ ]]; then
    # Commit SHA mentah mungkin tidak muncul di git ls-remote refs
    local probe_dir
    probe_dir="$(mktemp -d)"
    if git init "${probe_dir}" >/dev/null 2>&1 && git -C "${probe_dir}" remote add origin "${repo}" >/dev/null 2>&1 \
       && GIT_TERMINAL_PROMPT=0 git -C "${probe_dir}" fetch --depth=1 origin "${branch}" >/dev/null 2>&1; then
      ls_ok="true"
    fi
    rm -rf "${probe_dir}"
  fi

  [[ "${ls_ok}" == "true" ]] || die "Repository atau branch '${branch}' di '${repo}' tidak dapat diakses atau tidak ditemukan."
  log_info "Repository & branch valid dan dapat diakses."

  log_info "Memeriksa versi Linux pada Makefile source kernel..."
  local mf_content=""
  if mf_content="$(fetch_makefile_fast "${repo}" "${branch}")" && [[ -n "${mf_content}" ]]; then
    if parse_makefile_version "${mf_content}"; then
      log_info "Versi kernel terverifikasi: Linux ${DETECTED_KERNEL_VERSION} (GKI 5.10 valid)."
    else
      log_warn "Makefile ditemukan tetapi VERSION/PATCHLEVEL tidak dapat diparsing. Melanjutkan tanpa versi spesifik."
    fi
  else
    log_warn "Tidak dapat mengambil Makefile untuk verifikasi cepat; validasi git ls-remote tetap lulus."
  fi
}

write_profile_file() {
  local profile_path="$1"
  python3 - "$profile_path" \
    "$PROFILE_NAME" "$KERNEL_REPO" "$KERNEL_BRANCH" "$GKI_VARIANT" "$DEFCONFIG" \
    "$KERNEL_NAME" "$LOCALVERSION" "$LTO_MODE" "$ENABLE_KSU" "$CLANG_URL" "$EXTRA_CONFIGS" <<'PY'
import sys

out_path = sys.argv[1]
keys = [
    "KERNEL_PROFILE",
    "KERNEL_REPO",
    "KERNEL_BRANCH",
    "GKI_VARIANT",
    "DEFCONFIG",
    "KERNEL_NAME",
    "LOCALVERSION",
    "LTO_MODE",
    "ENABLE_KSU",
    "CLANG_URL",
    "EXTRA_CONFIGS",
]
vals = sys.argv[2:]

def esc_dq(v: str) -> str:
    v = v.replace("\r", " ").replace("\n", " ").strip()
    v = v.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")
    return f'"{v}"'

lines = [f"{k}={esc_dq(v)}\n" for k, v in zip(keys, vals)]
with open(out_path, "w", encoding="utf-8") as f:
    f.writelines(lines)
PY
}

update_config_env() {
  [[ -f "${CONFIG_ENV_FILE}" ]] || die "File ${CONFIG_ENV_FILE} tidak ditemukan."
  python3 - "${CONFIG_ENV_FILE}" \
    "$PROFILE_NAME" "$KERNEL_REPO" "$KERNEL_BRANCH" "$GKI_VARIANT" "$DEFCONFIG" \
    "$KERNEL_NAME" "$LOCALVERSION" "$LTO_MODE" "$ENABLE_KSU" "$CLANG_URL" "$EXTRA_CONFIGS" <<'PY'
import re
import sys

cfg_path = sys.argv[1]
updates = {
    "KERNEL_PROFILE": sys.argv[2],
    "KERNEL_REPO": sys.argv[3],
    "KERNEL_BRANCH": sys.argv[4],
    "GKI_VARIANT": sys.argv[5],
    "DEFCONFIG": sys.argv[6],
    "KERNEL_NAME": sys.argv[7],
    "LOCALVERSION": sys.argv[8],
    "LTO_MODE": sys.argv[9],
    "ENABLE_KSU": sys.argv[10],
    "CLANG_URL": sys.argv[11],
    "EXTRA_CONFIGS": sys.argv[12],
}

def esc_dq(v: str) -> str:
    v = v.replace("\r", " ").replace("\n", " ").strip()
    v = v.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")
    return v

with open(cfg_path, "r", encoding="utf-8") as f:
    lines = f.readlines()

seen = set()
new_lines = []
patterns = {
    key: re.compile(r'^(: "\$\{' + re.escape(key) + r':=)((?:\\.|[^"\\])*)(\}")(.*)$')
    for key in updates
}

for line in lines:
    raw_line = line.rstrip("\r\n")
    replaced = False
    for key, val in updates.items():
        m = patterns[key].match(raw_line)
        if m:
            safe_val = esc_dq(val)
            new_lines.append(f"{m.group(1)}{safe_val}{m.group(3)}{m.group(4)}\n")
            seen.add(key)
            replaced = True
            break
    if not replaced:
        new_lines.append(line)

missing = [k for k in updates if k not in seen]
if missing:
    raise SystemExit(f"Kunci tidak ditemukan di config.env: {missing}")

with open(cfg_path, "w", encoding="utf-8") as f:
    f.writelines(new_lines)
PY
}

read_profile_into_vars() {
  local profile_file="$1"
  eval "$(python3 - "$profile_file" <<'PY'
import shlex
import sys

path = sys.argv[1]
allowed = {
    "KERNEL_PROFILE", "KERNEL_REPO", "KERNEL_BRANCH", "GKI_VARIANT", "DEFCONFIG",
    "KERNEL_NAME", "LOCALVERSION", "LTO_MODE", "ENABLE_KSU", "CLANG_URL", "EXTRA_CONFIGS"
}
data = {k: "" for k in allowed}
with open(path, "r", encoding="utf-8") as f:
    for raw in f:
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        if k in allowed:
            parts = shlex.split(v)
            data[k] = parts[0] if parts else ""

for k, v in data.items():
    print(f"{k}={shlex.quote(v)}")
PY
)"
}

get_active_profile_from_config() {
  python3 - "${CONFIG_ENV_FILE}" <<'PY'
import re, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    for line in f:
        m = re.match(r'^: "\$\{KERNEL_PROFILE:=([^"]*)"\}', line)
        if m:
            print(m.group(1))
            break
PY
}

write_github_output() {
  local key="$1"
  local val="$2"
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    printf '%s=%s\n' "${key}" "${val}" >> "${GITHUB_OUTPUT}"
  fi
}

append_summary() {
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    cat >> "${GITHUB_STEP_SUMMARY}"
  fi
}

cmd_add() {
  log_section "Menambahkan / Memperbarui Profil Source Kernel"

  PROFILE_NAME="$(validate_profile_name "${PROFILE_NAME:-}")"
  validate_url "${KERNEL_REPO:-}"
  validate_branch_input "${KERNEL_BRANCH:-}"

  DEFCONFIG="${DEFCONFIG:-gki_defconfig}"
  GKI_VARIANT="${GKI_VARIANT:-auto}"
  LTO_MODE="${LTO_MODE:-thin}"
  ENABLE_KSU="${ENABLE_KSU:-none}"
  KERNEL_NAME="${KERNEL_NAME:-KernelGKI-5.10-${PROFILE_NAME}}"
  LOCALVERSION="${LOCALVERSION:--${PROFILE_NAME}}"
  CLANG_URL="${CLANG_URL:-}"
  EXTRA_CONFIGS="${EXTRA_CONFIGS:-}"

  case "${GKI_VARIANT}" in
    auto|android12-5.10|android13-5.10) ;;
    *) die "GKI_VARIANT tidak valid: '${GKI_VARIANT}'." ;;
  esac
  case "${LTO_MODE}" in
    thin|none|full|defconfig) ;;
    *) die "LTO_MODE tidak valid: '${LTO_MODE}'." ;;
  esac
  case "${ENABLE_KSU}" in
    none|official|next) ;;
    *) die "ENABLE_KSU tidak valid: '${ENABLE_KSU}'." ;;
  esac

  if [[ "${GKI_VARIANT}" == "auto" ]]; then
    if [[ "${KERNEL_BRANCH}" == *android13* || "${KERNEL_BRANCH}" == *android-13* ]]; then
      GKI_VARIANT="android13-5.10"
    else
      GKI_VARIANT="android12-5.10"
    fi
  fi

  local validate_repo set_as_default
  validate_repo="$(normalize_bool "${VALIDATE_REPO:-true}")"
  set_as_default="$(normalize_bool "${SET_AS_DEFAULT:-true}")"

  DETECTED_KERNEL_VERSION="unverified"
  if [[ "${validate_repo}" == "true" ]]; then
    validate_repo_and_version "${KERNEL_REPO}" "${KERNEL_BRANCH}"
  else
    log_warn "VALIDATE_REPO=false -> melewati pengecekan git ls-remote & versi 5.10."
  fi

  local profile_path="${SOURCES_DIR}/${PROFILE_NAME}.env"
  write_profile_file "${profile_path}"
  log_info "Profil tersimpan di: ${profile_path}"

  if [[ "${set_as_default}" == "true" ]]; then
    update_config_env
    log_info "config.env diperbarui untuk menjadikan '${PROFILE_NAME}' sebagai source default aktif."
  else
    log_info "SET_AS_DEFAULT=false -> config.env tidak diubah."
  fi

  write_github_output "profile_name" "${PROFILE_NAME}"
  write_github_output "detected_version" "${DETECTED_KERNEL_VERSION}"
  write_github_output "active_updated" "${set_as_default}"

  append_summary <<EOF
### ✅ Profil Source Kernel Disimpan: \`${PROFILE_NAME}\`
- **Repository:** \`${KERNEL_REPO}\`
- **Branch/Tag/SHA:** \`${KERNEL_BRANCH}\`
- **Versi Terdeteksi:** \`${DETECTED_KERNEL_VERSION}\`
- **Varian GKI:** \`${GKI_VARIANT}\` | **Defconfig:** \`${DEFCONFIG}\`
- **LTO:** \`${LTO_MODE}\` | **KernelSU:** \`${ENABLE_KSU}\`
- **Dijadikan Default (\`config.env\`):** \`${set_as_default}\`

EOF
}

cmd_use() {
  log_section "Mengaktifkan Profil Source Kernel di config.env"

  PROFILE_NAME="$(validate_profile_name "${PROFILE_NAME:-}")"
  local profile_path="${SOURCES_DIR}/${PROFILE_NAME}.env"
  [[ -f "${profile_path}" ]] || die "Profil '${PROFILE_NAME}' tidak ditemukan di ${profile_path}."

  read_profile_into_vars "${profile_path}"
  PROFILE_NAME="${KERNEL_PROFILE:-${PROFILE_NAME}}"
  update_config_env

  log_info "config.env berhasil dialihkan ke profil '${PROFILE_NAME}' (${KERNEL_REPO} @ ${KERNEL_BRANCH})."
  write_github_output "profile_name" "${PROFILE_NAME}"
  write_github_output "active_updated" "true"

  append_summary <<EOF
### 🔄 Profil Aktif Dialihkan ke: \`${PROFILE_NAME}\`
- **Repository:** \`${KERNEL_REPO}\`
- **Branch/Tag/SHA:** \`${KERNEL_BRANCH}\`
- **Varian GKI:** \`${GKI_VARIANT}\` | **Defconfig:** \`${DEFCONFIG}\`

EOF
}

cmd_remove() {
  log_section "Menghapus Profil Source Kernel"

  PROFILE_NAME="$(validate_profile_name "${PROFILE_NAME:-}")"
  local profile_path="${SOURCES_DIR}/${PROFILE_NAME}.env"
  [[ -f "${profile_path}" ]] || die "Profil '${PROFILE_NAME}' tidak ditemukan di ${profile_path}."

  local active_profile
  active_profile="$(get_active_profile_from_config)"
  rm -f "${profile_path}"
  log_info "Profil '${PROFILE_NAME}' (${profile_path}) telah dihapus."

  if [[ "${active_profile}" == "${PROFILE_NAME}" ]]; then
    log_warn "Profil '${PROFILE_NAME}' sebelumnya adalah profil aktif di config.env. Jalankan aksi 'use' untuk memilih profil aktif lain jika diperlukan."
  fi

  write_github_output "profile_name" "${PROFILE_NAME}"
  write_github_output "active_updated" "false"

  append_summary <<EOF
### 🗑️ Profil Source Kernel Dihapus: \`${PROFILE_NAME}\`

EOF
}

cmd_list() {
  log_section "Daftar Profil Source Kernel GKI 5.10 (sources/)"
  local active_profile
  active_profile="$(get_active_profile_from_config)"

  python3 - "${SOURCES_DIR}" "${active_profile}" "${GITHUB_STEP_SUMMARY:-}" <<'PY'
import glob, os, shlex, sys

sources_dir, active_profile, summary_path = sys.argv[1], sys.argv[2], sys.argv[3]
files = sorted(glob.glob(os.path.join(sources_dir, "*.env")))

if not files:
    print("Belum ada profil source kernel tersimpan di sources/.")
    sys.exit(0)

rows = []
for fpath in files:
    data = {}
    with open(fpath, "r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            parts = shlex.split(v)
            data[k.strip()] = parts[0] if parts else ""
    pname = data.get("KERNEL_PROFILE") or os.path.basename(fpath)[:-4]
    mark = "✅ AKTIF" if pname == active_profile else "-"
    rows.append((
        pname,
        data.get("KERNEL_REPO", ""),
        data.get("KERNEL_BRANCH", ""),
        data.get("GKI_VARIANT", ""),
        data.get("DEFCONFIG", ""),
        data.get("LTO_MODE", ""),
        data.get("ENABLE_KSU", ""),
        mark,
    ))

header = ("Profile", "Repository", "Branch", "Variant", "Defconfig", "LTO", "KSU", "Status")
widths = [max(len(h), *(len(r[i]) for r in rows)) for i, h in enumerate(header)]
fmt = " | ".join(f"{{:<{w}}}" for w in widths)
print(fmt.format(*header))
print("-+-".join("-" * w for w in widths))
for r in rows:
    print(fmt.format(*r))

if summary_path:
    with open(summary_path, "a", encoding="utf-8") as sf:
        sf.write("### 📋 Daftar Profil Source Kernel (`sources/`)\n\n")
        sf.write("| " + " | ".join(header) + " |\n")
        sf.write("| " + " | ".join(["---"] * len(header)) + " |\n")
        for r in rows:
            sf.write("| " + " | ".join(f"`{c}`" if i < 7 else c for i, c in enumerate(r)) + " |\n")
        sf.write("\n")
PY
}

case "${ACTION}" in
  add) cmd_add ;;
  use) cmd_use ;;
  remove) cmd_remove ;;
  list) cmd_list ;;
  *) die "Aksi tidak valid: '${ACTION}'. Pilihan: add | use | remove | list" ;;
esac
