# API lokal Pangrupa v1

Paket uji Mode B berisi satu biner `pangrupa` untuk server dan CLI. Target SwiftPM tetap bernama `pangrupa-local` agar instalasi desktop lama tidak berubah. Di Linux, jalankan perintah ini dari akar repositori:

```sh
sh Packaging/build-local.sh release
sh Packaging/out/local/install-local.sh
Packaging/out/local/bin/pangrupa
```

Skrip pengemasan memasang dependensi dari `Web/package-lock.json`, menjalankan `npm run build:local`, lalu meminta SwiftPM menanam hasilnya beserta panduan pemodelan. Node.js hanya diperlukan saat membuat paket. Biner memakai pustaka sistem dan pustaka Swift yang sesuai dengan platformnya. `swift build --product pangrupa` tetap membuat aplikasi desktop lama meski `Web/dist/local` belum ada.

Tanpa argumen, `pangrupa` membuka peramban bawaan setelah server siap. Klik ikon di area notifikasi atau pilih **Open** untuk membuka tab baru. Jika ikon tidak muncul, gunakan **Quit** di pengaturan web.

Jika Anda menjalankan pintasan **Pangrupa** lagi, proses kedua meminta server yang memegang kunci ruang kerja untuk membuka tab baru. Pesan antarproses hanya berisi permintaan **Open**. Server membuka tautan yang sama selama masih berjalan. Port, kode, dan URL tidak melewati saluran ini.

- Linux dan macOS memakai pipa bernama `.open` dengan izin `0600`. Di Linux, ikon panel memakai GTK 3. Di GNOME Wayland, aktifkan ekstensi AppIndicator dan pasang `libayatana-appindicator3-1` (Ubuntu). Pilih **Open** untuk membuka tab baru atau **Quit** untuk menghentikan server. Di X11, Local mengutamakan panel XEmbed agar klik utama langsung membuka tab. Di macOS, aplikasi memakai ikon di bar menu dan menangani permintaan buka ulang dari sistem.
- Di Windows, `pangrupa.exe` memakai ikon area notifikasi Windows dan semafor bernama dalam sesi masuk pengguna. Nama semafor mengacu pada identitas direktori ruang kerja. Hanya akun pengguna tersebut yang mendapat izin untuk mengirim permintaan.

Integrasi macOS dan Windows masih memerlukan pengujian di masing-masing sistem.

Untuk skrip lama, `bin/pangrupa-cli` adalah tautan ke `bin/pangrupa`. Tanpa argumen, tautan itu menulis bantuan ke `stderr` dan keluar dengan kode 2. Ganti nama perintah dalam skrip dengan `pangrupa` tanpa mengubah argumennya. `--help`, `run`, `ask`, `profile`, `render`, `sessions`, `show`, `settings`, dan `doctor` berjalan di terminal tanpa memulai server. Jalankan `pangrupa serve --help` untuk melihat opsi server.

`ask` menyimpan percakapan di ruang kerja web. Buka kembali daftar proyek untuk melihat perubahan dari CLI. Gunakan `sessions --json` untuk mencari ID proyek, lalu `show ID --json` untuk membaca pesan dan skrip. `ask --session ID` mengunci proyek sampai penulisan selesai. Jika proyek sedang diperbarui, tunggu lalu buka ulang sebelum mencoba lagi. Pengaturan dan profil ACP tersimpan berlaku untuk kedua antarmuka. Kunci yang hanya disimpan di memori server tidak tersedia untuk CLI.

## Menjalankan server untuk pengujian

```sh
mkdir -p "$HOME/.cache/pangrupa-check"
work=$(mktemp -d "$HOME/.cache/pangrupa-check/local.XXXXXXXX")
Packaging/out/local/bin/pangrupa serve --no-open \
  --launch-file "$work/launch" --data-dir "$work/data"
```

