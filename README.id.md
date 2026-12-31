# Pangrupa

[English](README.md) | Bahasa Indonesia

Buat model 3D parametrik di peramban dengan menulis permintaan atau menyunting skrip `.pgs`. Periksa dimensi, volume, dan kelayakan cetak, lalu ekspor ke **STL, 3MF, STEP, atau GLB**. Anda bisa membuat dan mengekspor model tanpa akun AI.

| | Pangrupa Web (A) | Pangrupa Local (B) |
|---|---|---|
| Cara membuka | Kunjungi situs statis melalui HTTPS | Jalankan `pangrupa` untuk membuka ruang kerja di peramban |
| Mesin CAD | Swift dan Manifold melalui WebAssembly di Web Worker | Swift dan Manifold langsung di komputer Anda |
| Proyek | Penyimpanan peramban untuk situs dan profil ini | Berkas lokal yang juga bisa diakses lewat CLI |
| AI opsional | Permintaan langsung ke API sesuai kebijakan peramban | Permintaan melalui server lokal atau agen ACP yang terpasang di komputer |

Kedua mode memakai ruang kerja React yang sama. Untuk menampilkan model, Pangrupa mencoba WebGPU, lalu WebGL2. Jika keduanya tidak tersedia, CPU yang menggambar model. Lihat [panduan ruang kerja](docs/ux.md) dan [cara menggambar model](docs/rendering.md).

## Tangkapan layar

| [Adaptor lensa](examples/lens-adapter.pgs) beserta ukuran · Web | [Nakas](examples/scandi-nightstand.pgs) dalam tema gelap · Local |
|---|---|
| ![Adaptor Canon EF ke Fujifilm X dengan garis ukuran](docs/screenshots/guides.png) | ![Nakas dengan rak terbuka dan kaki meruncing](docs/screenshots/dark.png) |
| **Menu ekspor · Web** | **Ruang kerja baru · Web** |
| ![Adaptor lensa dan pilihan format ekspor](docs/screenshots/model.png) | ![Ruang kerja sebelum membuat model pertama](docs/screenshots/empty.png) |
| **Pengaturan · Web** | **Jendela sempit · Local** |
| ![Pengaturan awal penyedia AI](docs/screenshots/settings.png) | ![Percakapan di samping model nakas](docs/screenshots/narrow.png) |

