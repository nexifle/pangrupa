# Pangrupa

[English](README.md) | Bahasa Indonesia

**Pemodelan 3D parametrik lewat percakapan, langsung di desktop Anda.**

Pangrupa adalah aplikasi desktop lintas platform dan antarmuka baris perintah (CLI) untuk pemodelan 3D parametrik lewat percakapan. Anda menjelaskan bentuk yang dibutuhkan (misalnya, "adaptor lensa Canon EF ke Fujifilm X" atau "nakas Scandinavian 350 mm"), model bahasa membalas dengan **Pangrupa Modeling Script (`.pgs`)** parametrik, lalu Pangrupa membangun dan memeriksa bentuk padat tersebut langsung di dalam proses memakai lapisan geometri Swift dan kernel CSG **Manifold v3.5.5** (C++17) yang dibundel. Setelah memeriksa hasilnya di tampilan 3D interaktif, Anda dapat mengekspor berkas **STL**, **3MF**, **STEP**, **GLB**, dan skrip `.pgs` aslinya.

Seluruh proses berjalan secara lokal tanpa aplikasi CAD tambahan dan tanpa subproses pekerja. Lalu lintas jaringan hanya dikirim ke penyedia model bahasa (LLM) pilihan Anda, agen ACP yang dikonfigurasi, atau tautan referensi yang Anda tempelkan di pesan.

## Cara kerja

1. **Jelaskan komponen.** Tulis ukuran dan fungsi komponen di panel percakapan. Bila perlu, lampirkan foto, berkas STL lama untuk rekayasa balik, atau tautan referensi HTML maupun PDF.
2. **Buat skrip parametrik.** Model bahasa membalas dengan penjelasan singkat beserta satu blok kode `pgs`.
3. **Bangun dan periksa.** Skrip melewati pemeriksaan statis, lalu berjalan di interpreter terbatas dan kernel geometri berbasis Manifold untuk menghasilkan berkas STL, 3MF, STEP, dan GLB. Bila pembangunan gagal, pesan galat dikirim kembali ke model untuk perbaikan otomatis sesuai batas putaran yang diatur.
4. **Periksa dan ekspor.** Putar, geser, dan perbesar model di tampilan 3D, tinjau dimensi, volume, jumlah segitiga, status *watertight*, serta pemeriksaan kelayakan cetak. Setelah sesuai, unduh berkas yang Anda perlukan atau minta perubahan lanjutan.

## Tangkapan layar

| Percakapan dengan hasil jadi | Model jadi dan panel ekspor |
|---|---|
| ![Percakapan dengan hasil jadi](docs/screenshots/chat.png) | ![Model jadi dan panel ekspor](docs/screenshots/model.png) |
| **Ruang kerja kosong** | **Proses sedang berjalan** |
| ![Ruang kerja kosong](docs/screenshots/empty.png) | ![Proses sedang berjalan](docs/screenshots/running.png) |
| **Garis panduan presisi** | **Pengaturan** |
| ![Garis panduan presisi](docs/screenshots/guides.png) | ![Pengaturan](docs/screenshots/settings.png) |
| **Penyedia ACP** | **Jendela sempit** |
| ![Pengaturan dengan penyedia ACP](docs/screenshots/acp.png) | ![Tata letak sempit](docs/screenshots/narrow.png) |
| **Tema terang** | **Tema gelap** |
| ![Tema terang](docs/screenshots/light.png) | ![Tema gelap](docs/screenshots/dark.png) |
| **Perbaikan otomatis setelah skrip gagal** | **Pengaturan tersimpan** |
| ![Hasil perbaikan otomatis](docs/screenshots/repaired.png) | ![Pengaturan setelah disimpan](docs/screenshots/saved.png) |

Kedua belas tangkapan layar tersebut diambil langsung dari aplikasi desktop hasil kompilasi memakai `Packaging/visual-check.sh` di Linux. Skrip yang sama menyimpan rangkaian lengkap tangkapan layar keadaan dan interaksi ke `Packaging/out/visual/`.