Buka URL dalam berkas `launch` di peramban. Jangan masukkan URL itu ke log. Server hanya membuat berkas baru. Di Linux dan macOS, izin berkas adalah `0600`. Di Windows, gunakan direktori pribadi pada disk lokal. Saat membuat berkas, server membatasi akses ke akun pengguna aktif.

Opsi `--port` menerima angka 1024 sampai 65535. Tanpa opsi itu, server memilih port acak antara 49152 dan 65535. Jika port terpakai, server mencoba hingga empat port acak lain. Gunakan URL dari berkas `launch` untuk mengetahui port yang dipakai. Untuk pengembangan, `--assets Web/dist/local` memuat hasil kompilasi dari direktori tersebut sekali saat server mulai. Gunakan hanya hasil kompilasi yang tepercaya.

## Sesi dan permintaan

[LocalChannel](../Sources/PangrupaServer/LocalChannel.swift) memakai HummingbirdCore 2.30.0 dan SwiftNIO 2.106.1 untuk HTTP/1.1 serta WSCore 1.6.2 untuk WebSocket. Ketiga platform memakai [rute dan pemeriksaan sesi yang sama](../Sources/PangrupaServer/Server.swift). Versi WSCore dikunci karena kanal memanggil antarmuka internal `WSInternal`.

Alamat dasar API adalah `http://127.0.0.1:PORT/api/v1`. Dalam tabel berikut, semua jalur relatif terhadap alamat itu. Server memeriksa `Host` beserta port. `Origin` harus sama persis jika ada dan wajib untuk `POST` serta WebSocket. Aset publik tidak memerlukan sesi.

1. Salin seluruh URL dari bilah alamat untuk membuka proyek yang sama di peramban atau profil lain di komputer ini, termasuk jendela privat. Tautan memberi akses ke seluruh ruang kerja hingga server berhenti. Jangan bagikan tautan atau tangkapan layar yang menampilkan kode. Kode dapat tersimpan dalam riwayat peramban.
2. Pada URL `#code=...#/projects/...`, ambil kode sebelum tanda `#` kedua. Kirim `POST /session` dengan JSON `{"code":"..."}`. Simpan `csrf` dari respons di memori. Peramban menyimpan kuki `HttpOnly; SameSite=Strict; Path=/api/v1`. Tanpa kode, `GET /session` memerlukan kuki yang masih berlaku.
3. Setiap `POST` memakai `Content-Type: application/json`. Setelah sesi terbentuk, sertakan `X-CSRF-Token: <csrf>` pada setiap `POST`. Batas bawaan untuk isi JSON adalah 512.000 bita. Pengecualian: 64 MiB untuk `/projects/import`, 40 MiB untuk `/jobs`, dan 200 KiB untuk `/jobs/:jobId/steer`. Server tidak memberikan izin CORS.

Menutup tab tidak menghentikan server. Pilih **Quit** atau kirim `POST /quit` dengan isi `{}`, kuki, dan token CSRF. Di Linux dan macOS, `Ctrl+C` atau `SIGTERM` juga memulai penghentian. Respons `{"quitting":true}` menandai awal penghentian. Server menolak pekerjaan baru, membatalkan pekerjaan aktif, dan menyelesaikan penulisan proyek. Peramban dan proses CLI mandiri tetap berjalan.

Saat server mulai menutup koneksi, WebSocket menunggu balasan penutupan hingga dua detik. Setelah tiga detik, server memutus koneksi yang masih terbuka, termasuk koneksi TCP yang belum mengirim permintaan HTTP lengkap. Batas waktu penghentian grup layanan adalah lima detik. Batas ini tidak mencakup waktu penyelesaian penulisan proyek sebelumnya.

## Proyek dan revisi

| Metode dan jalur | Permintaan | Respons |
|---|---|---|
| `GET /projects` | Tanpa isi | Larik proyek, dari yang terakhir diperbarui |
| `GET /projects/:id` | UUID huruf kecil | Satu proyek |
| `POST /projects` | `name` dan `script` untuk membuat proyek. Sertakan `id` dan `updatedAt` terakhir untuk memperbarui proyek. | Proyek setelah tersimpan |

