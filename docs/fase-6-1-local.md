# Fase 6.1: pengujian paket Local lintas platform

**Status: Linux x86_64 diuji. macOS dan Windows belum terbukti.** Perubahan ini menyiapkan paket uji, bukan rilis kepada pengguna. [Keputusan fase 6](fase-6-rilis.md) tetap berlaku. Tidak ada penggantian desktop atau perubahan instalasi pengguna.

## Ruang lingkup

[Manifest SwiftPM](../Package.swift) tetap menyediakan produk desktop secara bawaan. Skrip paket mengaktifkan `PANGRUPA_LOCAL_ONLY=1` untuk meniadakan SwiftCrossUI, backend desktop, `COpenGL` dan uji UI lama dari graf Local. SwiftPM dengan `--disable-automatic-resolution` tetap mengambil seluruh isi `Package.resolved`, termasuk dependensi yang tidak terpakai. Karena itu [penyiap paket](../Packaging/local-package.mjs) menyalin manifest ke `.build/local-package`, menautkan direktori sumber dan memilih 26 dependensi Local dari versi terkunci di akar repositori. Pengemasan tidak menulis ulang berkas kunci desktop. Saat mengubah dependensi, cocokkan daftar itu dengan `PANGRUPA_LOCAL_ONLY=1 swift package show-dependencies --format json`.

Skrip membangun React sebelum plugin Swift menanam berkas, termasuk nama bagian JavaScript yang berubah sesuai isinya. Pemisah direktori Windows dinormalisasi menjadi `/` untuk kunci aset. Berkas di luar akar setelah resolusi tautan ditolak. Instalasi Local tidak memerlukan Node, `Web/dist`, atau bundel sumber daya SwiftPM.

`Hummingbird.Application` memakai penanganan lingkungan yang tidak tersedia di Windows. [Kanal baru](../Sources/PangrupaServer/LocalChannel.swift) menggunakan HummingbirdCore, NIO dan WSCore di semua sistem. Satu implementasi memeriksa origin, sesi, jalur WebSocket, dan proses penutupan koneksi. Versi WSCore 1.6.2 dikunci karena kanal menggunakan SPI. Periksa ulang protokol dan penutupan koneksi setiap kali menaikkan versi. Lihat [API Local](api-local.md) untuk perilaku CLI, penyimpanan dan peluncuran.

## Paket dan syarat mesin

Gunakan Swift 6.4.4, kompiler C++17, Node 24 dan npm. Semua perintah berawal di akar repositori. Gunakan paket uji dari sumber tepercaya dan direktori kosong terpisah. Jangan meletakkan alias CLI uji di depan instalasi desktop dalam `PATH`.

| Sistem | Pembuatan dan penggunaan | Batas bukti |
| --- | --- | --- |
| Linux | `sh Packaging/build-local.sh release`. Ekstrak `Packaging/out/Pangrupa-Local-trial-linux-<arsitektur>.tar.gz`. Jalankan `local/bin/pangrupa`. `local/install-local.sh` membuat pintasan per pengguna di direktori aplikasi XDG. | Swift tertaut statis, tetapi libcurl, glibc dan pustaka sistem lain tetap diperlukan. `readelf` memeriksa dependensi saat membuat paket. Ikon panel Linux memerlukan GTK 3 dan dukungan AppIndicator atau XEmbed (X11). |
| macOS 14+ | Perintah yang sama di Mac menghasilkan `Pangrupa-Local-trial-macos-<arsitektur>.zip`. Ekstrak `Pangrupa.app`. Jalankan `Contents/MacOS/pangrupa` untuk CLI. [Skrip paket](../Packaging/macos/package-local.sh) memakai `iconutil`, `plutil`, `codesign` dan `ditto`. | Tanda tangan ad hoc untuk uji lokal, tanpa Developer ID atau notarisasi. Belum ada build atau uji di Mac. Target minimum 14.0 bukan bukti bahwa paket berjalan di 14.0. |
| Windows x64 | Jalankan `pwsh -File Packaging/windows/build-local.ps1` di Windows dengan PowerShell 7 dan alat C++ Visual Studio. Ekstrak `Pangrupa-Local-trial-windows-x64.zip` ke NTFS. `local/install-local.ps1` membuat pintasan Start dan tautan keras `pangrupa-cli.exe` ke `pangrupa.exe`. | [Skrip paket](../Packaging/windows/build-local.ps1) tidak mengemas DLL. Sistem memerlukan runtime Swift yang cocok di `PATH`. Belum ada build, penandatanganan, atau uji Windows. |

## Pemeriksaan native

