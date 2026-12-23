# Konteks Proyek: Mizuno-Oplus-Kernel

Ringkasan untuk melanjutkan pekerjaan di sesi baru. Kondisi per 20 Desember 2026.

## Perangkat & ROM

- **HP:** Advan X1, SoC MediaTek (MT6789 / Helio G99-class), kernel **Android GKI 5.10** (`android12-5.10`, KMI generation 9)
- **ROM:** port ColorOS 17 (Android 17), SELinux **enforcing**
- **Root:** KernelSU **official** built-in (manager `me.weishu.kernelsu`), sebelumnya KernelSU-Next
- **Kernel acuan yang terbukti boot:** InverseCrown `5.10.275-InverseCrown-MillenniumTeam-android12-9-VANILLA` (AnyKernel3, `Image` tanpa kompresi, `split_boot` + `flash_boot`/`write_boot`)

## Repository

| Repo | Fungsi | Branch utama |
|---|---|---|
| `ardia-kun/kernel_android12-5.10` | Source kernel (fork dari `ValentineSCLAIR/kernel_android12-5.10`) | `crown-main` |
| `ardia-kun/KernelGKI-Compiler` | CI build (GitHub Actions + CircleCI), packaging AnyKernel3, Telegram, rilis | `main` |
| `ardia-kun/GKI-Kernel` | Kernel lama (`aetherium`), **tidak dipakai lagi** (bootloop di perangkat ini) | `aetherium` |

- Branch `crown-sultan` di repo kernel sudah di-merge ke `crown-main` (boleh dihapus).
- User lebih suka **push langsung** ke branch utama, tanpa PR.

## Isi kernel (`crown-main`)

Versi: **5.10.276-Mizuno-Oplus-Kernel-android12-9**

Bawaan `crown-main` (dari ValentineSCLAIR / InverseCrown):
- Driver OPLUS (theia, healthinfo, jank_info, devinfo, afs_config, horae_temp, charger_compat); `sched_assist` **sengaja dimatikan** oleh developer upstream
- Hybridswap, ZSTDN (`zstdn_o` jadi kompresor zram), Nandswap + hook swap di `mm/`
- `uname` override untuk GMS

Tambahan dari kita:
- **Compat OPLUS** (`drivers/oplus/{common,touchpanel,display,chg,project,sched}.c`, `CONFIG_OPLUS_COMPAT`): `/proc/touchpanel`, `/sys/kernel/oplus_display`, `/sys/class/oplus_chg/{battery,usb}` (data baterai asli dari power supply `battery`)
- **Label SELinux dari kernel**: file `oplus_chg` diberi `u:object_r:sysfs_batteryinfo:s0` via `kernfs_xattr_set` (`CONFIG_OPLUS_COMPAT_CHG_SECLABEL`), supaya HAL `vendor_advan_oplus_charger` bisa baca saat enforcing
- **Commit Sultan** (kerneltoast gs201, author tetap Sultan): `TTWU_QUEUE` off, migration cost 0, `CACHE_HOT_BUDDY` off, ttwu tanpa acquire barrier ekstra, hapus throughput-optimization di load balance, **PELT 16 ms** (via `sched_pelt_multiplier` default 2)
- **`-O3`** (`CONFIG_CC_OPTIMIZE_FOR_PERFORMANCE_O3`)
- **Fix erofs** dari kernel Melt (Pzqqt): `GFP_NOIO` di jalur `bio_endio`
- `DEBUG_INFO` dan `UBSAN` dimatikan (CRC simbol dicek sama, KMI aman)
- **Merge `android12-5.10-lts`** dari AOSP (5.10.275 → 5.10.276)
- **Wakelock blocker** kompatibel Boeffla (`drivers/base/power/wl_blocker.c`): `/sys/class/misc/boeffla_wakelock_blocker/wakelock_blocker`; default blokir `WLAN timeout;WLAN Timer` (`CONFIG_PM_WAKELOCK_BLOCKER_DEFAULT`)

Yang **sengaja tidak** diambil: CASS & SBalance (Sultan) karena bentrok dengan scheduler MediaTek, BBRv2 (ubah struct TCP/KMI), rewrite ashmem, menyalakan `sched_assist`.

## Compiler (`KernelGKI-Compiler`)

