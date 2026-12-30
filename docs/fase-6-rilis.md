# Fase 6: keputusan rilis Web dan Local

**Tunda penggantian desktop.** Uji paket Linux dan latihan pemulihan bukan satu siklus rilis bagi pengguna. Belum ada publikasi, penggantian instalasi pengguna, atau penghapusan SwiftCrossUI. Laporan ini mencatat hasil awal, termasuk kegagalan yang memicu perbaikan. Lihat [fase 6.1](fase-6-1-local.md) untuk hasil pengujian ulang dengan server, geometri dan acuan gambar yang sudah diperbaiki.

## Artefak uji, 30 Desember 2026

Mesin uji menjalankan Ubuntu 26.04.1 x86_64, Swift 6.4.4, Emscripten 7.0.5, Node.js 24.11.0, npm 11.17.0, Vite 8.4.6, dan Playwright 1.66.1. Acuan sumber: `583cead` dengan perubahan kerja fase 6. Arsip bukti di mesin uji: `~/.pangrupa-sup/phase6/release/`. Direktori `final/` menyimpan salinan sumber (`snapshot/`, `source.sha256`), keluaran produksi, hasil ekstraksi dan `SHA256SUMS`. Hash berikut mengidentifikasi berkas yang diuji, bukan syarat agar penautan ulang menghasilkan biner identik.

| Artefak | Bukti |
| --- | --- |
| Web (A) | 14 berkas di `final/web/`. Build ulang di direktori kosong setelah `npm ci` menghasilkan berkas identik. `SHA256SUMS` memuat hash masing-masing berkas Web beserta paket dan biner Local. SHA-256 daftar itu: `9680277f3b5662fb86ffbf418b966a8fa69deff64de53358c06737d371fa9c0c`. |
| Local (B) | `Pangrupa-Local-trial-linux-x86_64.tar.gz`: `7d2e7a351abd643defe34597a2cdb50b4672e98f99c475b0741c673e21265842`. Biner `local/bin/pangrupa`: `4f13408d6399393f81f70d3d22b30d5988fe2d788ce115444dee2250cfd3afcd`. |
| Desktop lama | `Pangrupa-0.1.0-linux-x86_64.tar.gz`: `9545d1c344e87b5a1d8378894cb2dda622c91b4a5fab16655491848902bcb69e`. Ekstraksi terpisah di `legacy/`. |

Penguji memasang pintasan Local di `HOME` sementara yang terpisah dan memeriksa `Exec` serta `Icon`. Biner juga berjalan sendiri di `final/solo` tanpa `--assets`, Node, direktori UI, atau bundel sumber daya SwiftPM. Swift tertaut statis. `readelf` menunjukkan `RUNPATH=$ORIGIN` tanpa direktori pembuat paket. Biner masih memakai pemuat ELF, glibc, libm, libcurl, libstdc++ dan libgcc sistem. Ini bukan bukti kompatibilitas semua distribusi Linux.

## Hasil

| Pemeriksaan | Hasil |
| --- | --- |
| `swift test` | 1.026 kasus dalam tujuh ringkasan XCTest: 1.021 lulus, empat gagal, satu dilewati. `ACPLiveTests` memerlukan izin akun. Lihat `swift-test.log`. |
| Kontrak dan kualitas kode Web | `ServerTests.testSharedFixtureAndInterpreterMessage` dan `WebTurnContractTests` lulus. Swift dan TypeScript membaca contoh di `Contracts/v1.json` dan `Contracts/turn`. Vitest lulus 77/77 dalam 13 berkas. TypeScript, ESLint dan Prettier lulus. |
| Swift WASM dibandingkan dengan CLI paket | Chrome 158.0.8127.107, Firefox 162.0.1 dan WebKit 27.2 lulus. Balok: 12 segitiga, 6.000 mm³. Adaptor lensa: 15.192 segitiga, 49.361,864 mm³. Pesan skrip salah dan ekspor balok STL, 3MF, STEP serta GLB juga cocok. Belum ada pemeriksaan di aplikasi CAD lain. |
| Web lintas peramban | Firefox dan WebKit masing-masing lulus 14/14 untuk `web-ai`, `web-turn` dan `web-cad`. WebKit memakai instalasi Playwright lokal dengan pustaka pendukung, bukan Safari. |
| Chrome, kedua mode | 133 lulus, tiga skenario GPU dilewati dan dua gagal. Penghentian server setelah uji `motion` melampaui 45 detik. Langkah **Error details** di `phase6-visual` Local memakai pencari elemen yang salah. Setelah koreksi, uji tampilan lulus terpisah. Lihat `final/suite.log`. Uji navigasi lulus setelah aplikasi simulasi memakai plugin lisensi yang sama seperti build produksi. |
| [Tampilan](fase-6-visual.md) dan [renderer](fase-6-renderer.md) | Empat uji tampilan dan lisensi lulus di jendela Chrome. Peninjauan mencakup 41 gambar Web dan 42 gambar Local di luar lisensi. Tujuh skenario GPU lulus pada paket ini. Pengukuran kamera, latensi, dan pengulangan terpisah ada di laporan renderer. |
| CLI dan server | `check-models.mjs` lulus dengan HTTP lokal dan agen ACP tiruan. `check-local.mjs` gagal: setelah respons **Quit** yang sah, proses belum keluar dalam 10 detik saat tab masih terbuka. Lihat `final/check-local.log`. |