[Alur CI](../.github/workflows/local.yml) menargetkan Ubuntu 24.04, macOS 15 dan Windows Server 2025. Alur ini belum dijalankan di layanan CI. Tidak ada langkah publikasi. Setiap mesin mengekstrak paket ke lokasi baru, lalu menjalankan [uji CLI dan peramban](../Packaging/check-local.mjs) terhadap biner di sana, bukan server pengembangan. Uji membuka Chromium, memakai proyek luring dari CLI, menyimpan proyek dari React, memeriksa raster, melanjutkan sesi lewat CLI dan menolak penyimpanan kedaluwarsa. Pemeriksaan akses lintas profil peramban, CSRF, origin dan [WebSocket](../Packaging/check-local-websocket.mjs) mendahului **Quit**. Server harus keluar dengan status 0 dalam 10 detik meski tab tetap terbuka, ada koneksi TCP menganggur dan klien WebSocket tidak membalas penutupan. Port harus tertutup.

Ulangi setelah membuat paket dan memasang Chromium Playwright. Tentukan `PANGRUPA_TEST_BINARY` sebagai jalur absolut biner hasil ekstraksi yang memiliki alias CLI. Di Windows, siapkan direktori uji pribadi sesuai langkah CI.

```sh
node Packaging/check-local.mjs "$PANGRUPA_TEST_BINARY"
PANGRUPA_LOCAL_ONLY=1 swift test --package-path .build/local-package --disable-automatic-resolution
```

`WindowsStorageTests` hanya aktif di Windows. Periksa izin, akses kredensial, tautan dan kunci antarproses di mesin tersebut. Hasil pengujian Linux tidak menggantikan uji Windows. Demikian juga, uji tanpa antarmuka desktop tidak membuktikan menu tray, klik pintasan berulang, pembukaan peramban bawaan, Keychain macOS, atau ketersediaan Secret Service pada mesin pengguna. Lakukan pemeriksaan manual di setiap desktop sebelum menyetujui peralihan.

## Hasil sebelum koreksi CAD dan gambar acuan desktop

Mesin dan alat sama seperti pada [fase 6](fase-6-rilis.md). Bukti pembanding di `~/.pangrupa-sup/phase6/release/native-final/`:

- Paket `Pangrupa-Local-trial-linux-x86_64.tar.gz` memiliki SHA-256 `aa0602875fa19df88c8fa371a13adc4cb985e5c13800edabbce747d4263697f1`. Biner `pangrupa` berukuran 131.633.896 bita, SHA-256 `167f15879e682dabdda898b072f5c59046f7f9be33fcc217f7cccc61cf38f55c`. Arsip memakai UID dan GID 0, izin `0755` untuk biner dan pemasang serta `0644` untuk ikon. Pemasangan pintasan di direktori pribadi terpisah dan `desktop-file-validate` lulus.
- Daftar `-l` dari enam pelaksana XCTest Local memuat 769 nama uji yang persis sama dengan daftar desktop selain 258 uji `PangrupaUITests` (`inventory/`). Tidak ada uji non-UI yang hilang. `swift test` pada graf lengkap mencatat 1.022 lulus, empat gagal dan satu dilewati. Keempat kegagalan sama dengan fase 6. Enam uji `ServerTests.testLocal` lulus di graf Local.
- `check-local.mjs` lulus tiga kali berturut-turut (`strict-1.log` hingga `strict-3.log`). Setelah memuat ulang, penguji hanya menerima permintaan raster yang dimulai dan selesai dengan sukses di dokumen utama yang baru. Penguji juga memeriksa bahwa piksel tengah kanvas sudah opak. Respons dari dokumen lama tidak cukup. Uji model, pemulihan desktop serta empat uji GPU Local lulus. Server keluar dalam 3,020 detik pada pengukuran terpisah saat klien tidak membalas penutupan.
- Chrome tanpa jendela menguji Web dari `final/web/` dan biner Local dari `native-final/solo/`. Hasil: 135 lulus, tiga dilewati, tidak ada yang gagal (`suite.log`). Ketiga kasus yang dilewati memerlukan WebGPU di perangkat keras. Lihat [laporan renderer](fase-6-renderer.md) untuk pengujian di jendela nyata.
- `actionlint` 1.7.10 lulus untuk alur CI. Pengurai PowerShell memeriksa sintaks kedua skrip dan langkah Windows. Di Linux, `pangrupa-bundle` menghasilkan sepuluh ikon PNG sesuai ukuran dan plist dengan target macOS 14.0. Pemeriksaan ini tidak menjalankan skrip macOS atau Windows.

## Pengujian ulang setelah koreksi, 30 Desember 2026

Bukti terpisah di `~/.pangrupa-sup/phase6/release/after-fixes/`. Salinan sumber dan daftar hash ada di `snapshot/` dan `source.sha256`. Pemeriksaan `sha256sum -c SHA256SUMS` lulus untuk 14 berkas Web, arsip Local, biner hasil ekstraksi dan salinan biner yang dijalankan sendiri. Instalasi pintasan di direktori terpisah dan `desktop-file-validate` juga lulus.