- Profil default `mizuno-oplus` (`config.env` + `sources/mizuno-oplus.env`): repo fork, branch `crown-main`, `KERNEL_NAME=Mizuno-Oplus-Kernel`, `LOCALVERSION=-Mizuno-Oplus-Kernel-android12-9`, LTO thin
- `ENABLE_KSU` default di `config.env` masih `next`; build manual biasanya dijalankan dengan input `enable_ksu=official`. **Auto-release memakai `official`.**
- Clang 12.0.5 (r416183b), sama dengan toolchain kernel acuan
- **AnyKernel3:** `anykernel.sh` ditulis ulang khusus GKI (`BLOCK=boot`, `IS_SLOT_DEVICE=auto`, cek kernel 5.10, `split_boot` → `write_boot`/`flash_boot`), folder sampel `ramdisk/patch/modules` dibuang, isi **`Image` tanpa kompresi** (`ANYKERNEL3_KERNEL_IMAGE`). Ini perbaikan utama penyebab bootloop awal (dulu `Image.lz4` + template omap).
- Artifacts tidak lagi menyimpan `Image*` mentah bila ZIP ada (`upload_raw_images` untuk menyimpan)
- Nama ganda `LOCALVERSION` sudah diperbaiki (`LOCALVERSION=` di argumen make)
- **Telegram:** secret `TG_BOT_TOKEN`, `TG_CHAT_ID` (opsional `TG_TOPIC_ID`) sudah diset dan berfungsi; notifikasi start / hasil / rilis, masing-masing dengan commit terakhir source kernel dan deskripsinya; workflow **Test Telegram Notification**
- **Auto Build & Release** (`.github/workflows/auto-release.yml`): jalan saat ada commit baru di `crown-main` lewat `trigger-build.yml` di repo kernel (secret `COMPILER_TOKEN`), atau manual dengan opsi `force`; tidak ada jadwal berkala, build commit baru, terbitkan GitHub Release berisi ZIP + `SHA256SUMS.txt` + changelog. Rilis terakhir: `20261219-1707-15764f3c7`.

## Modul KernelSU pendukung

- **Mizuno-Wakelock-Blocker.zip**: simpan daftar di `/data/adb/wl_blocker.conf` (satu nama per baris atau dipisah `;`, komentar `#`), diterapkan tiap boot; tombol Action untuk menerapkan langsung
- **Mizuno-OPLUS-Charger-SEPolicy.zip**: tidak diperlukan lagi (label SELinux sudah ditangani kernel)

## Data perangkat penting

- Wakelock terberat (total_time_ms): `cmdq_0_pm_lock` (layar, biarkan), `WLAN timeout` (diblok), `MT662x` & `bt_drv` (Bluetooth, ±63 menit, opsional diblok bila BT jarang dipakai), `ttyC0`/`ccmni_md1`/`ccci_*` (modem, jangan diblok)
- Error berulang dari **modul vendor** (bukan kernel GKI): i2c `addr 0x6a` ACK error & `scNx-STANDALONE` (driver charger mencari chip yang tidak ada), `clk_core_unprepare` WARNING (`pwm_mtk_disp`), `cw-bat psy get property failed`
- Policy SELinux perangkat pernah dianalisis dari `/sys/fs/selinux/policy` (perlu libsepol tanpa validasi ketat + skip polcap tak dikenal)

## Cara kerja & verifikasi

- Compile-test lokal: `ARCH=arm64 LLVM=1 LLVM_IAS=1 CROSS_COMPILE=aarch64-linux-gnu-`, `make O=<out> gki_defconfig` lalu build objek yang diubah
- Cek KMI: bandingkan `__crc_*` (llvm-nm) objek inti (`kernel/fork.o`, `kernel/sched/core.o`, `mm/swapfile.o`) sebelum/sesudah
- Setelah flash, cek di HP:
  ```
  su -c 'uname -r; cat /proc/sys/kernel/sched_pelt_multiplier; ls -Z /sys/class/oplus_chg/battery/chip_soc; cat /sys/class/misc/boeffla_wakelock_blocker/wakelock_blocker; cat /sys/block/zram0/comp_algorithm'
  ```
  Harapan: `5.10.276-Mizuno-Oplus-Kernel-android12-9`, `2`, `sysfs_batteryinfo`, `WLAN timeout;WLAN Timer`, `[zstdn_o]`
- Ambil log bootloop: `su -c 'cat /sys/fs/pstore/*'` segera setelah boot kembali dengan kernel lama

## Pekerjaan berikutnya (belum dikerjakan)

- Bug scroll tidak mau *fling* di port ColorOS: butuh `logcat` saat bug terjadi (kemungkinan di framework ROM)
- SUSFS untuk menyembunyikan root (perlu patch untuk KernelSU official)
- Jadikan `official` sebagai default `ENABLE_KSU` di profil/compiler dan kunci ke tag rilis
- Hapus branch tidak terpakai: `crown-sultan`, `GKI-Kernel/test-no-oplus`
- Opsional: LTO full, sinkronisasi rutin dengan upstream ValentineSCLAIR (tombol *Sync fork*)