## Fitur utama

- **Ruang kerja pemodelan lewat percakapan.** Riwayat percakapan disimpan per komponen, jadi revisi seperti "buat lebih tinggi 10 mm" cukup ditulis dalam satu pesan singkat. Pesan panjang terbungkus rapi dan kotak tulis otomatis memanjang untuk beberapa baris.
- **Bahasa skrip parametrik (`.pgs`).**
  - Bentuk padat: `Box`, `ChamferedBox`, `RoundedBox`, `Cylinder`, `Cone`, `Sphere`, `Torus`, `Wedge`.
  - Profil 2D: `Rectangle`, `RoundedRectangle`, `Circle`, `Ellipse`, `Slot`, `RegularPolygon`, `Polygon`, lengkap dengan operasi sketsa `.filleted(...)` dan `.chamfered(...)`.
  - Operasi pemodelan: `extrude`, `revolve`, `sweep`, `thread`, dan operasi boolean `+`, `-`, `&` yang dijalankan Manifold v3.5.5 di dalam proses.
  - Transformasi dan kueri: `.translated`, `.rotated`, `.scaled`, `.mirrored`, `.baseAtZ`, `.centered`, `.bounds`, `.size`, `.volume`.
  - Satuan milimeter, sumbu Z ke atas, variabel parametrik, perulangan, percabangan, dan fungsi.
- **Perangkat cetak 3D dan verifikasi.** Validasi skrip statis sebelum eksekusi, statistik *mesh* sesudah dibangun (kotak pembatas, volume, luas permukaan, jumlah segitiga, jumlah bodi, status *watertight*), pemeriksaan kelayakan cetak di inspektor, serta ekspor **3MF** bawaan bersama **STL**, **STEP**, **GLB**, dan **`.pgs`**.
- **Tampilan 3D berbasis GPU.** Memakai OpenGL 3.3 / OpenGL ES 3.0 (Wayland) dengan MSAA hingga 4x dan perpindahan otomatis ke perender CPU bila inisialisasi OpenGL gagal. Kendali kamera VSync mendukung klik-kiri atau klik-tengah untuk *orbit*, klik-kanan atau Shift+seret untuk *pan*, gulir untuk *zoom*, dan tombol Fit untuk mengembalikan sudut pandang.
- **Gaya tampilan dan proyeksi kamera.** Pilihan gaya permukaan (Shaded, Monochrome, Hidden Line, Wireframe), mode tepi (X-Ray, Back Edges), dan proyeksi kamera (Perspective, Parallel, Two-Point Perspective).
- **Garis panduan presisi.** Fungsi `ruler(...)`, `guideBox(...)`, `guideLine(...)`, dan `dimensions()` menggambar garis ukuran bergaya SketchUp secara kontinu di GPU dengan label tegak dan garis penunjuk. Garis panduan ini hanya muncul di layar dan tidak ikut masuk ke berkas STL, 3MF, STEP, atau GLB.
- **Perbaikan otomatis.** Saat pembangunan gagal, galat dikembalikan ke model bahasa untuk diperbaiki ulang sesuai batas putaran perbaikan dan batas waktu giliran.
- **Rekayasa balik STL.** Lampirkan berkas STL (maksimal 20 MB) untuk dianalisis secara lokal: potongan melintang, kotak pembatas, volume, dan empat tampilan ortografik diserahkan ke model agar dapat dibangun ulang dalam kode parametrik.
- **Lampiran multimodal.** Lampirkan foto lewat pemilih berkas, `Ctrl+V`, atau seret-dan-lepas (dikonversi ke JPEG dengan sisi terpanjang 1280 px, maksimal 2 foto per giliran, 4 MB per foto, dan 8 MB total per giliran). Tautan halaman HTML dan PDF diekstraksi sebagai teks di komputer Anda lalu disertakan ke pesan.
- **Empat penyedia LLM.** Mendukung OpenAI Chat Completions (`openai`), OpenAI Responses API (`openai-responses`), Anthropic Messages API (`anthropic`), dan Agent Client Protocol (`acp`) lewat stdio dengan profil agen tersimpan (bawaan awal `agy acp --stdio`), dilengkapi pengujian dukungan gambar yang dicatat di `vision_capabilities.json`.
- **CLI tanpa antarmuka grafis (`pangrupa-cli`).** Menjalankan mesin pemodelan dan penyimpanan ruang kerja yang sama dari terminal atau skrip tanpa ketergantungan GUI.
- **Penyimpanan lokal.** Komponen, riwayat percakapan, model hasil ekspor, dan pengaturan tersimpan di satu folder di komputer Anda.