| Berkas | SHA-256 |
| --- | --- |
| `SHA256SUMS` | `913b632f0b94a48002429f8ac10762c5f7fe38a3866bf911f38c53b8be27c123` |
| `web/assets/pangrupa-CmO6ppP0.wasm` | `0afdef6a89e5108ae4bd240ed427f856948e1c37932b4b30906894e73f7976d4` |
| `Pangrupa-Local-trial-linux-x86_64.tar.gz` | `2b18ea5032a6db2085f6a4dc5cd160917508145beb098ac75f2942f611c59d25` |
| `local/bin/pangrupa` dan `solo/pangrupa` | `2316dbd0b6ad48bb0609f6577b2643c03796818f1c48b2269e3f3701b1d83666` |

- `swift test` lengkap: 1.028 lulus, satu dilewati, tidak ada kegagalan (`desktop.log`). Graf Local: 770 lulus, satu dilewati, tidak ada kegagalan (`local-test.log`). Keduanya melewati `ACPLiveTests` yang memerlukan izin akun. Enam daftar Local memuat 771 nama uji yang sama persis dengan daftar non-UI graf lengkap, termasuk dua uji ulir baru (`inventory/`).
- Keempat uji yang semula gagal kini lulus. `BuiltinTests.testThreadUnionedWithShankIsWatertight` tetap mensyaratkan sambungan kedap. [Uji palet desktop](../Tests/PangrupaUITests/PaletteFixtures/README.md) memisahkan dua generasi tampilan. Ambang semula berlaku pada 17 gambar tata letak lama. Uji juga membaca 17 gambar desain kaca, memeriksa kontras dan polaritas judul serta melaporkan proporsi warna. Ada 34 baris `PALETTE` di `desktop.log`.
- [Uji kesetaraan CAD](../Web/tests/wasm-parity.mjs) lulus di Chrome, Firefox dan WebKit (`wasm-*.log`). Selain balok dan adaptor lensa, penguji kini membandingkan gabungan ulir dan batang silinder. Sebelum koreksi, hasil Local tidak kedap. Setelah koreksi, Web dan Local menghasilkan satu komponen kedap dengan 2.116 segitiga dan volume 605,859 mm³. Tidak ada kontak datar dengan alas pada kedua versi (`bolt.json`). Uji ini tidak membuktikan kesiapan cetak.
- Vitest lulus 77/77. TypeScript, ESLint dan Prettier lulus (`web-check.log`).
- Firefox dan WebKit masing-masing lulus 14/14 untuk `web-ai`, `web-turn` dan `web-cad` pada Web hasil build baru (`firefox.log`, `webkit.log`).
- Chrome tanpa jendela menjalankan seluruh rangkaian pada `after-fixes/web/` dan `after-fixes/solo/pangrupa`. Hasil: 135 lulus, tiga dilewati, tidak ada kegagalan (`suite.log`, 4,6 menit). Dua uji orbit dan zoom di Web dan Local serta satu uji kehilangan perangkat memerlukan WebGPU di perangkat keras. Lihat [laporan renderer](fase-6-renderer.md) untuk hasil pengujian terpisah.
- CLI, React, penghentian dengan koneksi tertahan, dan pemilihan model melalui penyedia simulasi lulus (`local.log`, `models.log`). [Latihan pemulihan Linux](fase-6-rilis.md#latihan-pemulihan-linux) dengan paket desktop lama yang sama kembali lulus (`rollback.log`). Riwayat dan berkas model pulih dari salinan awal. Kunci uji tidak muncul di JSON atau JSONL.

### Menjalankan hasil uji di Linux

- **Web (A):** dari akar repositori, jalankan `(cd Web && npx vite preview --mode web --host 127.0.0.1)`. Buka alamat yang tercetak di profil peramban baru agar cache lama tidak ikut terpakai. Seluruh 14 berkas `Web/dist/web/` identik dengan `after-fixes/web/`. Respons HTTP untuk `index.html`, `sw.js` dan `pangrupa-CmO6ppP0.wasm` juga cocok.
- **Local (B):** jalankan `Packaging/out/local/bin/pangrupa` dengan [direktori data uji terpisah](api-local.md#menjalankan-server-untuk-pengujian). Jangan tambahkan `--assets`. Biner dan arsip di `Packaging/out/` identik dengan hasil uji. Sepuluh berkas `Web/dist/local/` cocok dengan daftar dan isi yang ditanam di biner. Jangan gunakan direktori itu sebagai server Web mandiri.

`after-fixes/dist.sha256` memuat hash 24 berkas tersebut dengan jalur relatif terhadap `Web/dist/`. Direktori hasil build tidak masuk Git. Di mesin lain, buat ulang kedua mode sesuai [petunjuk pengujian](fase-6-rilis.md#mengulang-pemeriksaan). Jika memakai direktori Web eksternal seperti pada petunjuk itu, tambahkan `--outDir "$PANGRUPA_WEB_DIST"` pada perintah `vite preview`.

**Keputusan: lanjutkan pengujian terbatas, tunda penggantian desktop.** Hasil Linux tidak membuktikan kesiapan dua sistem lain atau menggantikan satu siklus rilis uji. Belum ada uji penyedia berbayar dengan kredensial pengguna, publikasi, atau perubahan instalasi pengguna.