```json
{
  "schemaVersion": 1,
  "id": "00000000-0000-4000-8000-000000000001",
  "name": "Cube",
  "script": "let part = Box(2, 2, 2)",
  "updatedAt": 1780000000000
}
```

`updatedAt` adalah waktu Unix dalam milidetik yang juga menandai revisi. Jika tab lain sudah menyimpan perubahan, server menolak revisi lama dengan HTTP 409. Muat ulang proyek sebelum menggabungkan perubahan. Nama wajib berisi 1 sampai 128 karakter (maksimum 512 bita UTF-8). Skrip boleh berupa draf yang belum bisa dijalankan, hingga 80.000 bita UTF-8.

Server dan CLI berbagi hingga 256 proyek di `~/.pangrupa-local/v1`. Untuk pengujian terpisah, tetapkan `PANGRUPA_DATA_DIR` pada kedua proses. Nilainya harus sama dengan `--data-dir` jika opsi server itu dipakai. Dalam mode ini, `settings.json` juga berada di direktori tersebut. Hanya satu server yang boleh membuka satu ruang kerja. Setiap penulis menyinkronkan berkas sementara ke disk lalu mengganti berkas proyek secara atomik. Saat membuka kembali proyek, kirim ulang skrip ke `/build` untuk mendapatkan `modelId` baru.

## CAD dan mesh

| Metode dan jalur | Permintaan | Respons |
|---|---|---|
| `POST /build` | `{"jobId":"job-1","script":"let part = Box(2, 2, 2)"}` | Metadata model seperti `build` dalam [contoh bersama](../Contracts/v1.json) |
| `GET /models/:modelId/mesh` | Tanpa isi | `application/octet-stream`, format `PGM1` |
| `GET /models/:modelId/stl` | Tanpa isi | `model/stl`, STL biner dalam mm |
| `GET /models/:modelId/3mf` | Tanpa isi | `model/3mf`, arsip 3MF dalam mm |
| `GET /models/:modelId/step` | Tanpa isi | `model/step`, STEP AP214 dalam mm |
| `GET /models/:modelId/glb` | Tanpa isi | `model/gltf-binary`, glTF 2.0 dalam meter dengan sumbu Y ke atas |
| `POST /models/:modelId/raster` | Kamera dan tema | `image/png`, latar transparan |

`jobId` adalah penanda unik dari klien sepanjang 1 sampai 128 bita. `ScriptEngine.run` menjalankan skrip `.pgs` sekali untuk setiap permintaan. Batas interpreter tetap 20.000 karakter. Server menjalankan paling banyak dua pekerjaan CAD sekaligus dalam proses anak, termasuk raster dan ekspor. Batas waktu interpreter 25 detik dan batas waktu proses anak 30 detik. Di Linux, batas ruang alamat tiap proses anak 2 GiB. Server menyimpan paling banyak delapan model atau 64 MiB untuk gabungan metadata, mesh tampilan, dan koordinat asli. Jika model sudah keluar dari penyimpanan sementara, bangun lagi dari skrip.

`min` dan `max` masing-masing memuat tiga koordinat `[x, y, z]` dalam mm, dengan sistem tangan kanan dan sumbu Z ke atas. `volume` dalam mm³. Setiap hasil v1 berasal dari satu variabel `part`, sehingga `parts` memuat satu entri dengan `id` dan `name` bernilai `part`, `firstTriangle` bernilai 0, dan `triangleCount` sama dengan jumlah segitiga model. `modelId` berlaku untuk hasil tertentu selama masih tersimpan di server.

`builtAt` mencatat waktu Unix saat model selesai dibangun (milidetik), sedangkan `buildDurationMS` mengukur lama pembuatan model dalam milidetik. Menyimpan proyek mengubah `updatedAt`. Laporan `printability` memuat keutuhan mesh (`isWatertight`), jumlah benda (`components`), fraksi luas permukaan yang menggantung (`overhangFraction`, 0 sampai 1), luas bagian yang menggantung (`overhangAreaMM2`), luas kontak alas (`baseContactAreaMM2`), dan posisi alas terhadap bidang cetak (`restsOnBuildPlate`). Kedua luas tersebut dalam mm².