## Pemasangan

Pilih paket instalasi sesuai sistem operasi Anda. Setiap pemasang sudah mencakup pustaka yang diperlukan tanpa berkas *environment* tambahan.

| Sistem operasi | Berkas paket | Langkah pemasangan |
|---|---|---|
| Linux | `Pangrupa-<version>-x86_64.AppImage` | Beri izin eksekusi, lalu jalankan langsung. |
| Linux (Debian, Ubuntu) | `pangrupa_<version>_amd64.deb` | Pasang lewat pusat aplikasi atau jalankan `sudo apt install ./pangrupa_<version>_amd64.deb`. |
| Linux (umum) | `Pangrupa-<version>-linux-x86_64.tar.gz` | Ekstrak arsip, jalankan `bin/pangrupa`, lalu jalankan `./install-desktop-entry.sh` bila ingin menambahkan pintasan menu. |
| macOS 14+ | `Pangrupa-<version>.dmg` | Buka berkas, seret Pangrupa ke Applications, lalu jalankan. |
| Windows 10/11 | `Pangrupa-<version>-windows-x64.zip` | Ekstrak arsip, jalankan `Install Pangrupa.cmd`, lalu buka dari menu Start. |

**Prasyarat opsional khusus ACP.** Penyedia `acp` berkomunikasi lewat stdio dengan CLI agen Agent Client Protocol eksternal yang sudah terpasang dan masuk akun di komputer Anda (profil bawaan awal memakai `agy acp --stdio`). Pangrupa tidak menyertakan agen, *runtime* model, maupun kunci API.

**Catatan *runtime*.** Aplikasi desktop Linux menggambar jendela dengan GTK 4 (`libgtk-4-1`) yang tersedia di GNOME 42+ dan desktop Linux modern. Versi Windows memakai WinUI 3 dan membutuhkan Microsoft Windows App Runtime. `pangrupa-cli` tidak memiliki ketergantungan GUI.

### Membangun dari kode sumber

Anda membutuhkan Swift 5.10 atau yang lebih baru (dikembangkan dengan Swift 6.4) dan kompiler C++17 (`clang`) untuk kernel Manifold. Di Linux, pasang pula *header* pengembangan GTK 4 dan OpenGL:

```sh
# Debian / Ubuntu
sudo apt install libgtk-4-dev libgl-dev clang

git clone <repository-url> pangrupa && cd pangrupa
swift build -c release --product pangrupa        # aplikasi desktop
swift build -c release --product pangrupa-cli    # CLI tanpa GUI
.build/release/pangrupa
```

Untuk membuat paket instalasi tiap platform:

```sh
./Packaging/linux/build-appimage.sh          # AppImage + .deb + .tar.gz di Packaging/out/
./Packaging/macos/build-dmg.sh               # Pangrupa.app + .dmg di Packaging/out/
pwsh -File Packaging/windows/build-zip.ps1   # Pangrupa-<version>-windows-x64.zip
```

Rincian isi setiap paket ada di [Packaging/README.md](Packaging/README.md).

## Pengaturan awal

Secara bawaan, penyedia disetel ke `openai` tanpa kunci API. Buka **Settings** (ikon roda gigi di bawah panel komponen) untuk mengatur beberapa pilihan berikut:

1. Pilih penyedia (`provider`) antara `openai`, `openai-responses`, `anthropic`, atau `acp`.
2. Isi kunci API (`apiKey`) bila Anda memakai salah satu dari tiga penyedia HTTP API. Kunci disimpan di berkas JSON pengaturan lokal dengan izin akses khusus pemilik dan tidak pernah ditampilkan kembali.
3. Tentukan model pada `textModel` (bawaan `gpt-4.1`) untuk menangani seluruh giliran, termasuk gambar. Bila model utama belum mendukung gambar, aktifkan model visi terpisah lewat `separateVisionModel` dan `visionModel`.
4. Kosongkan `baseURL` agar memakai alamat bawaan penyedia, atau arahkan ke *gateway* yang Anda kelola sendiri.
5. Sesuaikan batas waktu permintaan, batas token keluaran, jumlah putaran perbaikan otomatis, batas waktu giliran, batas waktu mesin geometri, serta pilihan perender 3D GPU atau CPU (Linux).

**Pemeriksaan dukungan gambar.** Layar pengaturan mencatat apakah model mendukung gambar dalam tiga status: didukung, tidak didukung, atau belum diketahui. Hasilnya disimpan di `vision_capabilities.json` memakai *hash* alamat *endpoint*, tanpa menyimpan kunci API. **Check metadata** membaca metadata penyedia atau *handshake* ACP. **Test with image** meminta konfirmasi terlebih dahulu, lalu mengirim satu gambar uji sintetis dengan pertanyaan tetap tanpa menyentuh foto Anda.

**Pemakaian ACP.** Penyedia `acp` berbicara melalui Agent Client Protocol lewat stdio ke profil agen yang tersimpan (id, nama tampil, perintah, argumen, dan model opsional) tanpa memerlukan kunci API maupun *base URL*. Profil bawaan awal menjalankan `agy acp --stdio`; profil lain dapat ditambahkan di Settings dan diganti lewat `pangrupa-cli settings set acpAgent <id>`.

Perubahan pengaturan langsung berlaku pada giliran berikutnya tanpa mulai ulang aplikasi. Tersedia dua variabel *environment* opsional untuk kebutuhan pengembangan: `PANGRUPA_API_KEY` (cadangan bila kunci di Settings kosong) dan `PANGRUPA_DATA_DIR` (mengubah lokasi direktori data).

## Antarmuka baris perintah

`pangrupa-cli` menjalankan mesin dan penyimpanan ruang kerja yang sama tanpa jendela desktop. Setiap subperintah menyediakan `--help`, dan perintah laporan mendukung `--json`.

```console
$ pangrupa-cli run examples/scandi-nightstand.pgs --out build/
scandi-nightstand — 724 triangles
  bbox    350 x 300 x 550 mm
  volume  10157223.631 mm³
  engine  76 ms
  wrote   5 files in /path/to/pangrupa/build

  stl   /path/to/pangrupa/build/model.stl
  step  /path/to/pangrupa/build/model.step
  glb   /path/to/pangrupa/build/model.glb
  3mf   /path/to/pangrupa/build/model.3mf
  pgs   /path/to/pangrupa/build/model.pgs
```

Untuk mencoba alur percakapan secara luring tanpa kunci API dan tanpa jaringan, tambahkan `--offline-demo`:

```console
$ pangrupa-cli ask "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm" --out build/ --offline-demo
```

Hapus opsi `--offline-demo` bila Anda ingin mengirim permintaan ke penyedia yang aktif.

