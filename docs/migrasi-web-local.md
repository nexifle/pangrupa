# Rencana migrasi Pangrupa: Local, Web, lalu penghapusan SwiftCrossUI

**Status: pilihan teknologi v1 sudah ditetapkan. Prototipe CAD berjalan di Chrome.** Centang pada tahap 0 menandai hasil uji prototipe, bukan kesiapan rilis. Implementasi aplikasi dimulai dari Mode B. UI lama tetap bisa dibangun dan dipakai selama migrasi. Yang akan dihapus pada tahap terakhir ialah UI desktop SwiftCrossUI, bukan React, mesin Swift, CLI, atau data pengguna.

## Keputusan arsitektur

Bangun satu antarmuka React + TypeScript dengan dua cara menjalankan aplikasi. Mulai dari **Mode B** untuk memakai kembali `PangrupaCore`. Uji kelayakan WASM sejak awal agar kendala C++ tidak baru terlihat setelah antarmuka selesai. Tidak ada akun, layanan AI, atau perantara permintaan AI yang dioperasikan Pangrupa.

| Fungsi | Mode B · Local | Mode A · Web |
|---|---|---|
| Distribusi | Aplikasi Swift menyajikan aset React dari alamat lokal dan membuka peramban | Situs statis HTTPS, tanpa instalasi |
| CAD | Swift native dan CManifold | Swift WASM dan Manifold dalam Web Worker |
| Tampilan 3D | WebGPU atau WebGL2, cadangan `MeshRaster` di server lokal | WebGPU atau WebGL2, cadangan `MeshRaster` di worker WASM |
| AI | Semua permintaan melalui Swift lokal, termasuk daftar model, gambar, uji koneksi, dan pembatalan | Langsung ke penyedia pilihan pengguna jika kebijakan peramban dan penyedia mengizinkan |
| ACP | `agy acp --stdio` atau agen ACP milik pengguna | Tidak tersedia, baik lokal maupun jarak jauh |
| Kunci API | Penyimpanan kredensial sistem operasi atau hanya selama sesi | Hanya selama sesi secara bawaan, penyimpanan terenkripsi di `localStorage` atas pilihan pengguna |
| Proyek | Berkas dan jurnal lokal yang sudah ada | IndexedDB untuk metadata, OPFS untuk berkas jika tersedia |

Mode B tidak pernah beralih diam-diam ke permintaan AI langsung dari peramban. Mode A tidak mencari server lokal secara otomatis. Keduanya dapat membuka, mengedit, dan mengekspor model tanpa AI. Jelaskan data apa yang akan dikirim ke penyedia saat pengguna mengaktifkan AI.

## Pilihan teknologi v1

Gunakan satu basis kode UI dengan dua titik masuk Vite: `Web/src/main.web.tsx` untuk A dan `Web/src/main.local.tsx` untuk B. Keduanya memakai komponen yang sama, tetapi mengimpor implementasi layanan yang berbeda saat kompilasi. Paket A tidak membawa kode ACP. Antarmuka web B tidak membawa klien penyedia AI, penyimpanan kunci peramban, atau mesin WASM.

### Antarmuka dan alat pengembangan

| Bagian | Pilihan | Alasan |
|---|---|---|
| Kompilasi | Node.js 24 LTS, npm 11, Vite 8.4.6, `@vitejs/plugin-react` 6.4.0 | Dua keluaran statis. Node.js hanya diperlukan saat pengembangan dan pembuatan paket. |
| UI | React dan React DOM 19.3.1, TypeScript 6.0.3 dengan `strict` | Versi TypeScript ini masuk rentang dukungan `typescript-eslint` 8.79.0 (`<6.1.0`). |
| Navigasi | TanStack Router (`@tanstack/react-router` 1.172.1, `@tanstack/router-plugin` 1.170.3) | Rute berbasis berkas dengan parameter bertipe untuk proyek, percakapan, dan pengaturan. |
| Data asinkron | TanStack Query (`@tanstack/react-query` 5.109.0) | Baca proyek, riwayat, daftar model, dan status pekerjaan melalui runtime aktif. Perbarui cache dari peristiwa pekerjaan tanpa mengirim ulang prompt. |
| Status UI | TanStack Store (`@tanstack/react-store` 0.11.4) untuk pilihan bagian dan panel. React untuk keadaan lokal komponen | Jangan salin data Query ke Store. Renderer mengelola kamera dan mesh. |
| Formulir | TanStack Form (`@tanstack/react-form` 1.33.6) | Validasi pengaturan penyedia sesuai kemampuan tiap mode. Pisahkan masukan rahasia dari data formulir yang disimpan. |
| Daftar panjang | TanStack Virtual (`@tanstack/react-virtual` 3.15.5) | Batasi jumlah baris yang dirender untuk riwayat chat dan daftar proyek. Ukur ulang pesan saat teks bertambah. |
| Desain | Tailwind CSS 4.3.5 dan `@tailwindcss/vite` 4.3.5, transisi CSS dan Web Animations API | Ikuti pola shadcn di `Web/src/globals.css`. Definisikan token semantik untuk tema terang dan gelap, lalu petakan ke kelas utilitas lewat `@theme inline`. Gunakan kelas itu di JSX kedua mode. |
| Komponen dan ikon | Base UI (`@base-ui/react` 1.10.0) tanpa gaya bawaan, Inter dan Hugeicons lokal | Gunakan Base UI untuk komponen interaktif seperti `Collapsible` dan `Menu`. Terapkan token Tailwind yang sama. Gunakan Hugeicons untuk semua ikon dan beri nama aksesibel pada tombol yang hanya berisi ikon. |
| Lebar panel | `react-resizable-panels` 4.28.2 melalui [komponen bersama](../Web/src/components/ui/resizable.tsx) | Sediakan pemisah yang dapat digeser dengan tetikus atau papan ketik. Sisakan sedikitnya 480 piksel untuk kanvas saat panel berdampingan. |
| 3D | WebGPU (WGSL) dan WebGL2 melalui API peramban, tanpa dependensi tambahan. Pengendali memakai TypeScript. Cadangan wajib: `MeshRaster` Swift melalui Canvas 2D | Kedua mode harus menampilkan model tanpa mengubah pengaturan peramban. |

**Integrasi TanStack:** gunakan `createHashHistory()` di kedua mode agar tautan seperti `#/projects/$projectId` tetap bisa dimuat ulang pada hosting statis tanpa aturan penulisan ulang URL. Daftarkan plugin Router sebelum plugin React di Vite. Berikan `runtime` dan `queryClient` melalui konteks Router. Gunakan `ensureQueryData` di pemuat rute untuk membaca data saja. Kirim prompt melalui mutasi eksplisit dengan `retry: false`. Jangan simpan kunci API dalam URL, cache Query, atau Store. TanStack Start tidak diperlukan karena kedua mode menyajikan aset statis dan server B tetap Swift.

### Tampilan 3D dan peralihan otomatis

Dalam mode `Auto`, aplikasi mencoba WebGPU terlebih dahulu. Jika WebGPU tidak tersedia atau gagal diinisialisasi, aplikasi mencoba WebGL2. Keduanya mengambil mesh sekali per model dan memakai kembali mesh itu saat kamera bergerak.

Jika kedua jalur GPU tidak tersedia atau peramban kehilangan akses ke perangkat yang sedang digunakan, aplikasi langsung beralih ke `MeshRaster`. Pilihan `CPU` memakai `MeshRaster` tanpa mencoba WebGPU maupun WebGL2.

Saat beralih, pertahankan model, kamera, pilihan bagian, dan tema. Gunakan kanvas 2D terpisah untuk hasil raster. Jangan meminta pengguna mengaktifkan Vulkan atau mengganti peramban.

Di A, worker mengirim buffer piksel ke UI. Di B, server lokal menerima perubahan kamera dan mengirim bingkai biner. Abaikan bingkai lama agar gerakan kamera tetap mengikuti masukan terbaru. Jalur ini hanya mengubah tampilan, bukan geometri atau ekspor.