Server mengekspor koordinat asli tanpa menjalankan ulang skrip. Garis bantu (`guides`) hanya untuk tampilan. Jika ukuran hasil melebihi 64 MiB, server mengembalikan galat `export_size` tanpa mengirim sebagian berkas. Untuk unduhan GLB dari Local, matriks simpul mengubah posisi `(x, y, z)` dalam mm menjadi `(x, z, −y) / 1000` dalam meter. Ekspor CLI dan desktop tetap memakai koordinat asli tanpa matriks.

Ekspor STEP memerlukan permukaan tertutup dengan orientasi ke luar. Server mengembalikan galat `step_shell` jika mesh terbuka, ada sisi yang menghubungkan lebih dari dua segitiga, atau ada permukaan tertutup yang menghadap ke dalam, misalnya dinding rongga.

| Posisi bita | Isi |
|---|---|
| 0 sampai 3 | ASCII `PGM1` |
| 4 sampai 7 | Jumlah segitiga `N`, `UInt32` *little-endian*, 1 sampai 500.000 |
| Mulai 8 | Untuk setiap segitiga, sembilan `Float32` *little-endian*: `ax ay az bx by bz cx cy cz` |

Ukuran tepatnya `8 + 36 × N` bita. Titik sudut berurutan berlawanan arah jarum jam jika dilihat dari luar. Setiap koordinat harus berhingga dengan nilai mutlak paling besar 1.000.000 mm. `meshBase64` di contoh bersama hanya untuk pengujian. API mengirim bita mentah.

Contoh permintaan raster:

```json
{"width":800,"height":600,"azimuthDegrees":-58,"elevationDegrees":20,"zoom":0.8,"showEdges":true,"panX":0,"panY":0,"dark":false,"selectedPartId":"part"}
```

Proyeksi paralel berpusat pada titik tengah kotak pembatas. Lebar dan tinggi masing-masing 1 sampai 2048 piksel, azimut hingga ±1.000.000°, elevasi hingga ±90°, dan `zoom` dari 0,01 sampai 100. `panX` dan `panY` adalah fraksi lebar dan tinggi layar dengan rentang ±10. Secara bawaan, garis tepi terlihat. Atur `showEdges` ke `false` untuk menyembunyikannya. Hilangkan `selectedPartId` jika tidak ada pilihan. Dengan WebGPU atau WebGL2, peramban mengunduh mesh sekali per model dan menggerakkan kamera tanpa meminta mesh lagi. Gunakan `/raster` hanya saat `MeshRaster` aktif.

### Peristiwa pekerjaan

Buka `ws://127.0.0.1:PORT/api/v1/events` dengan kuki sesi dan `Origin` yang sama dengan halaman Local. Permintaan pembukaan WebSocket yang sah mendapat HTTP 101. Jika jalur, metode, `Host`, `Origin`, atau kuki gagal dalam pemeriksaan sesi saat pembukaan, server mengirim HTTP 400 tanpa isi lalu menutup koneksi. Server tidak meneruskan permintaan itu ke rute API biasa.

Untuk setiap pekerjaan pembangunan yang diterima, server mengirim pesan teks JSON `{"jobId":"job-1","state":"running"}` lalu `completed` atau `failed`. Klien tidak mengirim perintah lewat WebSocket. Tiap pelanggan menampung paling banyak 64 peristiwa terbaru. Tidak ada pemutaran ulang setelah sambungan putus. Respons HTTP `/build` menentukan hasil akhir.

## Menambahkan arahan saat AI menjawab