Tiga kegagalan `PaletteShareTests` menyangkut proporsi warna pada gambar acuan desktop lama (terang, gelap, dan kosong). Gambar tersebut tidak menguji React. `BuiltinTests.testThreadUnionedWithShankIsWatertight` gagal pada `mesh.isWatertight` dan kembali gagal dalam lima percobaan terpisah. [Fase 0](fase-0-arsitektur.md#bukti-acuan-linux-29-desember-2026) sudah mencatat kegagalan yang sama. Pada tahap ini belum ada perubahan ambang pengujian atau geometri.

## Latihan pemulihan Linux

[Penguji pemulihan](../Packaging/linux/check-rollback.mjs) lulus pada dua paket hasil ekstraksi (`final/check-rollback.log`). Penguji memakai CLI desktop lama, bukan jendela GTK. Kunci tiruan, direktori pribadi, D-Bus, GNOME Keyring dan Secret Service terpisah dari sesi pengguna. Tidak ada penyedia AI nyata, akun ACP, pengaturan pengguna atau data produksi yang dipakai.

1. CLI lama membuat satu proyek luring berisi dua pesan. Simpan direktori data lengkap tanpa pengaturan dan buat salinan untuk impor. Untuk data sungguhan, hentikan semua penulis sebelum menyalin. Jangan pernah mengarahkan kedua aplikasi ke jurnal yang sama.
2. Jalankan Local dengan `serve --import SALINAN`. Setiap impor memberi proyek ID baru. Jangan mengulangi impor ke tujuan yang sama. Uji memastikan judul, skrip, peran dan teks kedua pesan tetap sama. Pemakaian ulang kode masuk menghasilkan HTTP 403.
3. Tolak migrasi kunci tiruan dan pastikan pengaturan tidak berubah. Setelah pengguna menyetujui migrasi, CLI membaca kunci dari penyimpanan aman dan JSON tidak lagi memuat kunci. Lanjutkan sesi melalui CLI hingga menjadi empat pesan. Server keluar setelah permintaan **Quit** yang sah tanpa tab peramban.
4. Sebelum kembali ke desktop, simpan hasil kerja baru secara terpisah. Gunakan ekspor portabel bila tersedia. Salinan lama **tidak** memuat dua pesan tambahan atau proyek baru. Tidak ada konversi balik dari jurnal Local. Foto atau berkas STL masukan yang tidak tersimpan dalam jurnal lama juga tidak dapat dipulihkan darinya.
5. Pulihkan salinan baru dari direktori awal. CLI lama membaca ID sesi, kedua pesan dan berkas PGS, STL, STEP serta GLB yang identik dengan salinan awal. Jangan salin kembali `settings.json` lama. Berikan kunci hanya untuk proses yang memerlukannya, misalnya lewat `PANGRUPA_API_KEY` dari pengelola rahasia. `doctor` mengenali sumber itu hanya selama proses uji. Pemindaian JSON dan JSONL tidak menemukan kunci tiruan.

## Mengulang pemeriksaan

Gunakan direktori baru dan paket desktop tepercaya. Perintah berikut menguji sumber saat dijalankan. Untuk mengulang fase 6 persis, gunakan salinan sumber fase 6 beserta paket yang cocok. Siapkan SDK Swift Wasm, Emscripten, Chrome, peramban Playwright, `dbus-daemon`, `gnome-keyring-daemon` dan `secret-tool`. Jalankan tiap tahap secara terpisah agar kegagalan terekam.

```sh
run=$(mktemp -d "$HOME/.cache/pangrupa-rilis.XXXXXX")
export TMPDIR="$run/tmp" PANGRUPA_TEST_DIR="$run/data" PANGRUPA_WEB_DIST="$run/web"
mkdir -p "$TMPDIR" "$PANGRUPA_TEST_DIR"
(cd Web && npm ci && npm run build:web -- --outDir "$PANGRUPA_WEB_DIST")
PANGRUPA_REUSE_NODE_MODULES=1 sh Packaging/build-local.sh release
tar -xzf "Packaging/out/Pangrupa-Local-trial-linux-$(uname -m).tar.gz" -C "$run"
export PANGRUPA_TEST_BINARY="$run/local/bin/pangrupa" PANGRUPA_BROWSER=chrome
swift test
(cd Web && npm test && npm run check)
(cd Web && npx playwright test --output="$run/results")
for b in chrome firefox webkit; do (cd Web && PANGRUPA_BROWSER=$b npm run test:wasm); done
for b in firefox webkit; do
  (cd Web && env -u PANGRUPA_BROWSER npx playwright test --browser="$b" --workers=1 --output="$run/$b" \
    tests/web-ai.spec.ts tests/web-turn.spec.ts tests/web-cad.spec.ts)
done
node Packaging/check-local.mjs "$PANGRUPA_TEST_BINARY"
node Packaging/check-models.mjs "$PANGRUPA_TEST_BINARY"
node Packaging/linux/check-rollback.mjs "$run/local" "$DESKTOP_DIR"
```

Tetapkan `DESKTOP_DIR` ke direktori hasil ekstraksi desktop sebelum latihan. Hentikan peralihan jika ada data hilang, kebocoran kunci, regresi CAD, atau hambatan alur utama.
