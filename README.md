# KernelGKI-Compiler (Android GKI 5.10)

Workflow otomatis berbasis **CircleCI** (serta dukungan opsional **GitHub Actions**) untuk mengompilasi kernel **Android Generic Kernel Image (GKI) versi 5.10** (`android12-5.10` & `android13-5.10`) secara konsisten, dilengkapi fitur **`ccache` penyimpan progres build** (*progress-saving cache*) dan packaging **AnyKernel3** siap flash.

---

## Fitur Utama

- **Spesifik untuk Android GKI 5.10 (`arm64`)**:
  - Memvalidasi otomatis `Makefile` kernel (`VERSION = 5`, `PATCHLEVEL = 10`) agar tidak salah source tree.
  - Menggunakan flag build resmi GKI 5.10 (`ARCH=arm64`, `LLVM=1`, `LLVM_IAS=1`, `CROSS_COMPILE=aarch64-linux-gnu-`, `HOSTCC=gcc`, `HOSTCXX=g++`, `KCFLAGS=-D__ANDROID_COMMON_KERNEL__`).
  - Memilih toolchain **AOSP Clang** resmi sesuai varian GKI 5.10:
    - `android12-5.10` → **`clang-r416183b`** (Clang 12.0.5)
    - `android13-5.10` → **`clang-r450784e`** (Clang 14.0.7)
    - Atau pakai toolchain kustom via parameter `clang_url` / `CLANG_URL`.
- **ccache Penyimpan Progres Build (*Progress-Saving*)**:
  - Menggunakan `when: always` pada langkah checkpoint dan `save_cache` di CircleCI sehingga **progres kompilasi tetap tersimpan** meskipun build berhenti karena error atau mencapai batas waktu (`BUILD_TIME_LIMIT`).
  - Run berikutnya otomatis melanjutkan dari objek `.o` yang sudah terkompilasi di `ccache`.
- **Siap Terkoneksi dengan CircleCI**:
  - Dilengkapi [`.circleci/config.yml`](.circleci/config.yml) versi `2.1` dengan **Pipeline Parameters** interaktif untuk menjalankan compile langsung dari tombol **Trigger Pipeline** di CircleCI UI maupun via API.
- **Stabil untuk Resource Container CI**:
  - Default `LTO_MODE=thin` agar aman pada container CircleCI `large` (4 vCPU / 8 GB RAM) tanpa OOM (*Out of Memory*).
- **AnyKernel3 Flashable ZIP & Artifacts**:
  - Otomatis membungkus `Image.lz4` / `Image.gz` / `Image` menjadi file `.zip` AnyKernel3 lengkap dengan `SHA256SUMS.txt`, `.config`, `System.map`, `Module.symvers`, `build.log`, dan `ccache-stats.txt`.
- **Opsional KernelSU, Custom Patches, & Notifikasi Telegram**:
  - Mendukung integrasi KernelSU (`official` / `next`), folder `patches/*.patch`, `config_fragments/*.config`, serta notifikasi hasil + upload artifact ke Telegram (jika `TG_BOT_TOKEN` & `TG_CHAT_ID` diset).

---

## Struktur Repository