Selama pekerjaan `POST /jobs` masih berjalan, kirim `POST /jobs/:jobId/steer` dengan isi seperti `{"id":"36c70c43-8ffc-4b55-98ab-243961224e34","message":"Ubah diameter menjadi 8 mm."}`. Gunakan UUID baru dengan huruf kecil untuk tiap arahan. Kirim teks saja. Satu giliran dapat memuat paling banyak 16 arahan. Panjang pesan awal dan semua arahan, termasuk dua karakter baris baru di tiap batas pesan, tidak boleh melebihi 32 KiB dalam UTF-8.

Server membatalkan jawaban sementara dan menunggu proses sebelumnya berhenti. Lalu server mengirim pesan awal beserta seluruh arahan secara berurutan dengan lampiran, proyek, penyedia, model, dan sisa waktu yang sama. Penyedia dapat mengenakan biaya untuk permintaan yang sudah dikirim. Riwayat menyimpan satu pesan pengguna gabungan dan satu jawaban akhir.

Respons HTTP 200 memuat status pekerjaan. `jobId` dan `message` tetap sama. `directions` memuat daftar arahan yang diterima, masing-masing dengan `id` dan `message`. Klien dapat membaca `GET /jobs/:jobId` setelah tersambung kembali. Abaikan pembaruan WebSocket dengan `sequence` yang tidak lebih besar dari nilai terakhir.

`startedAtMs` menunjukkan waktu server menerima pekerjaan dalam milidetik sejak epoch Unix. Nilainya tetap sama setelah klien tersambung kembali atau pengguna menambahkan arahan. Catatan pekerjaan lama mungkin tidak memuat bidang ini.

Jika respons hilang, ulangi permintaan dengan ID dan teks yang sama. Server mengembalikan status terkini tanpa mengirim arahan itu lagi. Server menolak ID yang sama dengan teks berbeda atau arahan baru setelah pembatalan atau akhir giliran (HTTP 409). Simpan draf jika server menolak arahan. `POST /jobs/:jobId/cancel` menghentikan seluruh giliran.

## Ringkasan selama giliran aktif

Untuk OpenAI Responses, server hanya memakai ringkasan publik dari peristiwa `response.reasoning_summary_text.delta`. Untuk ACP, server menampilkan teks yang dikirim agen ke klien lewat `agent_thought_chunk`, meskipun agen tidak mengirim rencana. Jika agen mengirim pembaruan `plan`, server juga menampilkan entri pertama yang berstatus `in_progress`. Server menyamarkan kunci API yang diketahui dan menghentikan aliran teks saat menemukan URI `data:`.

Jika ada teks tersebut, `GET /jobs/:jobId` dan pembaruan WebSocket memuat `thinkingSummary`. Bidang ini berisi bagian terbaru dari ringkasan, maksimal 8 KiB dalam UTF-8. Ganti teks di layar dengan nilai terbaru. Server menggabungkan potongan yang datang berdekatan. Hapus ringkasan jika bidang ini tidak ada dalam pembaruan terbaru, termasuk saat jawaban mulai muncul, tahap berubah, pengguna menambahkan arahan, atau giliran berakhir. Server tidak menyimpan ringkasan dalam berkas proyek, catatan pekerjaan, atau riwayat percakapan.

## Penyedia AI

`GET /provider` mengembalikan pengaturan yang berlaku, termasuk `configPath` (berkas `settings.json`), `dataPath` (direktori data), `revision` (UUID) dan `useGPU`. Nilai `true` memilih `Auto`: peramban mencoba WebGPU, lalu WebGL2 jika WebGPU tidak tersedia atau gagal diinisialisasi. Jika keduanya gagal atau akses ke perangkat aktif terputus, peramban langsung beralih ke `MeshRaster`. Nilai `false` memilih `CPU` dan memakai `MeshRaster` tanpa mencoba kedua API GPU.

`POST /provider` menyimpan pengaturan dan mengembalikan bentuk respons yang sama. Kirim kembali `revision` saat menyimpan atau menguji pengaturan. Jika revisi sudah berubah, server menolak permintaan dengan HTTP 409. Buka kembali Settings untuk memuat revisi terbaru. Perubahan berlaku mulai giliran berikutnya.