Prototipe WebGPU (`prototypes/webgpu/README.md`) membuktikan rendering dengan Vulkan pada Chrome berjendela di Linux. Pada konfigurasi bawaan Xvfb, Chrome tidak mendapat adapter. Prototipe baru menampilkan pesan ketika WebGPU tidak tersedia, belum menjalankan `MeshRaster`.
### Mode B · Local

- **Server:** Swift 6.4.4 dan SwiftPM. Mulai [fase 6.1](fase-6-1-local.md), `PangrupaServer` memakai [HummingbirdCore 2.30.0](https://github.com/hummingbird-project/hummingbird/releases/tag/2.30.0), SwiftNIO 2.106.1, dan WSCore 1.6.2 untuk aset statis, HTTP, dan WebSocket. Versi WSCore dikunci karena memakai SPI. Batas macOS 14 sesuai dengan `Package.swift`.
- **Protokol:** HTTP `/api/v1` dengan JSON untuk perintah, status dan pembatalan, serta `application/octet-stream` untuk mesh. WebSocket `/api/v1/events` hanya untuk peristiwa pekerjaan. Gunakan Swift Concurrency dan `AsyncStream` untuk meneruskan peristiwa ke server.
- **AI:** pertahankan `LLMTransport` dan `URLSession` dengan `FoundationNetworking` di Linux. `LLMClient.swift` saat ini memakai `data(for:)`, jadi tambahkan `URLSessionDataDelegate` untuk respons bertahap dan uji pemisahan pesan SSE antarblok. ACP memakai `Process` dan `Pipe` di Swift, bukan WebSocket Hub.
- **CAD dan data:** gunakan mesin Swift native, C++17 dan Manifold 3.5.5 dari repositori, `JournalStore`, serta berkas proyek lokal. Gunakan Keychain di macOS, Secret Service di Linux, dan Credential Manager di Windows. Jika penyimpanan aman tidak tersedia, batasi kunci pada sesi aktif.

### Mode A · Web tanpa ACP

- **CAD:** gunakan SDK Swift 6.4.4 WASI penuh dan `@bjorn3/browser_wasi_shim` 0.4.2 di satu Web Worker. Kompilasi `Sources/CManifold` yang sama dengan B menjadi modul WASM kedua melalui [Emscripten](https://emscripten.org/docs/porting/connecting_cpp_and_javascript/Interacting-with-code.html) 7.0.5. Pertahankan `MeshGL64`, C++17, dan `MANIFOLD_PAR=-1`. Pemisahan modul menghindari penautan langsung pustaka C++ Emscripten ke runtime Swift WASI.
- **Penghubung:** gunakan ABI C dengan fungsi impor dan ekspor WASM serta adapter TypeScript, tanpa JavaScriptKit. Muat kedua modul sebelum menerima skrip. Panggilan CSG tetap sinkron di dalam worker. Salin data antar-memori modul melalui buffer dengan panjang eksplisit, pertahankan presisi `Float64` dan indeks 64 bit saat komputasi. Bebaskan hasil dengan fungsi modul asal. Kirim salinan buffer tampilan ke UI melalui `postMessage` dengan daftar transfer.
- **AI:** Fetch API, `ReadableStream`, `eventsource-parser` 4.1.4 untuk SSE dan `AbortController` untuk pembatalan. Gunakan JSON biasa jika penyedia tidak melakukan streaming. Tidak ada proksi Pangrupa.
- **Data:** IndexedDB untuk metadata proyek, OPFS untuk berkas. Enkripsi kredensial dengan Web Crypto API (PBKDF2-SHA-256 dan AES-256-GCM) sebelum menulisnya ke `localStorage`. Service Worker dan Cache API hanya untuk aset statis A.

### Pengujian, versi, dan distribusi

- **Uji:** pertahankan XCTest dan `swift test`. Gunakan Vitest 5.1.2, React Testing Library 16.3.3, jsdom 27.4.0 untuk logika dan komponen. Gunakan Playwright 1.66.1 untuk Chromium, Firefox, dan WebKit. Uji GPU dan interaksi nyata secara terpisah dari jsdom.
- **Kualitas:** `tsc --noEmit`, ESLint 10.17.0, `typescript-eslint` 8.79.0, Prettier 3.10.3. Simulasi `npm install --dry-run --strict-peer-deps` berhasil dengan Node 24.11.0 dan npm 11.17.0. Ini memeriksa resolusi paket, bukan keberhasilan kompilasi.
- **CI:** GitHub Actions menjalankan `npm ci`, pemeriksaan kualitas, uji Swift dan web, lalu membuat dua paket. Kunci versi dengan `Web/package-lock.json` dan `Package.resolved` saat implementasi. Perubahan versi harus melewati pengujian yang sama. Jangan memasukkan kredensial pengguna ke CI.
- **Distribusi:** bangun A di Linux sebagai situs HTTPS statis. Distribusikan B sebagai satu biner `pangrupa` (`pangrupa.exe` di Windows). Tanam hasil build React dan aset runtime Pangrupa ke dalam biner saat pengemasan, tanpa direktori aset atau bundel SwiftPM pendamping. Uji B pada Linux, macOS 14+, dan Windows sejak tahap 1. Dukungan Windows belum terbukti. Jika server gagal dibangun atau dijalankan di Windows, tahan peralihan platform itu dan penghapusan UI lama sampai ada keputusan eksplisit.

## 0. Tetapkan acuan dan uji risiko teknis

**Hasil audit 29 Desember 2026:** lihat [batas modul dan bukti teknis](fase-0-arsitektur.md) serta [matriks paritas](fase-0-paritas.md). Acuan Linux tersimpan di `~/.pangrupa-sup/fase-0-20261229-1326/`. Tangkapan layar audit tersebut sudah tidak berlaku. Prototipe di `prototypes/` adalah bukti lokal dari eksperimen sebelumnya dan belum tercatat di Git.

- [x] Catat alur kerja dari [UX](ux.md), [desain](design.md), [inti aplikasi](core.md), dan [bahasa skrip](script-language.md). Buat matriks fitur dengan kolom UI lama, B, A, bukti uji, dan alasan perbedaan. Pisahkan fitur khusus platform dari regresi.
- [x] Jalankan `swift test` dan simpan versi alat, contoh proyek tanpa rahasia, tangkapan layar, serta hasil ekspor acuan. **Hasil: 955 dari 956 uji lulus.** Pengulangan terpisah mengonfirmasi kegagalan `BuiltinTests.testThreadUnionedWithShankIsWatertight` di `BuiltinTests.swift:200`.

**Tindak lanjut di luar audit fase 0:** periksa penyebab kegagalan mesh ulir sebelum memakai hasil native kasus ini sebagai acuan kelulusan. Kegagalan sudah muncul sebelum migrasi.

### 0.1. Siapkan SDK Swift untuk WebAssembly

Ikuti [panduan resmi Swift](https://www.swift.org/documentation/articles/wasm-getting-started.html) di Linux atau macOS, termasuk jika Xcode sudah terpasang. Untuk versi ini, Windows belum didukung sebagai mesin kompilasi silang. Pengguna Mode A hanya memerlukan peramban.

Pada mesin acuan, `swift sdk list` global kosong. SwiftPM mengenali SDK penuh di `~/.pangrupa-sup/wasm-export/` dan SHA-256 arsip cocok dengan nilai di bawah. Untuk mengulang tanpa instalasi global, ikuti [perintah SDK terisolasi](fase-0-arsitektur.md#bukti-acuan-linux-29-desember-2026).

- [x] Periksa `swift --version`. Jika Swift 6.4.4 belum aktif, gunakan `swiftly install 6.4.4` bila perlu, lalu `swiftly use 6.4.4`. Versi SDK dan Swift harus sama persis, termasuk saat memperbarui lingkungan CI.
- [x] Periksa `swift sdk list`. Jika SDK belum tersedia, pasang paket resmi berikut dan cocokkan ID hasil instalasi:

```sh
swift sdk install https://download.swift.org/swift-6.4.4-release/wasm-sdk/swift-6.4.4-RELEASE/swift-6.4.4-RELEASE_wasm.artifactbundle.tar.gz \
  --checksum 01e9c7af493f398d545050d5279901fff0fd9f3d0bd2fb345fd5ea862063a734
swift sdk list
```

- [x] Gunakan SDK penuh `swift-6.4.4-RELEASE_wasm` untuk uji awal. Pertimbangkan `swift-6.4.4-RELEASE_wasm-embedded` hanya sebagai eksperimen pengurangan ukuran setelah fitur CAD lulus uji. Embedded Swift masih eksperimental dan hanya mendukung sebagian fitur bahasa.
- [x] Buat paket executable `Hello` terpisah di `~/.pangrupa-sup/` dengan `swift package init --type executable`. Gunakan `#if os(WASI)` untuk mencetak `Hello from WASI!` pada target WASI dan pesan berbeda pada mesin pengembang. Dari direktori paket tersebut, jalankan:

```sh
swift build --swift-sdk swift-6.4.4-RELEASE_wasm
swift run --swift-sdk swift-6.4.4-RELEASE_wasm
```

- [x] Pastikan kompilasi menghasilkan `Hello.wasm` dan eksekusi mencetak `Hello from WASI!`. Jika `swift run` tidak menyediakan WasmKit, uji berkas dengan runtime WASI yang kompatibel. Catat hasil kompilasi dan eksekusi secara terpisah.
- [ ] Opsional: untuk ruang kerja khusus WASM, pilih Swift 6.4.4 di editor dan isi `.sourcekit-lsp/config.json` dengan `{"swiftPM":{"swiftSDK":"swift-6.4.4-RELEASE_wasm"}}`. Jangan paksa target WASM pada ruang kerja utama karena Mode B dan CLI tetap native.

### 0.2. Hasil uji mesin CAD di peramban

- [x] Prototipe CSG (`prototypes/wasm-csg/`) menjalankan `PangrupaScript` dan `PangrupaGeometry` dengan Swift 6.4.4 WASI di Web Worker. Skrip [adaptor lensa](../examples/lens-adapter.pgs) memanggil Manifold WASM melalui `MeshGL64` untuk lima pengurangan dan tiga penggabungan. Semua operasi berhasil tanpa komputasi di server.
- [x] Hasilnya berupa mesh tertutup berukuran 67,5 × 67,5 × 29,8 mm. Seluruh 15.192 segitiga STL beserta orientasinya cocok dengan hasil native setelah mengabaikan urutan segitiga dan pergeseran siklik titik sudut.
- [x] Uji lubang silinder 50 kali, baut pendek, skrip tidak valid, dan status kesalahan Manifold berhasil. Setelah pembatalan pada pengurangan pertama, worker baru dapat menjalankan skrip kembali.
- [x] `MeshRaster` merender adaptor di Chrome tanpa WebGPU. Prototipe WebGPU (`prototypes/webgpu/`) membuktikan jalur WGSL secara terpisah. Peralihan otomatis antara keduanya masih harus diuji pada tahap 6.
- [x] Prototipe ekspor (`prototypes/wasm-export/`) menghasilkan berkas kubus yang identik dengan versi native. Untuk adaptor, unduhan STL, 3MF, STEP, dan GLB lulus pemeriksaan struktur dan koordinat. Uji impor di aplikasi CAD lain masih diperlukan.

### 0.3. Acuan performa Mode A

Hasil uji ulang adaptor di Chrome 158 tanpa jendela pada Linux. Angka ini bukan batas penerimaan atau jaminan performa pada perangkat lain.

| Pengukuran | Hasil |
|---|---:|
| Inisialisasi modul di worker, tanpa waktu unduh | 168,9 ms |
| Evaluasi skrip dan pengukuran geometri di WASM | 257,8 ms |
| Evaluasi native pada perangkat yang sama, tiga kali | 196,6 / 188,6 / 188,4 ms |
| Render `MeshRaster` | 85,2 ms |
| Ekspor STL / 3MF / STEP / GLB | 5,4 / 70,9 / 19,3 / 1,9 ms |
| Seluruh berkas pada pemuatan awal tanpa kompresi | 61,56 MB |
| Dua modul WASM saja setelah kompresi gzip tingkat 6 | 20,49 MB |

Kapasitas gabungan memori linear WASM mencapai 84,67 MB setelah evaluasi dan 105,91 MB setelah keluaran dibuat. Angka ini bukan pemakaian memori aktual dan tidak bisa dibandingkan langsung dengan puncak RSS native (36.504 KiB).

**Syarat lanjut:** gunakan contoh native dan WASM yang dapat diulang sebagai acuan regresi. Lanjutkan implementasi B terlebih dahulu. Mode A tetap harus lulus pengujian aplikasi pada tahap 4–6.

## 1. Kontrak bersama dan potongan pertama Mode B

**Tata letak dan alur kerja:** gunakan [kode UI desktop](../Sources/PangrupaUI/), [token desain](../Sources/PangrupaDesign/), dan tangkapan baru dari aplikasi desktop. Gambar sebelum perubahan `975f94e` sudah tidak berlaku. Pada lebar 820 piksel, kanvas tetap berdampingan dengan panel kiri.

**Liquid Glass:** ikuti contoh Apple *Applying Liquid Glass to custom views* dan *Landmarks* untuk bahan dan gerak, bukan efek kaca aplikasi desktop. Satukan kontrol yang berkaitan pada satu permukaan. Warna dari model yang bergerak di belakangnya harus terlihat samar, dengan kilau tipis di tepi dan ikon yang tetap tajam. Saat pengguna beralih antara Orbit dan Pan, geser penanda pilihan tanpa menggeser tombol. Pengguna bisa langsung membalik arah. Lewati gerakan itu jika pengguna memakai papan ketik atau memilih untuk mengurangi gerakan.

- [x] Buat `Web/` untuk React, TypeScript, Vite, dan renderer WebGPU + WGSL. Di `Web/src/runtime/`, definisikan layanan AI, CAD, proyek, berkas, pengaturan, dan kredensial. Pilih `LocalRuntime` atau `WebRuntime` sekali saat aplikasi dimuat. Komponen membaca daftar kemampuan, bukan memeriksa mode satu per satu.
- [x] Sediakan halaman **Pengaturan → Penyedia AI** di web A dan B tanpa memerlukan CLI atau penyuntingan berkas. Pengguna dapat memilih penyedia, mengatur URL API, memasukkan, mengganti, atau menghapus kunci, memilih model teks dan gambar, menguji koneksi, dan menyimpan konfigurasi. Tampilkan lokasi penyimpanan dan status kunci tanpa menampilkan kembali nilainya.
- [x] Uji kedua titik masuk dengan Playwright: buka tautan langsung, muat ulang, gunakan tombol kembali dan maju, lalu pindah proyek saat chat berjalan. Pastikan riwayat tidak tertukar dan navigasi tidak memicu permintaan AI baru.
- [x] Tetapkan versi skema proyek, satuan, sistem koordinat, identitas bagian, format mesh biner, batas ukuran, serta kesalahan terstruktur. Pertahankan pesan kesalahan interpreter. Buat contoh data yang diuji oleh Swift dan TypeScript.
- [x] Tambahkan target `PangrupaServer` dan satu executable gabungan server dan CLI (nama build sementara `pangrupa-local` selama `pangrupa` masih dipakai UI lama) beserta direktori sumber dan pengujian dalam perubahan yang sama. Pisahkan dependensi server, UI desktop, dan WASM. Gunakan HTTP untuk perintah serta berkas, WebSocket untuk peristiwa pekerjaan.
- [x] Sajikan aset lokal, buka peramban, lalu jalankan satu alur tanpa AI: masukkan skrip, bangun mesh native, tampilkan model, putar, simpan, buka kembali, dan ekspor STL. Kamera bergerak di peramban tanpa permintaan per bingkai.

**Kontrak versi 1:** Swift dan TypeScript menguji [contoh data yang sama](../Contracts/v1.json). Mesh `PGM1` memakai milimeter dan koordinat tangan kanan dengan sumbu Z ke atas. Setelah penanda `PGM1`, satu `UInt32` menyatakan jumlah segitiga (1–500.000). Tiap segitiga memuat tiga titik XYZ dengan komponen `Float32` dalam urutan berlawanan arah jarum jam jika dilihat dari luar. Semua angka memakai urutan *little-endian*. Batas mutlak tiap koordinat ialah 1.000.000 mm. Setiap bagian memiliki ID dan rentang segitiga yang tidak tumpang tindih.

**Kamera Mode B:** [uji Playwright](../Web/tests/viewport.spec.ts) di Chrome dengan GPU NVIDIA Ampere mencatat satu unduhan mesh. Peramban tidak mengirim permintaan API saat pengguna memutar, menggeser, atau memperbesar model. Saat `MeshRaster` aktif, server lokal merender gambar. Kanvas 2D mempertahankan sudut pandang, tema, dan pilihan bagian. Dalam mode cadangan ini, peramban meminta gambar PNG satu per satu dan menggabungkan perubahan kamera selama menunggu jawaban.

**Uji tampilan:** di Chrome, meja nakas tetap terlihat samar saat digeser ke belakang bilah alat dan panel samping pada tema terang dan gelap, baik dengan WebGPU maupun `MeshRaster`. Saat penguji membalik pilihan sebelum perpindahan selesai, penanda Orbit/Pan berbalik dari posisi saat itu. Dengan papan ketik atau pengaturan pengurangan gerakan, penanda langsung berpindah. Jika pengguna mengurangi transparansi, bilah alat memakai latar padat. Peramban yang tidak mendukung `-webkit-box-reflect` tidak menampilkan pantulan model di balik panel samping.

**Batas fase 1:** [uji navigasi](../Web/tests/navigation.spec.ts) menyimulasikan percakapan yang masih berjalan. [Uji pengaturan](../Web/tests/providers.spec.ts) memakai server lokal sebagai pengganti penyedia AI. Keduanya tidak menguji layanan AI sungguhan. Mode A belum bisa membangun, menampilkan, atau mengekspor model CAD. Mode B hanya menyimpan kunci API di memori selama server berjalan.

**Syarat lanjut:** alur tersebut berhasil tanpa internet, Node.js tidak dibutuhkan saat menjalankan paket B, dan executable desktop lama masih berfungsi.

## 2. Mode B: keamanan, AI, dan migrasi data

### Server lokal

- [x] Dengarkan hanya pada alamat loopback. Validasi `Host`, `Origin`, dan sesi pada HTTP serta WebSocket. Gunakan tautan privat yang berlaku hingga server berhenti, kuki sesi `HttpOnly` dan `SameSite=Strict`, perlindungan CSRF, serta kebijakan konten yang membatasi koneksi React ke server sendiri. Jangan mencatat kode atau kunci.
- [x] Jangan sediakan proksi URL bebas atau eksekusi perintah shell dari halaman web. Batasi akses berkas ke proyek yang disetujui. Ikat rahasia ke penyedia dan alamat tujuan. Minta konfirmasi saat alamat berubah dan jangan teruskan kredensial lintas tujuan saat pengalihan.
- [x] Pertahankan server dan pekerjaan aktif saat tab atau peramban ditutup. Tangani port sibuk dan konflik perubahan proyek antartab. Hentikan proses anak ACP saat server keluar.

### AI dan kredensial

- [x] Di B, kirim perubahan pengaturan dari formulir web ke server lokal melalui sesi terautentikasi. Kosongkan kolom kunci setelah pengiriman. Server menyimpan kredensial, menguji koneksi, memuat daftar model, dan menghubungi penyedia. Jangan simpan kunci di peramban atau kirim kembali nilainya. Sediakan pilihan profil ACP yang sudah dikonfigurasi hanya di B.
- [x] Gunakan kembali `LLMClient`, `ACPClient`, `ACPProvider`, `TurnPipeline`, `VisionCapability`, dan `JournalStore`. Sediakan satu model bawaan untuk teks dan gambar, dengan model gambar terpisah jika diperlukan. Pertahankan konfigurasi dua model yang sudah ada.
- [x] Gunakan ID pekerjaan dan nomor urut peristiwa. Sediakan status, aliran balasan, pembatalan, dan penyambungan kembali setelah halaman dimuat ulang tanpa mengirim prompt dua kali. Jangan mengulang otomatis permintaan berbayar yang statusnya tidak diketahui.
- [x] Jalankan Antigravity melalui [ACP resmi](https://antigravity.google/docs/ide/extensions/acp/), bukan token atau WebSocket internal Hub. Pertahankan penolakan izin alat secara bawaan. Uji juga agen ACP generik, proses mati, dan sesi yang dibatalkan.
- [x] Pisahkan `api_key` dari `Settings.swift` dan data yang dikirim ke React. Gunakan Keychain, Credential Manager, atau Secret Service. Jika tidak tersedia, tawarkan sesi saja. Pertahankan `PANGRUPA_API_KEY` untuk proses native tanpa menyalinnya ke disk atau mengirimkannya kembali ke UI. Jangan wariskan rahasia yang tidak diperlukan ke proses agen.
- [x] Migrasikan `settings.json` lama hanya setelah persetujuan pengguna. Tulis kunci ke penyimpanan aman, verifikasi pembacaan, baru hapus nilai lama secara atomik. Jika gagal, jangan timpa sumber. Uji migrasi berulang, pembatalan, dan akses CLI. Hindari cadangan baru berisi kunci terbuka.
- [x] Buka salinan proyek lama, cocokkan riwayat, lampiran, referensi, dan hasil model. Cegah dua aplikasi menulis jurnal yang sama bersamaan. Sediakan ekspor proyek portabel tanpa kredensial untuk perpindahan A ↔ B.

**Syarat lanjut:** penyedia uji tanpa header CORS berfungsi di B. Rekaman jaringan peramban hanya menunjukkan koneksi aplikasi ke server sendiri. Uji negatif untuk origin asing, sesi tidak valid, pembacaan rahasia, dan akses berkas di luar proyek harus lulus. Uji langsung dengan akun pengguna hanya atas izin pengguna, terpisah dari pengujian otomatis.

**Hasil uji di Linux.** Dalam [uji peramban](../Web/tests/jobs.spec.ts), penyedia tiruan menjawab tanpa mengirim header CORS. Semua permintaan HTTP dan koneksi WebSocket dari aplikasi tetap menuju server lokal. Server menolak permintaan dengan `Host` atau `Origin` asing, sesi tidak sah, token CSRF yang salah, dan jalur berkas di luar proyek. Saat port pilihan sudah terpakai, server membuka port lain di `127.0.0.1`. Saat menerima `SIGTERM`, server menghentikan agen ACP yang masih menunggu balasan meski WebSocket tetap terbuka.

**Pemulihan pekerjaan.** Server menyimpan ID pekerjaan sebelum menghubungi penyedia. Saat tersambung kembali, peramban mengambil status terakhir beserta nomor urut dan teks balasan yang sudah masuk. [Uji integrasi](../Tests/PangrupaServerTests/ProjectIntegrationTests.swift) memeriksa bahwa pengiriman ulang ID yang sama tidak memicu permintaan kedua. Jika server berhenti sebelum menyimpan hasil, statusnya menyatakan bahwa hasil dari penyedia belum diketahui.

**Menyalin proyek lama.** Tutup aplikasi lama dan salin direktori yang berisi `owner.txt` dan `journal.jsonl`. Jalankan `pangrupa-local serve --import DIREKTORI_SALINAN` sekali. Setiap pemanggilan menambahkan proyek baru tanpa mengubah sumber. Uji impor mencocokkan empat pesan, gambar mini, nama STL, teks referensi, dan volume model hasil pembangunan ulang (64 mm³). Pada salinan jurnal hasil `ask --offline-demo`, Mode B membangun ulang model dengan skrip dan jumlah segitiga yang sama (724). CLI menolak penulisan saat proses lain mengunci direktori jurnal.

**Batas pemindahan data.** Jurnal lama tidak menyimpan berkas foto dan STL asli. Ekspor portabel memuat nama proyek, skrip, percakapan, lampiran, dan referensi. Periksa isi pesan dan lampiran sebelum membagikan proyek.

**Batas pengujian.** [Uji kredensial](../Tests/PangrupaCoreTests/CredentialTests.swift) memakai penyimpanan tiruan untuk memeriksa persetujuan, pembatalan, migrasi berulang, dan kegagalan verifikasi. [Uji aliran balasan dan ACP](../Tests/PangrupaCoreTests/StreamingTests.swift) memakai penyedia dan agen tiruan, termasuk pengganti `agy acp --stdio`. Pengujian ini tidak memakai akun pengguna. Integrasi dengan penyimpanan kredensial di macOS dan Windows belum diuji.

## 3. Selesaikan antarmuka bersama dan rilis uji B

[Hasil uji fase 3](fase-3-paritas.md) membandingkan desktop dan B serta mencatat uji percakapan, pemilih model, CLI, dan panel. Centang di bawah menandai alur yang sudah diuji di Linux. Butir yang masih terbuka dapat mencakup fitur yang sudah tersedia tetapi belum lulus seluruh pemeriksaan. Pemasangan dan pembaruan di semua platform masih perlu diuji.

- [ ] Petakan token dari `Sources/PangrupaDesign/Theme.swift`, `Metrics.swift`, dan `Typography.swift` ke variabel CSS untuk tema terang dan gelap. Daftarkan melalui `@theme inline` agar komponen memakai kelas semantik seperti `bg-sidebar`, `text-primary`, dan `rounded-panel`. Gunakan Inter dan Hugeicons lokal. Pertahankan pengaturan pengurangan gerak serta chat yang terlihat sejak awal dan bisa disembunyikan.
- [ ] Cocokkan komponen React dengan UI SwiftCrossUI saat ini dan tangkapan layar baru sesuai acuan fase 1. Bandingkan ukuran panel, jarak, tipografi, radius bertingkat, warna, dan keadaan interaktif pada ukuran jendela yang sama di kedua tema. Periksa khusus pengaruh Tailwind Preflight pada tombol dan kolom input. Jangan tiru bingkai jendela desktop di peramban.
- [ ] Pindahkan daftar proyek, chat, lampiran, tampilan model, pemilihan bagian, inspektur, editor, pengaturan, riwayat, dan ekspor. Uji fokus, pintasan, seret-lepas, perubahan ukuran, status sibuk, pembatalan, serta pemulihan kesalahan. Catat perbedaan seperti transparansi desktop yang tidak tersedia di peramban.
- [ ] Kemas hasil kompilasi titik masuk Local dari sumber UI bersama. Uji instalasi bersih, pembukaan peramban, penghentian server, dan pembaruan pada setiap platform yang akan didukung. Tandai platform yang belum diuji.

### 3.1. Satu biner `pangrupa` untuk UI dan CLI Mode B

- [ ] Kemas executable gabungan dengan nama `pangrupa` di paket uji B yang terpisah dari instalasi lama. Tanpa argumen, jalankan server loopback dan ikon tray dalam proses yang sama (§3.2). Dengan subperintah seperti `pangrupa run model.pgs`, panggil mesin Swift langsung tanpa membuka peramban, membuat ikon tray, atau menjalankan server. `--help` dan argumen tidak valid juga tetap di terminal.
- [ ] Untuk skrip lama, sediakan nama `pangrupa-cli` sebagai tautan ke biner yang sama jika platform mendukungnya. Pertahankan perilaku CLI saat dipanggil lewat tautan, termasuk tanpa argumen. Dokumentasikan migrasi ke `pangrupa` tanpa menyalin biner atau memasang executable kedua.
- [ ] Pertahankan kompatibilitas `run`, `ask`, `profile`, `render`, `sessions`, `show`, `settings`, dan `doctor` untuk skrip otomatisasi. Uji opsi yang didukung, termasuk `--stdin`, `--json`, dan `--offline-demo`, serta kode keluar, keluaran standar, pesan kesalahan, dan berkas ekspor.
- [ ] Gunakan ruang kerja, pengaturan penyedia, profil ACP, dan penyimpanan kredensial yang sama dengan server B. Uji membuka sesi buatan CLI di React dan membaca sesi buatan React melalui CLI. Saat keduanya aktif, cegah penulisan yang bertabrakan tanpa kehilangan data. Jangan tampilkan kunci dalam laporan CLI.
- [x] Tampilkan model, tingkat upaya (*effort*) yang tersedia, dan nama model lewat `pangrupa models`. Sertakan ID lengkap setiap varian dalam `models --json`. Untuk agy, terima ID varian atau ID dasar dengan `--effort`. Tolak pilihan yang bertentangan.
- [x] Terapkan `ask --model`, `--vision-model`, `--thinking`, dan `--effort` hanya untuk satu giliran beserta perbaikan otomatisnya. Dahulukan opsi CLI, lalu pengaturan tersimpan, lalu nilai bawaan penyedia. Simpan pilihan tetap lewat `settings set thinking` dan `settings set effort`. Pastikan `--offline-demo` tidak menghubungi penyedia.

Perintah `models` memakai layanan Swift yang sama dengan B untuk HTTP dan `agy`, tanpa menjalankan server web. CLI juga dapat membaca pilihan dari `session/new` agen ACP lain tanpa mengirim pesan. Untuk penyedia HTTP, `ask --model` menerima ID khusus meskipun penyedia tidak menawarkan daftar model. Lihat [contoh dan batas uji CLI](fase-3-paritas.md#pilihan-model-di-terminal).

### 3.2. Pintasan desktop dan ikon system tray Mode B

Di Linux, uji CLI tanpa sesi grafis dan pembukaan sesi antara CLI dan Local lulus. Uji pintasan, ikon tray, `Open`, `Quit`, serta peluncuran ulang lulus di Xfce pada Xvfb. Lihat [hasil uji Linux](fase-3-paritas.md#peluncuran-di-linux). Pengujian ini belum mencakup Wayland, macOS, atau Windows.

- [ ] Saat pengguna membuka pintasan desktop atau menjalankan `pangrupa` tanpa argumen, tampilkan ikon tray dan buka UI di peramban bawaan segera setelah server siap. Jika Pangrupa sudah berjalan, minta proses yang aktif membuka UI tanpa membuat server atau ikon kedua. Batasi komunikasi antarproses ke pengguna yang sama.
- [ ] Klik utama pada ikon membuka UI. Menu konteks hanya berisi **Open** dan **Quit**. **Open** melakukan tindakan yang sama dengan klik utama. Gunakan tautan privat yang sama selama server berjalan. Menutup tab tidak menghapus ikon atau menghentikan server.
- [ ] **Quit** menghentikan penerimaan pekerjaan baru, membatalkan pekerjaan aktif secara aman, menyelesaikan penulisan jurnal, menghentikan agen ACP milik server, menutup koneksi dan port, lalu menghapus ikon dan mengakhiri proses. Jangan tutup peramban atau proses CLI mandiri.
- [ ] Uji pintasan berulang, klik ikon, kedua pilihan menu, penutupan tab, pembukaan kembali, dan peluncuran setelah **Quit** di desktop nyata Linux, macOS, dan Windows. Catat lingkungan yang membatasi klik utama atau tidak menyediakan tray. Sediakan cara keluar dari UI lokal jika tray tidak tersedia. Uji pula bahwa subperintah CLI berjalan tanpa sesi grafis.

### 3.3. Tutup kesenjangan desktop dan web setelah fase 2

Audit mencakup sembilan pasang tampilan desktop dan B serta dua pasang tampilan B dan A (layar awal dan pengaturan). Pada proyek *A Scandinavian Nightstand*, desktop dan B sama-sama menampilkan 350 × 300 × 550 mm, 724 segitiga dan volume 10.157.224 mm³. Pada 1440 × 900, model menempati area yang sama (391 × 562 piksel). Pertahankan hasil ini. Audit satu proyek belum membuktikan semua interaksi atau jalur render.

Gunakan [matriks fase 0](fase-0-paritas.md) untuk skenario lengkap. Daftar berikut merinci urutan pekerjaan UI bersama dan pengujian di B. Integrasi mesin CAD dan AI di A tetap di fase 4 dan 5. A tidak menyediakan ACP.

#### P0 · Alur utama dari percakapan sampai ekspor

- [x] **Proyek baru dan saran.** `New part` memindahkan fokus ke kolom pesan. Saran mengisi draf tanpa mengirim pesan, membuat sesi, atau mengganti skrip. Editor `.pgs` dan contoh tetap bisa dipakai tanpa AI.
- [x] **Riwayat percakapan.** Uji pesan baru dan impor, waktu pembuatan model, blok PGS terlipat, salin kode panjang, rincian galat, `Retry`, dan posisi gulir saat balasan masuk.
- [x] **Model dan penalaran di B.** Pilih model dan `Reasoning` dari kolom pesan atau atur `Thinking` dan `Effort` di `Settings`. Terapkan perubahan pada giliran berikutnya. Tolak pengaturan kedaluwarsa sebelum menghubungi penyedia.
- [x] **Arahan tambahan di B.** Saat AI menjawab, kirim arahan teks dari kolom yang sama tanpa mengaktifkan pengaturan khusus. Pertahankan proyek, penyedia, lampiran, dan sisa waktu. Abaikan hasil yang sudah digantikan. Simpan draf bila giliran telanjur selesai.
- [x] **Status dan ringkasan publik di B.** Tampilkan tahap pekerjaan jika penyedia tidak mengirim ringkasan. Batasi pratinjau pada 8 KiB terakhir dan hapus saat jawaban muncul, tahap berubah, atau pekerjaan berhenti. Lihat [kontrak API lokal](api-local.md#ringkasan-selama-giliran-aktif).
- [x] **View.** Uji `Wireframe`, `Hidden Line`, `Shaded`, `Monochrome`, `X-Ray`, `Back Edges`, serta proyeksi `Perspective`, `Parallel` dan `2-Point` pada WebGPU dan MeshRaster. Periksa penanda aktif, dimensi dan garis bantu saat kamera bergerak dan saat beralih ke raster.
- [ ] **Inspector.** Pertahankan pemilihan `Parts` dan tambahkan kembali `Printability`: keutuhan mesh, jumlah benda, persentase overhang dan luas kontak alas. Uji model tertutup dan terbuka. Lengkapi tombol ringkasan dan detail, salin skrip, status berkas, ID model, waktu build dan status di kaki panel. Bedakan waktu build dari waktu penyimpanan.
- [ ] **Ekspor.** Selain STL, `.pgs` dan `Saved project`, sediakan 3MF, STEP dan GLB di menu Export dan Inspector. Tampilkan nama berkas beserta ekstensi. Unduh dari kedua tempat, periksa skala, orientasi dan isi berkas di aplikasi lain. Uji berkas hilang dan kegagalan ekspor tanpa menampilkan status sukses.

#### P1 · Pengaturan, navigasi dan tata letak

- [ ] **Settings.** Pertahankan penyimpanan kredensial sesuai mode dan `Test connection`. Tambahkan batas token, waktu tunggu, putaran perbaikan, anggaran waktu per giliran, batas STL, serta `Reset to defaults`. Uji validasi server, simpan, batal, buka ulang dan dampak pada giliran berikutnya. Tampilkan lokasi data dan konfigurasi lokal di B tanpa membocorkan kunci.
- [ ] **Vision dan renderer.** Bedakan pemeriksaan metadata atau agen dari uji koneksi. Uji `Test with image` dengan persetujuan dan gambar sintetis. Di B, [uji renderer](../Web/tests/view-modes.spec.ts) sudah mencakup pilihan CPU manual, pemuatan ulang, dan pemulihan WebGPU melalui `Auto`.
- [ ] **Daftar proyek.** Ganti ikon kubus generik dengan miniatur model bila tersedia dan tanggal absolut dengan waktu relatif. Uji pembaruan setelah build, pergantian sesi, pencarian dan impor. Pertahankan impor proyek portabel.
- [ ] **Composer dan lampiran.** Lengkapi pemilih berkas dengan seret-lepas foto dan STL, tempel gambar, miniatur dan hapus lampiran. Uji batas ukuran dan penolakan izin. Pastikan kolom pesan bertambah tinggi lalu bergulir. Periksa draf dan lampiran saat berpindah sesi, membatalkan pekerjaan dan membuka pengaturan.
- [x] **Jendela sempit.** Pada lebar 820–1.099 piksel, `Inspector` terbuka di kanan dan menggantikan kolom kiri sementara. Saat ditutup, kolom kiri kembali seperti semula. Uji perubahan fokus saat pemisah menghilang.
- [x] **Ukuran panel di A dan B.** Gunakan `react-resizable-panels` 4.28.2. Uji seret, tombol panah, klik ganda, dan pemulihan lebar pilihan pengguna. Periksa draf, fokus dan sudut kamera saat melewati batas 819/820 dan 1.099/1.100 piksel. Lihat [ukuran panel dan hasil uji](fase-3-paritas.md#lebar-panel).

#### P2 · Penyempurnaan visual dan pemeriksaan ulang

- [ ] Pertahankan Liquid Glass web. Kurangi bayangan berlebih pada tombol dan pencarian, semburat cokelat di balik sidebar, serta kontras scrollbar percakapan. Perjelas chevron. Periksa pusat optis ikon, jarak teks dan radius bertingkat pada kedua tema. Gunakan token bersama, bukan koreksi per tombol.
- [ ] Ambil gambar baru desktop dan B pada proyek dan ukuran yang sama: layar awal, model terang dan gelap, View, Export, Inspector dengan Script dan Details terbuka, Settings (1440 × 900), lalu jendela sempit dengan dan tanpa Inspector (820 × 760). Bandingkan pula layar awal dan Settings B/A. Periksa gambar asli dan uji kontrol langsung, termasuk saat animasi dibalik dan saat gerak dikurangi. Catat hasil, jalur render, platform dan selisih yang masih terbuka.

### 3.4. Syarat lanjut ke fase 4

- [ ] Verifikasi setiap butir §3.3 dengan bukti uji atau catat pengecualian yang disetujui pengguna. Jangan menyimpulkan kesetaraan fitur hanya dari kemiripan gambar.

**Syarat lanjut:** pengguna dapat mengatur penyedia AI lewat web B, menyelesaikan satu proyek dari prompt sampai ekspor, membuka kembali UI dari tray, lalu keluar melalui **Quit** tanpa meninggalkan server aktif. Salin hanya biner ke direktori kosong dan uji UI beserta asetnya secara luring. Paket terpasang harus lulus uji kompatibilitas CLI di atas, baik saat server aktif maupun berhenti. Periksa tangkapan layar sebagai gambar dan uji interaksi di jendela nyata. Jangan mengganti distribusi utama dulu.

## 4. Mode A: CAD dalam peramban

- [x] Integrasikan dua modul dari prototipe ke build produksi. Pisahkan `CManifold` native dari target WASI. Aktifkan `-fwasm-exceptions` saat mengompilasi dan menautkan `bridge.cpp`. Uji penerusan status kesalahan ke React.
- [x] Jalankan interpreter di Web Worker melalui HTTPS. Uji kubus dan adaptor dari editor React tanpa server B. Batasi waktu dan memori, hentikan worker saat dibatalkan, lalu pulihkan skrip dan abaikan hasil pekerjaan lama.
- [x] Terapkan `WebRuntime` dengan kontrak mesh tahap 1. Bandingkan dimensi, volume, orientasi permukaan, keutuhan mesh, hasil ekspor, dan pesan kesalahan terhadap native. Jangan mensyaratkan urutan segitiga identik.
- [x] Terapkan penyimpanan lokal berversi, pemulihan setelah muat ulang, pemberitahuan kuota, dan ekspor cadangan. Jika OPFS tidak tersedia, sediakan jalur impor dan unduh berkas. Uji perpindahan proyek B → A → B.
- [x] Sajikan WASM dengan MIME yang benar melalui HTTPS. Simpan aset aplikasi berversi untuk penggunaan luring setelah pemuatan pertama. Jangan simpan permintaan AI, kredensial, atau respons pribadi di cache aplikasi. Uji pembaruan tanpa mencampur versi React dan WASM.

Uji HTTPS di Chrome 158 mencakup perpindahan proyek B → A → B beserta riwayat dan lampiran, peningkatan versi IndexedDB, impor tanpa OPFS, kuota penuh, dan konflik penyimpanan antartab. Saat rilis baru belum lengkap, tab lama tetap memakai versi sebelumnya. Lihat [panduan penerapan dan hasil pengukuran Mode A](web-offline.md).

### 4.1. Optimasi dan pengujian lintas peramban

Target uji pada Linux x86_64 (Core i5-12400, RAM 30 GiB): setelah mesin CAD termuat, model kotak harus tampil dalam waktu kurang dari 2 detik dan lensa kurang dari 10 detik. Antarmuka harus menanggapi pembatalan dalam waktu kurang dari 1 detik. Dibandingkan dengan hasil native, selisih absolut tiap koordinat batas model paling besar 0,0001 mm dan galat relatif volume paling besar 0,00001. Permukaan harus tertutup, memenuhi syarat *manifold*, dan menghadap ke luar.

- [x] Muat modul hanya saat fitur CAD pertama kali diperlukan. Bandingkan ukuran build Swift yang dioptimalkan, Brotli, dan gzip. Ukur waktu sampai model tampil dengan cache kosong dan terisi. Pastikan pembukaan chat saja tidak mengunduh mesin CAD.
- [ ] Ulangi evaluasi, ekspor, dan pembatalan di Chrome, Firefox, dan Safari. Periksa pelepasan buffer kedua modul, pertumbuhan memori, dan respons UI. Tetapkan batas performa dan toleransi numerik berdasarkan perangkat sasaran sebelum uji penerimaan.
- [x] Periksa skala, orientasi, dan keutuhan hasil ekspor dengan pembaca terpisah. Trimesh membaca STL dan GLB, lib3mf memeriksa 3MF, dan OpenCascade membaca STEP. Hasil pengukuran kotak 40 × 30 × 20 mm cocok di ketiga peramban, termasuk volume STEP sebesar 24.000 mm³.

Chrome 158, Firefox 162, dan WebKit 27.2 di Linux berhasil memuat ulang proyek tanpa jaringan, mengekspor model, mengganti skrip dengan adaptor lensa, menyimpan proyek, lalu memuatnya kembali. Pengujian WebKit di Linux belum mencakup Safari. Pengukuran pertumbuhan memori dan waktu tanggap pembatalan berulang pada perangkat sasaran masih diperlukan.

**Syarat lanjut:** matikan server B dan jaringan setelah aset siap. Buka proyek, edit skrip, render, simpan, muat ulang, lalu ekspor. Ulangi pada peramban sasaran dan dokumentasikan batas perangkat.

## 5. Mode A: AI milik pengguna dan rilis web

- [x] Terapkan akses langsung untuk penyedia yang mengizinkan penggunaan dari peramban. Uji daftar model, teks, gambar, streaming, pembatalan, dan kesalahan autentikasi. Samakan aturan prompt dan perbaikan skrip dengan B melalui contoh kontrak bersama. Jangan menduplikasi logika CAD di TypeScript.
- [x] Di pengaturan web A, gunakan memori sesi secara bawaan. Jika pengguna memilih penyimpanan permanen, enkripsi konfigurasi penyedia dan kunci API sebelum menyimpannya di `localStorage`. Gunakan salt acak untuk derivasi kunci dari kata sandi dan IV unik setiap kali mengenkripsi. Jangan simpan kata sandi atau kunci dekripsi. Uji simpan, muat ulang, buka kunci, ganti, hapus, kata sandi salah, data rusak, dan penyimpanan yang diblokir. Jangan beralih ke teks biasa jika penyimpanan gagal. Jelaskan risiko skrip berbahaya saat data terbuka.
- [x] Jika CORS, izin jaringan lokal, atau kebijakan penyedia menghalangi koneksi, tampilkan alasannya sejauh diketahui dan arahkan ke B. Jangan mengirim ulang prompt melalui layanan lain.
- [x] Pastikan paket A tidak menyertakan klien, opsi penyedia, pengaturan, atau koneksi ACP. Uji impor proyek B yang memakai ACP: model dan riwayat tetap bisa dibuka tanpa menghubungi agen. Minta pengguna memilih penyedia API yang kompatibel sebelum mengirim pesan baru.
- [x] Uji rilis statis tanpa server Pangrupa. Pastikan tidak ada rahasia dalam aset, log, ekspor, atau laporan kesalahan. Periksa tujuan permintaan jaringan dengan penyedia uji.

### 5.1. Menghubungkan penyedia AI

Buka **Settings** di Pangrupa Web (A). Pilih OpenAI, Responses, atau Anthropic, lalu isi alamat API dan kunci pada kolom terpisah. Gunakan HTTPS. HTTP hanya berlaku untuk alamat *loopback* di komputer ini. Pilih **Fetch models** untuk melihat daftar model atau ketik ID model. Secara bawaan, satu model menerima teks dan gambar. Aktifkan **Separate vision model** jika gambar memerlukan model lain.

Anda bisa berpindah tab penyedia tanpa kehilangan isian. Setiap penyedia memiliki alamat API, kunci, dan model sendiri. Jika Anda mengganti alamat API, masukkan kembali kunci untuk alamat baru. Pilih **Save** sekali untuk menyimpan semua tab. Jika ada isian yang tidak valid, perbaiki tab yang ditandai sebelum menyimpan.

Deretan titik di kolom **API key** menandakan bahwa kunci sudah tersedia. Jumlah titik tidak menunjukkan panjang kunci. Untuk mengganti kunci, langsung ketik atau tempel kunci baru. Jika Anda mengosongkan kolom sebelum menyimpan, Web tetap memakai kunci lama. Pilih **Remove key** lalu **Save** untuk menghapusnya.

Saat Anda mengirim pesan, peramban menghubungi penyedia pilihan Anda secara langsung. Penyedia dapat menerima riwayat percakapan, skrip, teks referensi, dan gambar. Jika peramban memblokir koneksi, periksa alamat API, kebijakan CORS penyedia, dan izin jaringan lokal. Web tidak meneruskan pesan ke layanan lain. Gunakan aplikasi Pangrupa (B) jika penyedia menolak akses dari peramban atau jika Anda memerlukan agen ACP atau lampiran STL. Web tetap bisa mengekspor model ke STL.

### 5.2. Menyimpan kunci dan memindahkan proyek

Secara bawaan, kunci API hanya ada di memori tab peramban sampai Anda memuat ulang atau menutup halaman. Untuk menyimpan pengaturan semua penyedia beserta kuncinya di peramban ini, aktifkan **Remember with password**. Masukkan satu kata sandi unik sepanjang 12 karakter atau lebih, lalu pilih **Save**.

Setelah memuat ulang halaman, buka **Settings**, masukkan kata sandi, lalu pilih **Unlock** sekali untuk membuka semua penyedia. Selama tab ini masih terbuka dan pengaturan tidak terkunci, Anda bisa menyimpan perubahan tanpa mengetik ulang kata sandi. Jika Anda menonaktifkan **Remember with password** lalu memilih **Save**, Web menghapus salinan terenkripsi untuk semua penyedia. Kunci API tetap tersedia di tab ini sampai Anda memuat ulang atau menutup halaman.

Saat Anda membuat kata sandi, Web menggunakan *salt* acak 16 bita untuk menurunkan kunci enkripsi dengan PBKDF2-SHA-256 (600.000 iterasi). Selama pengaturan tidak terkunci, Web menyimpan kunci enkripsi di memori tab dan memakai IV acak baru sepanjang 12 bita setiap kali mengenkripsi dengan AES-256-GCM. Hanya hasil enkripsi, *salt*, dan IV yang masuk ke `localStorage`. Skrip berbahaya di situs ini masih bisa membaca kunci API selama pengaturan tidak terkunci. Jika lupa kata sandi, pilih **Delete saved settings** lalu masukkan kembali kunci API tiap penyedia.

Enkripsi ini tidak mencakup proyek. Untuk pindah ke B, pilih **Export → Saved project** di A, lalu **Import project** di B. Periksa isi skrip, percakapan, dan lampiran sebelum membagikan berkas. Pengaturan penyedia dan kunci API tidak ikut dalam ekspor. Saat membuka proyek dari B di A, Anda bisa melihat model dan riwayat tanpa menghubungi agen. Pilih penyedia API yang kompatibel untuk melanjutkan percakapan.

### 5.3. Batas pengujian

Pengujian rilis statis di Linux menggunakan Chrome 158, Firefox 162, dan WebKit 27.2 dengan penyedia simulasi. Pengujian ini belum mencakup Safari atau akun penyedia sungguhan. `Web/tests/web-ai.spec.ts` memeriksa tujuan permintaan, isi paket, log peramban, pesan kesalahan, penyimpanan, dan berkas ekspor dengan kunci uji.

**Syarat lanjut:** A berfungsi tanpa instalasi. Perbedaan kemampuan dengan B terlihat sebelum pengguna memilih penyedia. Pengguna bisa memindahkan proyek ke B tanpa ikut memindahkan rahasia.

## 6. Persetujuan peralihan sebelum menghapus UI lama

- [x] Jalankan pengujian Swift, kontrak lintas bahasa, build produksi A/B, dan uji menyeluruh di peramban. Bedakan hasil penyedia simulasi dari pengujian nyata. Catat versi, platform, dan fitur yang belum terbukti.
- [x] Uji `Auto` di kedua mode dengan WebGL2 saja, tanpa kedua API GPU, dan saat peramban kehilangan akses ke perangkat setelah model tampil. Pastikan model terlihat, orbit dan zoom berfungsi, serta posisi kamera tidak berubah saat beralih. Bandingkan tangkapan layar dengan jalur GPU dan ukur latensi interaksi. Pesan tanpa model atau kanvas kosong tidak lulus.
- [x] Petakan 31 keadaan visual dan 5 langkah interaksi dari `Packaging/visual-check.sh` ke pengujian pengganti. Tinjau gambar terang, gelap, sempit, lebar, dan status kesalahan. Uji klik, papan ketik, roda tetikus, seret, dan gestur kamera pada jendela nyata.
- [ ] Tutup setiap selisih fitur kritis atau minta persetujuan atas pengecualian. Latih pemulihan dengan paket lama dan salinan proyek yang kompatibel. Untuk kunci yang sudah dimigrasikan, gunakan masukan ulang atau mekanisme sesi, bukan mengembalikan kunci terbuka ke JSON.
- [ ] Jadikan B pengganti desktop dalam satu siklus rilis uji. Sediakan paket lama untuk pemulihan. Hentikan peralihan jika ada kehilangan data, kebocoran kredensial, regresi CAD, atau hambatan alur kerja utama.

**Keputusan: tunda penggantian desktop.** [Laporan awal](fase-6-rilis.md) mencatat empat kegagalan XCTest dan masalah saat menghentikan Local. [Pengujian ulang di Linux](fase-6-1-local.md#pengujian-ulang-setelah-koreksi-30-desember-2026) menunjukkan bahwa keempat uji, penghentian Local dan pemulihan dengan paket lama kini lulus. Lihat [hasil renderer](fase-6-renderer.md) dan [tinjauan visual](fase-6-visual.md). Bukti operasi di macOS dan Windows serta satu siklus rilis uji masih diperlukan. Pertahankan SwiftCrossUI.

### 6.1. Paket Local lintas platform

- [x] Pisahkan dependensi Local dari SwiftCrossUI dan GTK saat membangun paket. Pertahankan build desktop lama.
- [x] Siapkan [alur CI](../.github/workflows/local.yml) untuk membangun paket Linux, macOS dan Windows, lalu menguji CLI dan peramban dari paket hasil ekstraksi.
- [ ] Buktikan build dan operasi pada ketiga sistem, termasuk penyimpanan aman, pembukaan kembali, penghentian, dan interaksi desktop nyata. [Catatan paket native](fase-6-1-local.md) membedakan bukti Linux dari pemeriksaan macOS dan Windows yang masih menunggu.

Fase ini tidak mengizinkan publikasi, penggantian instalasi pengguna, atau penghapusan UI lama.

## 7. Terakhir: hapus UI desktop SwiftCrossUI

Kerjakan sebagai perubahan tersendiri yang mudah dibatalkan. Jangan sertakan migrasi data baru di sini.

- [ ] Jadikan executable gabungan sebagai produk `pangrupa`. Hapus target executable sementara dan `pangrupa-cli` terpisah setelah logika CLI dipindahkan. Periksa pemanggil lama, tautan kompatibilitas, ikon, dan pintasan desktop. Gunakan `pangrupa-bundle` hanya saat pengemasan, bukan sebagai bagian dari distribusi B.
- [ ] Audit `Sources/PangrupaCLIKit/BundleAssets.swift` dan `PangrupaDesignTests`. `PangrupaCLIKit` masih bergantung pada `PangrupaDesign`. Pertahankan bagian bersama atau pindahkan aset dan token beserta lisensi dan pengujiannya sebelum menghapus bagian khusus desktop.
- [ ] Setelah ada pengujian pengganti, hapus `Sources/PangrupaUI`, bagian khusus UI lama di `Sources/pangrupa`, dan pengujian yang hanya menguji SwiftCrossUI. Pindahkan pengujian perilaku inti yang masih relevan terlebih dahulu.
- [ ] Bersihkan produk, target, dan dependensi di `Package.swift`. Lepas SwiftCrossUI, backend GTK, pin Android, dan paket gambar hanya jika tidak ada pengguna lain. Perbarui `Package.resolved` melalui SwiftPM. Jangan hapus `CManifold`, `PangrupaGeometry`, `PangrupaScript`, atau `PangrupaCore`.
- [ ] Ganti skrip tangkapan layar lama, paket Linux/macOS/Windows, petunjuk instalasi, dan dokumentasi UX. Tandai rencana animasi desktop yang tidak lagi berlaku tanpa menghilangkan riwayat keputusan desain.
- [ ] Dari lingkungan bersih tanpa GTK, jalankan `swift test`, build rilis `pangrupa` dan alat pengemasan `pangrupa-bundle`, serta build dan uji A/B. Uji paket terpasang, aset CLI, proyek lama, ACP khusus B, dan ekspor. Pastikan tidak ada jalur build aktif yang masih memerlukan SwiftCrossUI.

**Selesai bila** React menjadi satu-satunya antarmuka ruang kerja, ikon tray native B tetap berfungsi, kedua mode lolos matriks penerimaan, dan pengguna tetap dapat membuka proyek serta menjalankan CLI tanpa dependensi UI lama. Jika pemeriksaan akhir gagal, batalkan perubahan penghapusan dan gunakan paket sebelumnya.