| Path | Fungsi |
| :--- | :--- |
| [`.circleci/config.yml`](.circleci/config.yml) | Definisi pipeline & workflow CircleCI `2.1` (parameter manual, cache toolchain, ccache progress-saving, build, AnyKernel3, & artifacts) |
| [`config.env`](config.env) | Konfigurasi default build GKI 5.10, ccache, toolchain, dan timeout |
| [`scripts/common.sh`](scripts/common.sh) | Resolusi konfigurasi (prioritas `PARAM_*` > env var > `config.env`), pemetaan varian ke AOSP Clang, dan pembuatan key cache |
| [`scripts/setup_env.sh`](scripts/setup_env.sh) | Instalasi dependencies Ubuntu (`build-essential`, `bc`, `bison`, `flex`, `dwarves`, `lz4`, `ccache`, `dtc`, `binutils-aarch64-linux-gnu`, dll.) |
| [`scripts/setup_toolchain.sh`](scripts/setup_toolchain.sh) | Unduh, ekstrak, dan verifikasi AOSP Clang resmi (`clang-r416183b` / `clang-r450784e`) atau custom `CLANG_URL` |
| [`scripts/setup_ccache.sh`](scripts/setup_ccache.sh) | Inisialisasi masquerade wrapper `ccache`, konfigurasi hash deterministik, serta checkpoint & deteksi progres build |
| [`scripts/build_gki_5.10.sh`](scripts/build_gki_5.10.sh) | Clone source kernel, validasi versi `5.10`, integrasi patch/KernelSU, set LTO/defconfig, dan compile dengan soft-timeout checkpoint |
| [`scripts/package_anykernel.sh`](scripts/package_anykernel.sh) | Packaging `Image.lz4`/`Image.gz`/`Image` ke AnyKernel3 `.zip` + generate `SHA256SUMS.txt` |
| [`scripts/notify_telegram.sh`](scripts/notify_telegram.sh) | Pengirim status build, statistik `ccache`, dan file artifact/log ke Telegram (opsional) |
| [`scripts/manage_kernel_source.sh`](scripts/manage_kernel_source.sh) | Menambah, memvalidasi (Linux 5.10), memilih, melihat daftar, dan menghapus profil source di `sources/` |
| [`sources/`](sources/) | Direktori penyimpanan profil source kernel (`aosp-android12-5.10.env`, `aosp-android13-5.10.env`, & profil kustom) |
| [`.github/workflows/add-kernel-source.yml`](.github/workflows/add-kernel-source.yml) | Workflow menu **Actions** (`Add / Manage Kernel Source`) untuk menambah & mengaktifkan source kernel langsung dari UI GitHub |
| [`.github/workflows/build-gki-5.10.yml`](.github/workflows/build-gki-5.10.yml) | Workflow manual GitHub Actions (`workflow_dispatch`) menggunakan script yang sama |
| [`.github/workflows/trigger-circleci.yml`](.github/workflows/trigger-circleci.yml) | Workflow manual GitHub Actions untuk memicu CircleCI pipeline langsung lewat API v2 |

---

## Cara Menghubungkan Repo Ini ke CircleCI

Ikuti langkah berikut untuk menjalankan compile GKI 5.10 di CircleCI:

### 1. Hubungkan Repository GitHub ke CircleCI
1. Buka [CircleCI](https://app.circleci.com/) dan login menggunakan akun **GitHub** Anda.
2. Pada dashboard CircleCI, pilih organisasi GitHub Anda (misalnya `ardia-kun`), lalu buka menu **Projects**.
3. Cari repository **`KernelGKI-Compiler`** dan klik **Set Up Project** (atau **Create Project**).
4. Saat diminta memilih file konfigurasi:
   - Pilih **Fastest / Existing config** (`Use the .circleci/config.yml in my repo`).
   - Masukkan branch **`main`**.
   - Klik **Set Up Project** / **Let's Go**.
5. CircleCI otomatis mendeteksi [`.circleci/config.yml`](.circleci/config.yml) dan langsung siap menjalankan build.

### 2. (Opsional) Tambahkan Environment Variables di CircleCI
Buka **Project Settings** → **Environment Variables** di CircleCI jika Anda ingin mengatur variabel global tanpa mengubah `config.env`, atau menambahkan token rahasia:

| Variabel | Wajib? | Keterangan |
| :--- | :---: | :--- |
| `KERNEL_REPO` | Opsional | Override default URL repository kernel GKI 5.10 |
| `KERNEL_BRANCH` | Opsional | Override default branch/tag/SHA kernel (mis. `android13-5.10`) |
| `DEFCONFIG` | Opsional | Override default defconfig (default: `gki_defconfig`) |
| `TG_BOT_TOKEN` | Opsional | Token bot Telegram dari `@BotFather` untuk menerima notifikasi & hasil ZIP |
| `TG_CHAT_ID` | Opsional | ID chat/grup/channel Telegram tujuan notifikasi |
| `TG_TOPIC_ID` | Opsional | ID topik (`message_thread_id`) jika grup memakai fitur Topics |

> [!TIP]
> Jika Anda menggunakan integrasi **CircleCI GitHub App** terbaru dan ingin memicu CircleCI lewat GitHub Actions ([`.github/workflows/trigger-circleci.yml`](.github/workflows/trigger-circleci.yml)), buat *Personal API Token* di **CircleCI User Settings → Personal API Tokens**, lalu simpan sebagai GitHub Secret bernama `CIRCLE_TOKEN` di `Settings → Secrets and variables → Actions`.

### 3. Menjalankan Compile di CircleCI
Anda bisa menjalankan compile dengan 3 cara:

1. **Manual lewat CircleCI UI (Direkomendasikan untuk kustomisasi cepat)**:
   - Buka project `KernelGKI-Compiler` di CircleCI → klik **Trigger Pipeline** (kanan atas).
   - Isi **Pipeline Parameters** sesuai kebutuhan (misalnya `kernel_repo`, `kernel_branch`, `gki_variant`, `lto_mode`, `enable_ksu`, `clear_ccache`), lalu klik **Trigger Pipeline**.
2. **Otomatis lewat Git Push**:
   - Edit nilai default di [`config.env`](config.env), commit, lalu `git push origin main`.
   - CircleCI otomatis menjalankan pipeline dengan nilai terbaru dari `config.env`.
3. **Lewat Tab GitHub Actions**:
   - Jalankan workflow **Add / Manage Kernel Source** untuk menyimpan & mengaktifkan source kernel baru ke repo.
   - Jalankan workflow **Trigger CircleCI GKI 5.10 Pipeline** untuk memicu CircleCI dari GitHub UI, atau jalankan **Build Android GKI 5.10 Kernel** jika ingin build langsung di runner GitHub Actions.

---

## Auto Build & GitHub Release

Workflow **Auto Build & Release** (`.github/workflows/auto-release.yml`) berjalan **setiap ada commit baru** di branch kernel default (`KERNEL_REPO`/`KERNEL_BRANCH` di `config.env`), tanpa jadwal berkala. Kernel di-build di commit itu lalu diterbitkan sebagai **GitHub Release** berisi ZIP AnyKernel3, `SHA256SUMS.txt`, dan changelog (daftar commit sejak rilis sebelumnya). Notifikasi Telegram ikut terkirim bila secret Telegram sudah diset.

- Pemicunya `.github/workflows/trigger-build.yml` di repo kernel. Repo itu butuh secret `COMPILER_TOKEN`: fine-grained token yang hanya punya akses **Actions: Read and write** ke repo KernelGKI-Compiler.
- Jalankan manual: tab Actions → **Auto Build & Release** → Run workflow (centang `force` untuk build ulang commit yang sama).
- KernelSU default: `official` (bisa diganti lewat input `enable_ksu`).
- Rilis memakai `GITHUB_TOKEN` bawaan, tidak perlu secret tambahan.

## Setup Notifikasi Telegram

Bot akan mengirim pesan saat build **dimulai**, lalu hasilnya: ✅ sukses + file ZIP AnyKernel3 (dengan SHA256), ⏸️ checkpoint ccache, atau ❌ gagal + potongan log error.

1. **Buat bot**: chat [@BotFather](https://t.me/BotFather) → `/newbot` → simpan token yang diberikan (`TG_BOT_TOKEN`).
2. **Siapkan chat tujuan**:
   - Chat pribadi: kirim `/start` ke bot Anda dulu.
   - Grup/channel: tambahkan bot ke grup/channel (untuk channel, jadikan admin).
3. **Ambil chat ID** (`TG_CHAT_ID`): kirim satu pesan ke bot/grup, lalu buka `https://api.telegram.org/bot<TOKEN>/getUpdates` dan salin nilai `"chat":{"id":...}`. ID grup/channel diawali `-100`.
4. **Simpan sebagai secret** (jangan ditulis di repo):
   - CircleCI: **Project Settings → Environment Variables** → `TG_BOT_TOKEN`, `TG_CHAT_ID` (opsional `TG_TOPIC_ID`).
   - GitHub Actions: **Settings → Secrets and variables → Actions** → secret dengan nama yang sama.
5. **Tes tanpa build**:
   - GitHub Actions: jalankan workflow **Test Telegram Notification** di tab Actions.
   - CircleCI: **Trigger Pipeline** dengan parameter `telegram_test` = `true`.

Jika gagal, log CI menampilkan alasan dari Telegram (mis. `chat not found` → belum `/start` ke bot atau chat ID salah; `Unauthorized` → token salah). Kegagalan kirim notifikasi tidak pernah menggagalkan build.

## Menambah & Mengelola Source Kernel lewat Menu Actions (`Add / Manage Kernel Source`)

Anda dapat menambahkan, mengganti, melihat, atau menghapus profil source kernel langsung dari tab **Actions** GitHub tanpa perlu mengedit file secara manual lewat [`.github/workflows/add-kernel-source.yml`](.github/workflows/add-kernel-source.yml).

### Prasyarat Izin GitHub Actions (Sekali Saja)
Agar workflow dapat menyimpan perubahan profil (`sources/*.env` dan `config.env`) ke repository Anda:
1. Buka repository di GitHub → **Settings** → **Actions** → **General**.
2. Pada bagian **Workflow permissions**, pastikan opsi **Read and write permissions** aktif, lalu klik **Save**.

### Cara Penggunaan di Menu Actions
1. Buka tab **Actions** di GitHub → pilih workflow **Add / Manage Kernel Source** → klik **Run workflow**.
2. Pilih `action`:
   - **`add`**: Menambah atau memperbarui profil source baru (`sources/<profile_name>.env`).
     - Isi `profile_name` (mis. `poco-f5-5.10`), `kernel_repo`, `kernel_branch`, `defconfig`, `gki_variant`, `lto_mode`, dan `enable_ksu`.
     - Jika `validate_repo` aktif (`true`), workflow memverifikasi akses repository/branch dan memeriksa `Makefile` untuk memastikan source adalah **Linux 5.10**.
     - Jika `set_as_default` aktif (`true`), [`config.env`](config.env) otomatis diperbarui ke profil baru ini.
     - Jika `compile_on_github` aktif (`true`), GitHub Actions langsung menjalankan kompilasi kernel tersebut setelah profil disimpan (memakai runner `ubuntu-24.04`, pembersihan disk otomatis, progress-saving `ccache`, dan upload ZIP AnyKernel3 ke Artifacts).
     - Jika `trigger_circleci` aktif (`true`), compile CircleCI langsung dipicu setelah commit tersimpan (lewat API v2 jika `CIRCLE_TOKEN` tersedia, atau via push webhook CircleCI).
   - **`use`**: Mengalihkan profil default aktif pada [`config.env`](config.env) ke salah satu profil yang sudah tersimpan di [`sources/`](sources/) (cukup isi `profile_name`; bisa juga centang `compile_on_github: true` untuk langsung compile).
   - **`list`**: Menampilkan tabel seluruh profil source yang tersimpan pada log & ringkasan Actions.
   - **`remove`**: Menghapus profil tertentu dari [`sources/`](sources/).
3. **Compile Langsung di GitHub Actions**:
   - Anda juga dapat menjalankan kompilasi kapan saja lewat tab **Actions → Build Android GKI 5.10 Kernel → Run workflow** (opsional pilih `kernel_profile`; default `mizuno-oplus`).
   - Runner otomatis membersihkan paket bawaan yang tidak terpakai untuk memberi ruang disk ekstra, menyimpan progres `ccache` antar run, serta mengunggah `Image`, `Image.lz4`, `Image.gz`, `.config`, dan ZIP AnyKernel3 ke tab **Artifacts** pada halaman run tersebut.
4. Saat menjalankan build di CircleCI (**Trigger Pipeline**) atau **Trigger CircleCI GKI 5.10 Pipeline**, Anda juga dapat langsung mengisi parameter **`kernel_profile`** (misalnya `aosp-5.10` atau `aosp-android13-5.10`) tanpa harus mengubah [`config.env`](config.env).

---

## Cara Kerja `ccache` Penyimpan Progres Build

Cache di CircleCI bersifat **immutable** (*write-once per key*): jika cache key sudah pernah ditulis, `save_cache` dengan key yang sama akan dilewati. Untuk memastikan progres compile **selalu tersimpan dan dapat dilanjutkan**, workflow ini menerapkan mekanisme berikut:

1. **Compiler Identity Stabil (`CCACHE_COMPILERCHECK`)**:
   - Pada container CI, toolchain Clang yang diekstrak/di-restore memiliki timestamp (`mtime`) baru di setiap run.
   - [`scripts/setup_ccache.sh`](scripts/setup_ccache.sh) menyetel `CCACHE_COMPILERCHECK=string:<variant>:<tag>:<sha256_clang_version>` sehingga `ccache` tetap mengenali compiler yang sama dan menghasilkan **cache hit tinggi**.
2. **Kompilasi Deterministik**:
   - Menggunakan masquerade wrapper (`CCACHE_WRAPPER_DIR/clang` → `ccache`) sehingga `CC=clang` tetap kompatibel dengan Kbuild tanpa spasi.
   - Mengatur `CCACHE_NOHASHDIR=true`, `CCACHE_BASEDIR`, `CCACHE_SLOPPINESS=file_macro,locale,time_macros,include_file_mtime,include_file_ctime`, serta `KBUILD_BUILD_TIMESTAMP` tetap (`1970-01-01`).
3. **Checkpoint Otomatis Saat Selesai, Error, maupun Timeout (`when: always`)**:
   - Sebelum compile dimulai, `setup_ccache.sh init` mencatat fingerprint file objek cache di `/tmp/.ccache-before-snapshot`.
   - Jika build memakan waktu lama dan menyentuh batas `BUILD_TIME_LIMIT` (default `45m`), [`scripts/build_gki_5.10.sh`](scripts/build_gki_5.10.sh) menghentikan `make` dengan rapi (`exit 124`) **sebelum** runner CircleCI memutus job secara paksa.
   - Langkah `Checkpoint ccache Progress & Stats` (`when: always`) membandingkan isi `CCACHE_DIR` dengan snapshot awal. Jika ada objek `.o` baru yang berhasil dikompilasi, script menulis revisi baru ke `/tmp/.ccache-progress-rev`.
   - Langkah `Save ccache Progress Cache` (`when: always`) mengunggah `/home/circleci/.ccache` dengan key:
     ```text
     ccache-v1-{{ checksum "/tmp/.ccache-scope" }}-{{ .Branch }}-{{ checksum "/tmp/.ccache-progress-rev" }}
     ```
4. **Melanjutkan Progres pada Run Berikutnya**:
   - Saat Anda menekan **Trigger Pipeline** lagi (atau **Rerun** / push perbaikan), `restore_cache` otomatis mencari cache terbaru yang cocok pada prefix `ccache-v1-{{ checksum "/tmp/.ccache-scope" }}-{{ .Branch }}-` (dan fallback `ccache-v1-{{ checksum "/tmp/.ccache-scope" }}-`), lalu melanjutkan kompilasi dari objek yang tersisa.

> [!NOTE]
> Jika suatu saat Anda ingin memulai kompilasi bersih tanpa cache lama, set parameter `clear_ccache: true` saat memicu pipeline.

---

## Referensi Parameter & Konfigurasi

Prioritas konfigurasi dari tertinggi ke terendah:
1. **CircleCI Pipeline Parameters / GitHub Actions Inputs** (`PARAM_*`)
2. **Profil Source Kernel eksplisit (`kernel_profile` → `sources/<nama>.env`)**
3. **Environment Variables** (CircleCI Project Env Vars / shell exports)
4. **Nilai default di [`config.env`](config.env)**

### Parameter Pipeline CircleCI ([`.circleci/config.yml`](.circleci/config.yml))

| Parameter | Tipe | Default | Keterangan |
| :--- | :--- | :--- | :--- |
| `kernel_profile` | `string` | `""` | Nama profil di `sources/<nama>.env` (kosong = pakai `config.env` / env var) |
| `kernel_repo` | `string` | `""` | URL Git repository kernel GKI 5.10 (kosong = pakai profil / `config.env`) |
| `kernel_branch` | `string` | `""` | Branch, tag, atau commit SHA kernel target |
| `gki_variant` | `enum` | `auto` | `auto`, `android12-5.10` (`clang-r416183b`), `android13-5.10` (`clang-r450784e`) |
| `defconfig` | `string` | `""` | Defconfig target (kosong = `gki_defconfig`) |
| `lto_mode` | `enum` | `auto` | `auto`, `thin` (disarankan), `none`, `full`, `defconfig` |
| `use_ccache` | `boolean` | `true` | Aktifkan `ccache` untuk menyimpan & melanjutkan progres build |
| `clear_ccache` | `boolean` | `false` | Hapus cache `ccache` lama sebelum mulai kompilasi |
| `ccache_maxsize` | `string` | `""` | Batas maksimal ukuran ccache (default `4G`) |
| `build_time_limit` | `string` | `""` | Soft-timeout compile (mis. `45m`, isi `0` untuk menonaktifkan) |
| `enable_ksu` | `enum` | `auto` | `auto`, `none`, `official`, `next` |
| `package_anykernel3` | `boolean` | `true` | Buat file `.zip` AnyKernel3 di folder artifacts |
| `kernel_name` | `string` | `""` | Nama kernel untuk penamaan `.zip` & pesan notifikasi |
| `localversion` | `string` | `""` | Suffix `CONFIG_LOCALVERSION` (default `-gki-custom`) |
| `clang_url` | `string` | `""` | URL toolchain Clang kustom (`.tar.gz`, `.tar.xz`, `.tar.zst`, atau `.git`) |
| `resource_class` | `enum` | `large` | Resource container Docker CircleCI (`large`, `medium+`, `medium`) |
| `upload_raw_images` | `boolean` | `false` | Ikut simpan `Image`/`Image.gz`/`Image.lz4` mentah di Artifacts (default: hanya ZIP AnyKernel3 + file pendukung) |
| `telegram_test` | `boolean` | `false` | Hanya kirim pesan tes Telegram tanpa build |

### Konfigurasi Tambahan (`config.env` & Opsional)

- `EXTRA_CONFIGS`: Menambahkan atau menonaktifkan Kconfig secara cepat, misalnya:
  ```bash
  EXTRA_CONFIGS="CONFIG_KPROBES=y CONFIG_OVERLAY_FS=y CONFIG_DEBUG_INFO_BTF=n"
  ```
- **Custom Patches (`patches/*.patch`)**: Letakkan file `.patch` di folder `patches/` untuk diterapkan otomatis sebelum `make defconfig`.
- **Config Fragments (`config_fragments/*.config`)**: Letakkan file `.config` di folder `config_fragments/` untuk digabungkan via `scripts/kconfig/merge_config.sh`.

---

## Mengunduh Hasil Compile (Artifacts)

Setelah job CircleCI selesai, buka halaman job tersebut lalu klik tab **Artifacts** → **`gki-5.10-artifacts`**. File yang tersedia meliputi:

- `KernelGKI-5.10-...zip` — Flashable AnyKernel3 ZIP (jika `package_anykernel3=true`)
- `Image`, `Image.lz4`, `Image.gz` — Binary kernel image GKI 5.10
- `.config` — Konfigurasi Kconfig final yang terkompilasi
- `System.map`, `Module.symvers` — Simbol kernel & ABI
- `SHA256SUMS.txt` — Checksum SHA-256 untuk verifikasi file
- `ccache-stats.txt` — Statistik hit/miss `ccache` pada run tersebut
- `build-info.txt` & `build.log` — Ringkasan informasi build dan log kompilasi lengkap

---

## Build Lokal (Ubuntu 22.04 / 24.04)

Anda juga dapat menjalankan workflow yang sama langsung di mesin Linux lokal:

```bash
chmod +x scripts/*.sh

# 1. Install dependencies (cukup sekali)
./scripts/setup_env.sh

# 2. Siapkan toolchain AOSP Clang GKI 5.10
./scripts/setup_toolchain.sh

# 3. Inisialisasi ccache
./scripts/setup_ccache.sh init

# 4. Compile kernel GKI 5.10 (bisa override variabel lewat env)
KERNEL_BRANCH=android12-5.10 LTO_MODE=thin ./scripts/build_gki_5.10.sh

# 5. Bungkus ke AnyKernel3 ZIP & simpan statistik ccache
./scripts/package_anykernel.sh
./scripts/setup_ccache.sh checkpoint
```

---

## Troubleshooting

- **Build gagal karena Out of Memory (OOM / Killed)**:
  - Pastikan `lto_mode` diset ke `thin` atau `none`, serta gunakan `resource_class: large` (8 GB RAM). Hindari `lto_mode: full` di container 4–8 GB RAM.
- **Job berhenti di menit ke-45 dengan status `CHECKPOINT`**:
  - Ini normal jika `BUILD_TIME_LIMIT=45m` tercapai pada build awal (cold cache). Progres `.o` sudah tersimpan ke CircleCI `ccache`. Cukup jalankan ulang **Trigger Pipeline** dan build akan lanjut dari `ccache` hingga tuntas.
- **Ingin build ulang benar-benar bersih tanpa sisa cache**:
  - Set `clear_ccache: true` saat menjalankan **Trigger Pipeline** di CircleCI.
- **File `.zip` tidak terkirim ke Telegram**:
  - Telegram Bot API membatasi upload bot maksimal `50 MB`. Jika ukuran `.zip` melebihi `50 MB`, pesan notifikasi tetap dikirim dan file `.zip` dapat diunduh dari tab **Artifacts** di CircleCI.