Kirim `provider` (`openai`, `openai-responses`, `anthropic`, atau `acp`), `baseURL`, `model` dan `visionModel`. Kosongkan `visionModel` agar model utama juga menerima gambar. Gunakan URL dasar HTTPS tanpa kredensial, kueri, atau fragmen. HTTP hanya untuk alamat lokal `127.0.0.1`, `localhost`, atau `[::1]`. Sertakan `/v1` bila penyedia memerlukannya. Untuk ACP, pilih `acpAgentID` dari `profiles`. Server menjalankan perintah dari profil lokal, bukan dari permintaan.

`POST /provider/models` meminta daftar model tanpa menyimpan pengaturan. Kirim `provider`, `baseURL`, `revision`, `model: ""` dan `visionModel: ""`. Untuk HTTP, aturan `apiKey` dan `confirmDestination` sama seperti saat menyimpan. Untuk ACP, sertakan `acpAgentID` dari profil dengan `agy: true` dan jangan kirim kunci. Server mengembalikan `{"models":[{"id":"gpt-4.1","name":"gpt-4.1"}]}`. Gunakan `id` untuk menyimpan pilihan. Di Settings, pilih **Fetch models** untuk memuat daftar, lalu cari nama atau ID. Model utama dan model gambar memakai daftar yang sama. Jika daftar kosong atau penyedia HTTP tidak mendukung pencarian, ketik ID secara langsung.

`GET /provider` memuat `profiles` untuk agen ACP dan `httpProviders` untuk tujuan HTTP yang sudah dikonfigurasi. Tiap entri HTTP memuat `provider`, `baseURL`, `model`, `visionModel`, `hasKey` dan `discoveryID`. Server menyimpan paling banyak satu tujuan per protokol HTTP selama sesi Local. Tiap profil ACP juga memiliki `discoveryID`. Gunakan ID ini untuk membedakan daftar model dalam tembolok. ID tetap sama saat pengguna mengganti model atau tingkat penalaran, tetapi berubah saat alamat atau kunci berganti.

`POST /provider/catalog` meminta daftar model untuk satu entri. Kirim `revision` dan `provider`. Untuk ACP, sertakan `acpAgentID` dari profil dengan `agy: true`. Jangan kirim alamat, perintah, atau kunci. Bentuk respons sama dengan `/provider/models`. Server menerima hingga empat permintaan katalog sekaligus untuk tujuan atau profil yang berbeda.

`POST /provider/select` mengubah pilihan dari kolom pesan. Kirim `revision` dan bidang yang berubah: `model` (HTTP), `acpModelID` (agy), `thinking` atau `effort`. Untuk beralih penyedia, sertakan `provider` dari `httpProviders` atau kirim `provider: "acp"` beserta `acpAgentID` dari `profiles`. Kosongkan `acpModelID` untuk kembali ke pilihan agy. Untuk agen lain, hilangkan bidang itu. Respons memuat pengaturan terbaru. Sertakan revisi ini sebagai `providerRevision` saat mengirim `POST /jobs`. Jika tab lain telah mengganti pengaturan, server menolak giliran dengan HTTP 409 sebelum menghubungi penyedia.

Peralihan penyedia atau profil dari kolom pesan hanya berlaku selama sesi Local. Saat server berhenti atau aplikasi lain mengubah berkas pengaturan, server membuang katalog sesi. Penyimpanan aman tetap menautkan satu kunci ke satu tujuan HTTP. Jika pengguna menyimpan pengaturan ACP atau memakai protokol HTTP lain dengan kunci sementara, server mempertahankan tujuan dan kunci yang tersimpan. Setelah server dimulai ulang, tujuan tersimpan itu kembali aktif. Menyimpan kunci baru secara permanen mengganti tautan lama. Menghapus kunci atau mengganti alamat untuk protokol yang sama juga menghapus salinan kunci lama dari katalog sesi.