| Perintah | Fungsi |
|---|---|
| `run <script.pgs> [--out DIR] [--name NAME] [--stdin]` | Membangun skrip dan menulis `model.stl`, `model.step`, `model.glb`, `model.3mf`, dan `model.pgs`. |
| `ask "<prompt>" [--out DIR] [--session ID \| --new]` | Menjalankan satu giliran percakapan penuh melalui ruang kerja. Mendukung `--offline-demo` dan `--json`. |
| `profile <file.stl> [--json]` | Menganalisis berkas STL dan menampilkan statistik *mesh* serta blok teks untuk model. |
| `render <script.pgs\|file.stl> --out preview.png [--ortho DIR]` | Merender pratinjau PNG, opsional dengan empat tampilan ortografik. |
| `sessions [--json]`, `show <session-id> [--json]` | Memeriksa daftar dan detail komponen di ruang kerja. |
| `settings [show]`, `settings set <key> <value>` | Membaca atau mengubah pengaturan (`provider`, `baseURL`, `apiKey`, `textModel`, `visionModel`, `separateVisionModel`, `timeoutSeconds`, `maxTokens`, `repairMaxRounds`, `turnBudgetSeconds`, `execTimeoutSeconds`, `maxSTLMB`, `acpAgentId`). Profil agen dikelola di aplikasi desktop. |
| `doctor` | Menampilkan versi, lokasi berkas, status konfigurasi, dan batas eksekusi skrip. |

`pangrupa-bundle` adalah alat bantu saat proses rilis untuk menghasilkan ikon, berkas `.desktop`, dan `Info.plist`. Panduannya ada di [Packaging/README.md](Packaging/README.md).

## Bahasa skrip pemodelan

Skrip `.pgs` memakai satuan milimeter dengan sumbu Z ke atas. Objek akhir selalu disimpan di variabel `part`:

```pgs
// Minimalist Scandinavian nightstand — 350 x 300 x 550 mm, open 3-tier shelves and angled tapered legs.
let width = 350
let depth = 300
let height = 550
let thickness = 18
let legHeight = 100
let bodyHeight = height - legHeight
let shelfWidth = width - 2 * thickness
let shelfInset = 2

let panel = Box(thickness, depth, bodyHeight)
let panelX = (width - thickness) / 2
let panelZ = legHeight + bodyHeight / 2
let leftPanel = panel.translated(x: -panelX, z: panelZ)
let rightPanel = panel.translated(x: panelX, z: panelZ)

let shelf = Box(shelfWidth + 2, depth - shelfInset * 2, thickness)
let bottomShelf = shelf.translated(z: legHeight + thickness / 2 + 1)
let midShelf = shelf.translated(z: legHeight + bodyHeight / 2)
let topShelf = shelf.translated(z: height - thickness / 2 - 1)
let body = leftPanel + bottomShelf + rightPanel + midShelf + topShelf

let tilt = 9
let baseLeg = Cone(bottomRadius: 10, topRadius: 19, height: 114, segments: 40)
let angledLeg = baseLeg.rotated(y: -tilt)
    .rotated(x: tilt)
    .translated(x: width / 2 - 40, y: depth / 2 - 40, z: 51)
let floorClip = Box(width + 40, depth + 40, 130).translated(z: 65)
let leg1 = angledLeg & floorClip
let leg2 = leg1.mirrored(axis: "x")
let leg3 = leg1.mirrored(axis: "y")
let leg4 = leg2.mirrored(axis: "y")

let part = (body + leg1 + leg2 + leg3 + leg4).baseAtZ()
```

Spesifikasi bahasa, daftar fungsi bawaan, argumen opsional, pesan galat, dan batas eksekusi tercantum di [docs/script-language.md](docs/script-language.md). Contoh lengkap tersedia di [examples/scandi-nightstand.pgs](examples/scandi-nightstand.pgs), [examples/lens-adapter.pgs](examples/lens-adapter.pgs), [examples/name-tag.pgs](examples/name-tag.pgs), dan [examples/study-desk.pgs](examples/study-desk.pgs).

## Arsitektur

Seluruh kode tersusun dalam satu paket Swift dengan grafik ketergantungan tanpa siklus. Lapisan geometri tidak bergantung pada UI maupun LLM, dan mesin inti tidak bergantung pada UI.