[Ambil ulang tangkapan layar](docs/ux.md#reproduce-the-gallery-and-interaction-checks) dengan skrip contoh dan jawaban dari penyedia simulasi.

## Model pertama

Pilih **Open editor** di kanvas kosong atau **Edit script** di bilah alat, tempel contoh ini, lalu klik **Build**. Semua ukuran dalam milimeter dengan sumbu Z mengarah ke atas.

```pgs
let width = 64
let plate = Box(width, 36, 14)
let part = plate - Cylinder(10, 40)
dimensions()
```

Ubah `width` dan klik **Build** lagi. Seret model untuk memutar tampilan dan gunakan roda mouse untuk memperbesar atau memperkecilnya. Di **Inspector**, periksa dimensi dan pastikan permukaan tertutup (*watertight*). Garis ukuran hanya muncul di layar. Periksa toleransi dan keamanan desain sebelum membuat benda fisiknya. Pelajari profil, ulir, dan operasi geometri lain di [acuan bahasa skrip](docs/script-language.md) dan [kumpulan contoh](examples/).

Klik **Save** sebelum memilih **Export → Saved project**. Di kedua mode, pilih **Import project** untuk membuka salinan cadangan `.pangrupa.json`. Ekspor skrip secara terpisah jika masih ada perubahan yang belum Anda simpan. Periksa isi percakapan dan referensi dalam cadangan sebelum membagikannya. Peramban bisa menghapus data situs, jadi simpan juga salinan di luar peramban.

## Menjalankan Local

Gunakan paket tepercaya untuk sistem operasi Anda. Di Linux, ekstrak `Pangrupa-Local-<versi>-linux-<arsitektur>.tar.gz` ke direktori baru dan jalankan `local/bin/pangrupa`. Jika perlu pintasan, jalankan `sh local/install-local.sh` dari direktori hasil ekstraksi. Jangan pindahkan folder tersebut setelah membuat pintasan. Skrip ini menolak menimpa pintasan instalasi lain.

Server tetap berjalan saat Anda menutup tab. Jalankan Pangrupa lagi atau pilih **Open** dari ikon di area notifikasi untuk membuka tab baru. Pilih **Quit** di Settings atau di menu ikon untuk menghentikan server. Di Linux, hanya ikon opsional ini yang memakai GTK 3 saat aplikasi berjalan. GNOME Wayland mungkin juga memerlukan AppIndicator. Anda tidak perlu memasang paket pengembangan GTK. Jangan bagikan URL peluncuran.

Lihat [petunjuk pengemasan dan pemasangan](Packaging/README.md) untuk Linux, macOS, dan Windows. Pengujian langsung di macOS dan Windows masih menunggu. Untuk membuat paket dari kode sumber, gunakan Swift 6.4.4, kompiler C++17, Node.js 24, dan npm:

```sh
# Linux / macOS, dari akar repositori
sh Packaging/build-local.sh release
Packaging/out/local/bin/pangrupa
```

Skrip memasang dependensi web sesuai versi di `package-lock.json`, lalu menghasilkan `Web/dist/local` sebelum SwiftPM menyematkannya. Jangan membangun ulang antarmuka selama proses penyematan. Di Windows, jalankan `pwsh -File Packaging/windows/build-local.ps1`. Alat `pangrupa-bundle` membuat aset saat pengemasan dan tidak ikut terpasang.

Untuk membuat pemasang Windows x64, gunakan Inno Setup 6.5 atau versi yang lebih baru. Jalankan `pwsh -File Packaging/windows/build-local.ps1 -Installer`. Buka berkas `Pangrupa-<versi>-windows-x64-Setup.exe` di folder `Packaging/out`, lalu pilih bahasa Indonesia atau Inggris.

Pangrupa hanya terpasang untuk akun Windows Anda. Anda tidak perlu memasang Swift di komputer tujuan. Untuk membaca lisensi, buka **Mulai** → **Pangrupa** → **Lisensi dan atribusi**.

## Menjalankan Web

Di Linux x86_64 dengan perangkat pengembangan yang sama, siapkan SDK WASI dan Emscripten, lalu buat situs statis:

```sh
bash Packaging/setup-wasm.sh
npm --prefix Web ci
npm --prefix Web run build:web
```

Sajikan `Web/dist/web/` melalui HTTPS dengan tipe `application/wasm` untuk berkas `.wasm`. Muat mesin CAD selagi terhubung ke jaringan sebelum menyunting secara luring. Lihat [penerapan, penggunaan luring, dan pemulihan](docs/web-offline.md) untuk cara memperbarui tembolok dan batas penyimpanan.

## AI dan privasi

Di **Settings**, pilih OpenAI Chat Completions, OpenAI Responses, atau Anthropic. Periksa alamat API sebelum memasukkan kunci, lalu pilih model. Secara bawaan, satu model menangani teks dan gambar. Aktifkan **Separate vision model** bila perlu. Jelaskan bentuk yang Anda inginkan, lampirkan gambar jika perlu, lalu periksa skrip hasilnya. Penyedia menerima konteks permintaan dan lampiran. Saat memperbaiki skrip secara otomatis, Pangrupa dapat mengirim kembali skrip yang gagal beserta pesan galatnya.

Secara bawaan, Web menyimpan pengaturan penyedia di memori. Enkripsi dengan kata sandi melindungi pengaturan selama tersimpan, tetapi skrip berbahaya masih bisa membacanya saat kunci terbuka. Jika peramban atau penyedia memblokir akses langsung, gunakan Local. Local dapat menyimpan kunci selama sesi atau memakai penyimpanan kredensial sistem jika tersedia. Hanya Local yang dapat menjalankan agen ACP tepercaya melalui stdio. Pangrupa tidak menyertakan agen, model AI, atau kunci API.

## Baris perintah dan proyek lama

Tambahkan direktori `bin` dari paket ke `PATH` atau gunakan jalur lengkap ke biner. Perintah CLI tidak memulai server. Nama `pangrupa-cli` tetap tersedia sebagai tautan kompatibilitas pada sistem yang mendukungnya. SwiftPM tidak lagi menghasilkan biner CLI terpisah.

```sh
pangrupa run examples/scandi-nightstand.pgs --out build/
pangrupa render examples/lens-adapter.pgs --out preview.png
pangrupa ask "a Scandinavian nightstand" --offline-demo --out build/demo
pangrupa sessions --json
pangrupa doctor
pangrupa --help
```

Gunakan `show` untuk memeriksa sesi, `profile` untuk menganalisis STL, `models` untuk meminta daftar model, dan `settings` untuk mengatur aplikasi. Tanpa `--offline-demo`, perintah `ask` menghubungi penyedia pilihan Anda. Local dan CLI memakai `~/.pangrupa-local/v1` secara bawaan. Untuk ruang kerja terpisah, tetapkan `PANGRUPA_DATA_DIR` pada kedua proses. Lihat [API lokal](docs/api-local.md).

**Proyek dari jurnal lama:** hentikan kedua aplikasi dan cadangkan direktori data lama. Jalankan `pangrupa serve --import /jalur/ke/salinan` sekali pada **salinan** yang berisi `owner.txt` dan `journal.jsonl`. Setiap pemanggilan menambahkan proyek baru. Periksa skrip dan riwayat sebelum menghapus instalasi lama. Jurnal tidak menyimpan foto atau berkas STL asli.

## Pengembangan

Setelah membangun kedua mode, jalankan perintah ini dengan Chromium dari Playwright atau tetapkan `PANGRUPA_BROWSER=chrome` untuk memakai Chrome yang sudah terpasang:

```sh
swift test
npm --prefix Web run check
npm --prefix Web test
export PANGRUPA_TEST_BINARY="$PWD/Packaging/out/local/bin/pangrupa"
npm --prefix Web run test:wasm
npm --prefix Web run e2e
sh Packaging/visual-check.sh all
```

Untuk membuat biner debug, jalankan `npm --prefix Web run build:local`, lalu `swift build --disable-build-manifest-caching --product pangrupa`. Uji Swift saja tidak membuat aset web. Lihat [pemeriksaan desain](docs/design.md), [geometri](docs/geometry.md), [mesin inti](docs/core.md), dan [catatan migrasi](docs/migrasi-web-local.md).

## Kredit dan pustaka

Pangrupa mengadaptasi alur pemodelan lewat percakapan, rancangan klien penyedia, perbaikan otomatis, jurnal, dan analisis STL dari [mnft](https://github.com/nanassound/mnft) karya [Nanas Sound](https://www.nanas.ee) (Apache 2.0). Paket menyertakan [Manifold 3.5.5](Sources/CManifold/manifold/LICENSE) (Apache 2.0), [Inter](Sources/PangrupaDesign/Resources/Fonts/OFL.txt) (SIL OFL 1.1), dan [Hugeicons](Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt) (MIT).

Local memakai Hummingbird, SwiftNIO, Swift WebSocket, HTTP Types, Logging, dan Service Lifecycle. Lihat [Package.swift](Package.swift) dan [daftar versi](Package.resolved). Antarmuka memakai React, Base UI, dan TanStack. Lihat [dependensi web](Web/package-lock.json) dan **Settings → Licenses** untuk lisensi pustaka antarmuka. Pangrupa memakai pustaka sistem untuk membuka peramban, menampilkan ikon di area notifikasi, dan mengelola kredensial.

## Lisensi

[MIT](LICENSE) · [Atribusi dan pemberitahuan pihak ketiga](NOTICE)