Nilai bawaan `thinking` dan `effort` adalah `default`. Pilihan lain untuk `thinking` ialah `on` dan `off`. Saat `thinking` bernilai `off`, gunakan `effort: "default"`. Tingkat `low`, `medium`, `high`, `xhigh` dan `max` bergantung pada penyedia dan model. Untuk agy, pilih varian model yang sesuai dengan tingkat yang diminta. Agen ini tidak mendukung `off`.

Jika klien tidak mengirim `thinking` atau `effort`, server mempertahankan nilai yang tersimpan untuk tujuan API, model utama, dan agen yang sama. Saat salah satunya berubah, server mengatur ulang bidang yang tidak dikirim ke `default`. Jika klien mengirim `thinking: "off"` tanpa `effort`, server juga mengembalikan `effort` ke `default`.

Jika menyertakan `limits`, kirim semua bidang di bawah ini. Jika tidak, server mempertahankan batas sebelumnya.

| Bidang | Rentang | Bawaan |
|---|---:|---:|
| `maxTokens` (bilangan bulat) | 256–65536 | 32768 |
| `timeoutSeconds` (waktu tunggu permintaan AI, dalam detik) | 1–1800 | 600 |
| `repairMaxRounds` (bilangan bulat) | 0–6 | 3 |
| `turnBudgetSeconds` (detik per giliran) | 1–3600 | 900 |
| `maxSTLMB` (MiB per berkas STL) | 1–200 | 20 |

Batas unggahan 20 MiB tetap berlaku meskipun `maxSTLMB` lebih besar.

Respons memuat `hasKey`, `storage` (`none`, `session`, `secure`, atau `environment`) dan `secureAvailable`, tanpa isi kunci. Kirim `apiKey` baru untuk mengganti kunci atau string kosong untuk menghapus kunci tersimpan. Tindakan ini tidak menghapus `PANGRUPA_API_KEY`. Jika `apiKey` tidak dikirim, server mempertahankan kunci hanya untuk tujuan yang sama. Perubahan penyedia HTTP atau alamat API memerlukan `confirmDestination: true`. Gunakan `remember: true` untuk penyimpanan aman jika tersedia, atau `false` untuk sesi ini saja. Saat `migrationPending` bernilai `true`, perubahan hanya berlaku selama sesi. Setelah pengguna menyetujui pemindahan kunci lama, kirim `POST /provider/migrate` dengan `{"consent":true}`.

Ketiga pemeriksaan berikut menerima pengaturan tanpa menyimpannya. Respons memuat `ok`, daftar `models` dan status `vision` (`supported`, `unsupported`, atau `unknown`).

- `POST /provider/test` meminta daftar model dari `GET <baseURL>/models` atau membuka koneksi ke agen ACP. Keberhasilan koneksi tidak menjamin model menerima gambar.
- `POST /provider/vision` memeriksa metadata model gambar atau kemampuan yang dilaporkan agen ACP.
- `POST /provider/probe` hanya untuk penyedia HTTP. Setelah pengguna menyetujui kemungkinan biaya, sertakan `consent: true`. Tanpa persetujuan, server menolak permintaan dengan HTTP 400. Server mengirim satu gambar PNG sintetis dan pertanyaan singkat tanpa percakapan atau lampiran pengguna. Batas jawaban 64 token. Jika jawaban tidak meyakinkan, statusnya `unknown`.

## Galat

Galat aplikasi memakai JSON ``{"code":"script","message":"script check failed: generated code never defines `part`"}``. Untuk galat skrip, server mempertahankan pesan interpreter beserta nomor baris jika ada. Lihat [kontrak bahasa](script-language.md).

| HTTP | `code` |
|---|---|
| 400 | `invalid`, `provider`, `connection`, `capacity` |
| 403 | `forbidden` |
| 404 | `not_found` |
| 409 | `conflict` |
| 413 | `too_large` |
| 422 | `script`, `cad`, `mesh_size`, `coordinate` |
| 429 | `busy` |
| 500 | `storage` |
| 504 | `timeout` |