| Target | Tanggung jawab |
|---|---|
| `CManifold` | Kernel CSG C++17 Manifold v3.5.5 beserta jembatan C yang dikompilasi di dalam proses. |
| `COpenGL` | Peta modul sistem untuk menautkan OpenGL di Linux (`pkg-config gl`). |
| `PangrupaGeometry` | Kernel CAD: vektor, *mesh*, primitif (termasuk `ChamferedBox` dan `RoundedBox`), sketsa 2D dengan *fillet* dan *chamfer*, boolean CSG berbasis Manifold, pengekspor STL/3MF/STEP/GLB, penyandi PNG murni Swift, peraster CPU, dan penganalisis *mesh*. |
| `PangrupaScript` | Bahasa pemodelan: *lexer*, *parser*, pemeriksa statis, interpreter terbatas, dan fungsi bawaan. |
| `PangrupaCore` | Mesin aplikasi: pengaturan dan validasi, penyimpanan jurnal *append-only*, fasad ruang kerja, alur giliran, putaran perbaikan, ekstraksi teks PDF, tembolok dukungan gambar, dan klien LLM/ACP. |
| `PangrupaDesign` | Token desain, tema terang dan gelap, tipografi (huruf Inter bawaan), metrik, dan lambang aplikasi. |
| `PangrupaUI` | Lapisan antarmuka SwiftCrossUI (GTK 4 di Linux, WinUI 3 di Windows, AppKit di macOS), tampilan OpenGL 3.3 / OpenGL ES 3.0, garis panduan GPU, panel percakapan, inspektor, dan layar pengaturan. |
| `PangrupaCLIKit` | Pustaka pembantu murni Swift untuk parsing argumen CLI, pemformatan terminal, pemetaan kunci pengaturan, dan pembuat aset rilis. |
| `pangrupa` | Berkas eksekusi aplikasi desktop. |
| `pangrupa-cli` | Berkas eksekusi CLI tanpa antarmuka grafis. |
| `pangrupa-bundle` | Alat pembentuk aset rilis saat kompilasi. |

Antarmuka memakai empat warna utama hangat untuk tema terang (bawaan) maupun gelap: pasir (`#E4E0E1`), linen (`#D6C0B3`), espreso (`#493628`), dan tanah liat (`#AB886D`).

Dokumentasi teknis tambahan tersedia di [docs/core.md](docs/core.md), [docs/geometry.md](docs/geometry.md), [docs/rendering.md](docs/rendering.md), [docs/design.md](docs/design.md), dan [docs/ux.md](docs/ux.md).

## Keamanan dan batasan

- **Tanpa akses I/O pada skrip.** Skrip `.pgs` tidak dapat membaca berkas, mengakses jaringan, membaca jam sistem, atau membuat angka acak. Perintah `import`, `open`, `eval`, `exec`, dan `random` ditolak oleh pemeriksa statis.
- **Eksekusi terbatas.** Batas bawaan mencakup maksimal 20.000 karakter kode sumber, 2.000.000 langkah interpreter, 200.000 iterasi perulangan, kedalaman panggilan 64, kedalaman evaluasi 600, dan batas waktu 60 detik (`execTimeoutSeconds`).
- **Giliran terbatas.** Perbaikan otomatis berhenti setelah `repairMaxRounds` (bawaan 3) atau saat `turnBudgetSeconds` (bawaan 900 detik) habis. Hanya satu giliran yang berjalan pada tiap komponen dalam satu waktu.
- **Pembatalan aman.** Tombol **Stop** menghentikan permintaan yang sedang berjalan tanpa memulai putaran perbaikan baru dan tanpa menimpa model valid terakhir.
- **Validasi lampiran dan penyamaran rahasia.** Foto dan STL yang diunggah diperiksa ukuran, format, dan jenisnya (`maxSTLMB`, bawaan 20 MB). *Data URL* disamarkan dari pesan galat dan kunci API tidak pernah dicetak ke layar.

## Lokasi data

