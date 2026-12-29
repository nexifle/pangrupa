# Fase 0: arsitektur Swift dan acuan teknis

**Mode B dapat memakai mesin CAD dan `Workspace` tanpa SwiftCrossUI.** Sebelum CLI dan server menulis proyek yang sama, keduanya perlu menyepakati cara mengunci data dan melaporkan kegagalan simpan. Audit ini memisahkan kondisi kode saat ini dari usulan untuk [tahap berikutnya](migrasi-web-local.md).

## Batas modul saat ini

Arah `X → Y` berarti X bergantung pada Y. Sumber: [Package.swift](../Package.swift) dan berkas di bawah `Sources/`.

| Jalur | Yang dapat dipakai kembali | Batas migrasi |
|---|---|---|
| `PangrupaScript → PangrupaGeometry → CManifold` | `ScriptEngine.check/run`, `MeshRaster`, profil mesh, ekspor STL, STEP, GLB, dan 3MF | [CSG.perform](../Sources/PangrupaGeometry/CSG.swift#L615) mencoba Manifold C++17 dahulu, lalu BSP Swift. Untuk A, pisahkan impor C native dari penghubung WASM di `prototypes/wasm-csg/`. Pertahankan satuan mm, sumbu Z ke atas, dan pesan galat skrip. |
| `PangrupaCore → PangrupaScript + PangrupaGeometry` | [Workspace](../Sources/PangrupaCore/Workspace.swift#L79) menghubungkan jurnal, pengaturan, `TurnRunner`, transport HTTP, dan ACP. [ScriptCadEngine](../Sources/PangrupaCore/Engine.swift#L109) mengeksekusi skrip tanpa AI. | `EngineRun.mesh` hanya berisi `MeshFigures`. Ambil mesh tampilan dari hasil `ScriptEngine.run` sebelum ekspor agar tidak mengeksekusi skrip dua kali. Jalankan CAD di luar utas layanan HTTP. Jangan bawa proses ACP atau sistem berkas native ke A. |
| `pangrupa → PangrupaUI` | [AppModel](../Sources/PangrupaUI/AppModel.swift) menjadi acuan perilaku panel, kamera, dan interaksi. | [Titik masuk desktop](../Sources/pangrupa/main.swift) memakai SwiftCrossUI dan DefaultBackend. UI memakai ImageFormats serta GTK, COpenGL, dan Cairo di Linux. Jangan impor UI ke server. Pertahankan pin Android dan dependensi desktop hingga tahap 7, termasuk uji demo yang mengimpor `pangrupa`. |
| `pangrupa-cli` dan `pangrupa-bundle → PangrupaCLIKit → PangrupaDesign → PangrupaGeometry` | Pengurai argumen, kontrak JSON, pemetaan pengaturan, dan [ikon rilis](../Sources/PangrupaCLIKit/BundleAssets.swift) tidak memerlukan SwiftCrossUI. | CLIKit juga memakai Core, Script, dan Geometry. Pertahankan token, lisensi, dan uji desain. `pangrupa-bundle` hanya untuk pengemasan. |

## Satu biner untuk Mode B

1. Gunakan nama sementara `pangrupa-local` selama desktop lama masih bernama `pangrupa`. Batasi impor Hummingbird pada `PangrupaServer`. Panggil Core langsung dari layanan HTTP. [Commands.swift](../Sources/pangrupa-cli/Commands.swift#L54) mengatur keluaran terminal dan menunggu `ask` dengan semafor, sehingga tidak cocok sebagai penangan HTTP. `LLMClient.swift:143` masih memakai `data(for:)` untuk seluruh respons. Uji pemisahan SSE antarblok sebelum menjanjikan balasan bertahap.
2. Pindahkan logika perintah, bantuan, dan demo luring dari `Sources/pangrupa-cli/` ke modul bersama. Pilih jalur berdasarkan nama pemanggilan dan argumen **sebelum** membuka UI. `pangrupa` tanpa argumen membuka server lokal dan ikon tray. Subperintah, bantuan, dan argumen salah tetap di terminal. Tautan `pangrupa-cli` tanpa argumen harus tetap menulis bantuan ke `stderr` dan keluar dengan kode 2.
3. `resources: [.copy("Resources")]` masih menghasilkan bundel pendamping. Ganti akses `Bundle.module` di [Prompts.swift](../Sources/PangrupaCore/Prompts.swift#L269) dan [Typography.swift](../Sources/PangrupaDesign/Typography.swift#L113) yang diperlukan B dengan aset tertanam, termasuk hasil kompilasi React Local. Salin hanya biner ke direktori kosong. Uji UI luring, prompt, fon, dan delapan subperintah dengan server aktif maupun mati. Bandingkan JSON, `stdout`, `stderr`, kode keluar, dan ekspor. Ulangi CLI tanpa sesi grafis. Dukungan Windows perlu pembuktian, terutama operasi POSIX di `Settings.swift` dan `JournalStore.swift`.

## Risiko yang harus diuji sebelum akses bersama

Temuan berikut berasal dari pembacaan kode. Skenario kegagalan belum direproduksi. Semua rujukan di bawah mengacu ke `Sources/PangrupaCore/`.

| Risiko | Tindakan dan bukti yang diperlukan |
|---|---|
| **Kehilangan data antarproses.** `JournalStore.swift:75–117,503–519` memakai `NSLock` per objek, memuat indeks saat dibuka, dan mengganti berkas saat pemadatan. Proses lain bisa tetap menulis ke berkas lama. Penulisan atomik `Settings.swift:589` tidak melindungi rangkaian baca–ubah–simpan. | Pakai kunci antarproses pada berkas terpisah yang tetap ada. Muat ulang indeks, buka ulang jurnal, dan periksa revisi sebelum menulis. Lindungi juga pembuatan `owner.txt` dan pembaruan pengaturan. Pisahkan salinan data UI lama. Paksa pemadatan saat CLI dan server bergantian menulis, lalu buka ulang dan cocokkan semua ID, pesan, model, serta pengaturan. |
| **Laporan simpan keliru.** `JournalStore.swift:440–465` mengabaikan kegagalan `write` dan `fsync` tetapi menaikkan penghitung baris. `Workspace.swift:89–93,149–160` dapat beralih ke jurnal dalam memori atau mengabaikan galat simpan pengaturan. | Teruskan galat ke pemanggil. Uji disk penuh, izin ditolak, dan tulisan parsial. Pastikan UI dan CLI tidak melaporkan sukses sebelum data tersimpan. |
| **Pembatalan saat hasil disimpan.** `TurnPipeline.swift:188–215,255–267` membatasi satu giliran per sesi dalam satu `TurnRunner`. Pembatalan setelah pemeriksaan terakhir dapat membiarkan `persist` berjalan tetapi menahan `turnDone`. | Tetapkan satu titik keputusan antara batal dan simpan. Hentikan sementara eksekusi dalam uji tepat sebelum dan sesudah titik itu. Cocokkan satu status akhir per ID pekerjaan dengan jurnal dan berkas. Saat tab tersambung lagi, lanjutkan dari nomor peristiwa terakhir tanpa mengirim ulang prompt. |
| **Kredensial dan akses lokal.** `Settings.swift:224,589–605` menyimpan `api_key` dalam JSON berizin `0600` dan memakai `PANGRUPA_API_KEY` bila kunci kosong. `ACPClient.swift:126–142` dapat mewarisi lingkungan induk. | Dengan persetujuan pengguna, pindahkan kunci ke penyimpanan aman sistem dan verifikasi sebelum menghapus nilai lama. Jika gagal, pertahankan sumber dan tawarkan sesi saja. Batasi variabel lingkungan ACP. Uji dengan kunci tiruan: nilai tidak boleh muncul di respons, log, laporan CLI, atau ekspor. Validasi sesi, `Host`, dan `Origin` pada HTTP dan WebSocket. Gunakan [modelFileURL](../Sources/PangrupaCore/Workspace.swift#L221) dan tolak tautan simbolis yang keluar dari proyek. |

## Bukti acuan Linux, 29 Desember 2026

Arsip lokal: `~/.pangrupa-sup/fase-0-20261229-1326/`. `versions.txt`, `sources.sha256`, dan `preexisting.patch` mencatat revisi `e9e3bc8` beserta perubahan STEP yang sudah ada. Lingkungan: Swift 6.4.4, Clang 21.0.0, GTK 4.22.4, Node.js 24.11.0, npm 11.17.0. Lihat [matriks paritas](fase-0-paritas.md) untuk bukti visual.

**Uji Swift gagal.** Enam ringkasan `All tests` dalam `test.log` mencatat 956 uji: 955 lulus, satu gagal. `swift test --skip-build --filter BuiltinTests.testThreadUnionedWithShankIsWatertight` mengulang kegagalan dengan kode keluar 1 (`thread-repro.log`). [Uji skrip](../Tests/PangrupaScriptTests/BuiltinTests.swift#L193) lolos pemeriksaan volume tetapi gagal pada `mesh.isWatertight` baris 200. [Uji geometri](../Tests/PangrupaGeometryTests/GeometryKernelTests.swift#L600) dengan dimensi berbeda dan ulir 16 segmen lulus.

**Diagnosis awal.** Pada STL hasil CLI dengan parameter uji (48 segmen, jari-jari batang dan akar ulir sama-sama 4 mm), 13 rusuk masing-masing muncul empat kali setelah pembulatan ke enam desimal. [Mesh.isWatertight](../Sources/PangrupaGeometry/Mesh.swift#L111) mensyaratkan dua kemunculan. Dua percobaan terpisah, mengurangi ulir menjadi 16 segmen atau mengubah jari-jari akar menjadi 3,99 mm, menghasilkan STL tertutup (`thread/*-stl.json`, `thread/edges.txt`). Periksa bidang berimpit dan penggabungan titik sebelum ekspor. Data STL belum membuktikan penyebab kegagalan pada mesh di memori.

CLI memakai `.build/debug/pangrupa-cli` dengan `HOME`, `TMPDIR`, dan `PANGRUPA_DATA_DIR` terpisah di `cli/`, tanpa `PANGRUPA_API_KEY`. Mengganti direktori data saja masih memungkinkan CLI membaca `settings.json` pengguna (`Settings.swift:503–543`).

| Perintah | Hasil terverifikasi | Bukti di `cli/` |
|---|---|---|
| `ask 'Buat bagian contoh' --offline-demo --json --out …` lalu `sessions --json` dari proses baru | Satu sesi, dua pesan, 724 segitiga, 350 × 300 × 550 mm. Kelima berkas salinan identik dengan berkas proyek. | `ask.json`, `sessions.json`, `data/`, `demo/` |
| `run examples/lens-adapter.pgs --json --out …` | 15.192 segitiga, 67,5 × 67,5 × 29,8 mm, volume 49.361,864 mm³. Skrip cocok dengan sumber. | `run.json`, `lens/` |

Kedua contoh memuat PGS, STL, STEP, GLB, dan 3MF. `input.sha256` mencatat biner dan skrip masukan. Jalankan `sha256sum -c files.sha256` dari `cli/` untuk memeriksa 20 berkas acuan. Ini belum menguji impor di aplikasi CAD lain.

**WASI.** `sdk.txt` mencatat daftar SDK global kosong, ID SDK terisolasi, dan SHA-256 arsip yang cocok dengan §0.1. Pada paket terpisah `Hello/`, `swift build` menghasilkan `Hello.wasm` (`build.log`), lalu `swift run` mencetak `Hello from WASI!` (`run.log`). Keduanya keluar dengan kode 0 meski Clang memperingatkan bahwa `-rdynamic` tidak terpakai dan `safeExec` melaporkan peringatan sinyal 32 dan 33. Perintah untuk mengulang dari `Hello/`:

```sh
sdk="$HOME/.pangrupa-sup/wasm-export"
swift sdk list --swift-sdks-path "$sdk"
swift build --swift-sdks-path "$sdk" --swift-sdk swift-6.4.4-RELEASE_wasm
swift run --swift-sdks-path "$sdk" --swift-sdk swift-6.4.4-RELEASE_wasm
```

Untuk prototipe lokal `prototypes/wasm-export/`, gunakan perbandingan terbaru di akhir `sdk.txt`. Keempat berkas kubus dari peramban identik dengan hasil native. STEP terbaru berukuran 4.814 bita dan memakai awalan `#` untuk setiap referensi pada 12 `POLY_LOOP`. Catatan gagal di `validation.log` lama mengacu ke berkas 4.786 bita.