| Data | Linux | macOS | Windows |
|---|---|---|---|
| Pengaturan | `~/.config/pangrupa/settings.json` | `~/Library/Application Support/Pangrupa/settings.json` | `%APPDATA%\Pangrupa\settings.json` |
| Komponen dan model | `~/.config/pangrupa/data/` | `~/Library/Application Support/Pangrupa/data/` | `%APPDATA%\Pangrupa\data\` |

Di dalam direktori data tersimpan `journal.jsonl` (catatan percakapan dan komponen bersifat *append-only*), `owner.txt` (identitas instalasi lokal), `models/<owner>/<model>/` (berisi `model.stl`, `model.3mf`, `model.step`, `model.glb`, dan `model.pgs`), serta `vision_capabilities.json` (tembolok hasil pemeriksaan dukungan gambar berdasarkan *hash* alamat *endpoint*).

## Pengembangan

```sh
swift build                  # kompilasi mode debug
swift build -c release       # kompilasi mode rilis
swift test                   # menjalankan seluruh pengujian
swift run pangrupa-cli doctor
swift run pangrupa-cli run examples/scandi-nightstand.pgs --out build/
swift run pangrupa-cli ask "a minimalist Scandinavian nightstand, 350 x 300 x 550 mm" --offline-demo
swift run pangrupa-cli profile build/model.stl
swift run pangrupa-cli render examples/scandi-nightstand.pgs --out build/preview.png --ortho build/views
```

Flag demo dan pratinjau untuk aplikasi desktop:

```sh
swift run pangrupa --demo
swift run pangrupa --preview model
swift run pangrupa --preview chat --reduce-motion
```

Flag `--preview` menerima `empty`, `chat`, `model`, `running`, `guides`, `settings`, `acp`, `narrow`, `error`, `repaired`, `attach`, `photo`, `busy`, `saved`, `light`, atau `dark`. Jalankan `Packaging/visual-check.sh` di Linux untuk menangkap dan memeriksa seluruh tangkapan layar.

## Kredit dan pustaka

### Proyek rujukan utama

Pangrupa dibuat berdasarkan **[mnft](https://github.com/nanassound/mnft)** karya [Nanas Sound](https://www.nanas.ee) yang berlisensi **Apache License 2.0**. Alur kerja *chat-to-CAD*, rancangan klien multi-penyedia LLM, alur giliran beserta perbaikan otomatis, penyimpanan berbasis jurnal, dan alur rekayasa balik STL berasal dari `mnft`.

### Pustaka inti dan langsung

| Pustaka | Versi | Peran | Lisensi |
|---|---|---|---|
| [Manifold](https://github.com/elalish/manifold) | 3.5.5 (dibundel di `Sources/CManifold`) | Kernel geometri CSG C++17 di dalam proses | [Apache License 2.0](Sources/CManifold/manifold/LICENSE) |
| [SwiftCrossUI](https://github.com/moreSwift/swift-cross-ui) | 0.11.0 | Kerangka antarmuka Swift deklaratif lintas platform | MIT License |
| [swift-image-formats](https://github.com/stackotter/swift-image-formats) | 0.6.1 | Penyandian dan pembacaan bitmap gambar untuk antarmuka | MIT License |
| [AndroidKit](https://github.com/moreSwift/AndroidKit) | 0.8.1 | Disematkan untuk resolusi dependensi SwiftCrossUI lintas platform | MIT License |
| [swift-android-native](https://github.com/swift-android-sdk/swift-android-native) | 2.0.1 | Disematkan untuk resolusi dependensi SwiftCrossUI lintas platform | Apache License 2.0 |

### Pustaka sistem dan platform

| Pustaka / kerangka kerja | Peran | Lisensi |
|---|---|---|
| [GTK 4](https://www.gtk.org/) (`libgtk-4`) | Perangkat antarmuka desktop Linux (lewat `GtkBackend` SwiftCrossUI) | LGPL-2.1-or-later |
| [Cairo](https://www.cairographics.org/) (`libcairo`) | Grafis 2D dan perenderan teks di Linux | LGPL-2.1-or-later / MPL-1.1 |
| OpenGL / OpenGL ES 3.0 (`COpenGL` / `libGL`) | Tampilan 3D berbasis perangkat keras di Linux (X11 dan Wayland) | Pustaka platform |
| AppKit (macOS) dan WinUI 3 / Windows App Runtime (Windows) | *Backend* antarmuka bawaan lewat SwiftCrossUI | Kerangka platform |

### Tipografi dan ikon yang dibundel

| Aset | Peran | Lisensi |
|---|---|---|
| [Inter](https://github.com/rsms/inter) | Huruf antarmuka bawaan | [SIL Open Font License 1.1](Sources/PangrupaDesign/Resources/Fonts/OFL.txt) |
| [Hugeicons](https://hugeicons.com/) | Ikon antarmuka bawaan | [MIT License](Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt) |

<details>
<summary>Dependensi transitif Swift Package (20)</summary>

| Paket | Versi | Lisensi |
|---|---|---|
| [libjpegturbo](https://github.com/stackotter/libjpegturbo) | 0.1.4 | MIT License |
| [libpng](https://github.com/the-swift-collective/libpng) | 1.6.46 | PNG Reference Library License v2 |
| [libwebp](https://github.com/the-swift-collective/libwebp) | 1.4.2 | BSD 3-Clause License |
| [swift-argument-parser](https://github.com/apple/swift-argument-parser) | 1.8.2 | Apache License 2.0 |
| [swift-collections](https://github.com/apple/swift-collections) | 1.7.8 | Apache License 2.0 |
| [swift-issue-reporting](https://github.com/pointfreeco/swift-issue-reporting) | 2.1.2 | MIT License |
| [swift-java](https://github.com/stackotter/swift-java) | 0.5.1 | Apache License 2.0 |
| [swift-java-jni-core](https://github.com/swiftlang/swift-java-jni-core) | 0.5.1 | Apache License 2.0 |
| [SwiftJavaLang](https://github.com/stackotter/SwiftJavaLang) | 0.3.0 | MIT License |
| [SwiftKotlin](https://github.com/stackotter/SwiftKotlin) | 0.3.0 | MIT License |
| [swift-log](https://github.com/apple/swift-log) | 1.18.0 | Apache License 2.0 |
| [swift-macro-toolkit](https://github.com/stackotter/swift-macro-toolkit) | 0.9.0 | Apache License 2.0 |
| [swift-mutex](https://github.com/swhitty/swift-mutex) | 0.0.6 | MIT License |
| [swift-observation-polyfill](https://github.com/moreSwift/swift-observation-polyfill) | 0.1.1 | MIT License |
| [swift-subprocess](https://github.com/swiftlang/swift-subprocess) | 0.5.0 | Apache License 2.0 |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | Apache License 2.0 |
| [swift-system](https://github.com/apple/swift-system) | 1.9.1 | Apache License 2.0 |
| [swift-winui](https://github.com/moreSwift/swift-winui) | 0.2.2 | BSD 3-Clause License |
| [xctest-dynamic-overlay](https://github.com/pointfreeco/xctest-dynamic-overlay) | 1.13.1 | MIT License |
| [zlib](https://github.com/the-swift-collective/zlib) | 1.3.3 | zlib License |

</details>

## Lisensi

Pangrupa dirilis dengan **[Lisensi MIT](LICENSE)**.

Proyek ini dikembangkan berdasarkan [mnft](https://github.com/nanassound/mnft) (Apache License 2.0) dan menyertakan komponen pihak ketiga dengan lisensinya masing-masing: [Manifold](Sources/CManifold/manifold/LICENSE) (Apache License 2.0), [Inter](Sources/PangrupaDesign/Resources/Fonts/OFL.txt) (SIL Open Font License 1.1), dan [Hugeicons](Sources/PangrupaDesign/Resources/Hugeicons-LICENSE.txt) (MIT License). Rincian atribusi tersedia di [NOTICE](NOTICE).
