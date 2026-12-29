# API lokal Pangrupa v1

`pangrupa-local` menjalankan server dan CLI dari satu berkas. Untuk membuat paket, jalankan perintah ini dari akar repositori:

```sh
Packaging/build-local.sh release
Packaging/out/local/pangrupa-local
```

Skrip pengemasan memasang dependensi dari `Web/package-lock.json`, menjalankan `npm run build:local`, lalu meminta SwiftPM menanam hasilnya beserta panduan pemodelan. Node.js hanya diperlukan saat membuat paket. Biner memakai pustaka sistem dan pustaka Swift yang sesuai dengan platformnya. `swift build --product pangrupa` tetap membuat aplikasi desktop lama meski `Web/dist/local` belum ada.

Tanpa argumen, `pangrupa-local` membuka peramban. `serve --help` menampilkan opsi server. `--help`, `run`, `ask`, `profile`, `render`, `sessions`, `show`, `settings`, dan `doctor` memakai jalur CLI lama. CLI tidak membaca proyek web. Jika nama pemanggilannya `pangrupa-cli`, perintah tanpa argumen menulis bantuan ke `stderr` dan keluar dengan kode 2.

## Menjalankan server untuk pengujian

```sh
mkdir -p "$HOME/.cache/pangrupa-check"
work=$(mktemp -d "$HOME/.cache/pangrupa-check/local.XXXXXXXX")
Packaging/out/local/pangrupa-local serve --no-open \
  --launch-file "$work/launch" --data-dir "$work/data"
```

Buka URL dalam berkas `launch` di peramban. Jangan masukkan URL itu ke log. Server membuat berkas baru dengan izin `0600` dan menolak menimpa berkas yang sudah ada. Tanpa `--port`, server memilih satu port acak antara 49152 dan 65535. Jika port terpakai, jalankan ulang dengan `--port` lain (1024 sampai 65535). Untuk pengembangan, `--assets Web/dist/local` memuat hasil kompilasi dari direktori tersebut sekali saat server mulai. Gunakan hanya hasil kompilasi yang tepercaya.

## Sesi dan permintaan

Alamat dasar API adalah `http://127.0.0.1:PORT/api/v1`. Dalam tabel berikut, semua jalur relatif terhadap alamat itu. Server memeriksa `Host` beserta port. `Origin` harus sama persis jika ada dan wajib untuk `POST` serta WebSocket. Aset publik tidak memerlukan sesi.

1. Ambil `code` dari fragmen `#code=...`, lalu segera hapus fragmen dari riwayat peramban. Kirim `POST /session` dengan JSON `{"code":"..."}`. Kode berlaku lima menit dan hanya sekali pakai.
2. Simpan `csrf` dari respons `{"csrf":"..."}` di memori. Peramban menyimpan kuki `HttpOnly; SameSite=Strict; Path=/api/v1`. Saat memuat ulang halaman, gunakan `GET /session` dengan kuki untuk memperoleh `csrf` lagi.
3. Setiap `POST` memakai `Content-Type: application/json`. Setelah sesi terbentuk, sertakan `X-CSRF-Token: <csrf>` pada setiap `POST`. Ukuran maksimum isi permintaan 512.000 bita. Server tidak memberikan izin CORS.

Menutup tab tidak menghentikan server. Hentikan proses dengan `Ctrl+C` untuk mengakhiri sesi dan menghapus kunci API dari memori.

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

Server menyimpan paling banyak 256 proyek di `~/.pangrupa-local/v1` atau direktori `--data-dir` khusus. Hanya satu proses server yang boleh membuka direktori itu. Server menulis berkas sementara, menyinkronkannya ke disk, lalu mengganti berkas tujuan secara atomik. Saat membuka kembali proyek, kirim ulang skrip ke `/build` untuk mendapatkan `modelId` baru. Proyek tidak menyimpan mesh, kunci API, atau riwayat CLI.

## CAD dan mesh

| Metode dan jalur | Permintaan | Respons |
|---|---|---|
| `POST /build` | `{"jobId":"job-1","script":"let part = Box(2, 2, 2)"}` | Metadata model seperti `build` dalam [contoh bersama](../Contracts/v1.json) |
| `GET /models/:modelId/mesh` | Tanpa isi | `application/octet-stream`, format `PGM1` |
| `GET /models/:modelId/stl` | Tanpa isi | `model/stl`, STL biner dalam mm |
| `POST /models/:modelId/raster` | Kamera dan tema | `image/png`, latar transparan |

`jobId` adalah penanda unik dari klien sepanjang 1 sampai 128 bita. `ScriptEngine.run` menjalankan skrip `.pgs` sekali untuk setiap permintaan. Batas interpreter tetap 20.000 karakter. Server menjalankan paling banyak dua pekerjaan CAD sekaligus dalam proses anak, termasuk raster. Batas waktu interpreter 25 detik dan batas waktu proses anak 30 detik. Di Linux, batas ruang alamat tiap proses anak 2 GiB. Server menyimpan paling banyak delapan model atau 64 MiB untuk gabungan mesh dan STL. Jika model sudah keluar dari penyimpanan sementara, bangun lagi dari skrip.

`min` dan `max` masing-masing memuat tiga koordinat `[x, y, z]` dalam mm, dengan sistem tangan kanan dan sumbu Z ke atas. `volume` dalam mm³. Setiap hasil v1 berasal dari satu variabel `part`, sehingga `parts` memuat satu entri dengan `id` dan `name` bernilai `part`, `firstTriangle` bernilai 0, dan `triangleCount` sama dengan jumlah segitiga model. `modelId` berlaku untuk hasil tertentu selama masih tersimpan di server.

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

Proyeksi paralel berpusat pada titik tengah kotak pembatas. Lebar dan tinggi masing-masing 1 sampai 2048 piksel, azimut hingga ±1.000.000°, elevasi hingga ±90°, dan `zoom` dari 0,01 sampai 100. `panX` dan `panY` adalah fraksi lebar dan tinggi layar dengan rentang ±10. Secara bawaan, garis tepi terlihat. Atur `showEdges` ke `false` untuk menyembunyikannya. Hilangkan `selectedPartId` jika tidak ada pilihan. Peramban menggerakkan kamera sendiri. Gunakan raster saat tampilan perlu diperbarui tanpa WebGPU, bukan untuk setiap bingkai gerakan.

### Peristiwa pekerjaan

Buka `ws://127.0.0.1:PORT/api/v1/events` dengan kuki sesi. Untuk setiap pekerjaan pembangunan yang diterima, server mengirim pesan teks JSON `{"jobId":"job-1","state":"running"}` lalu `completed` atau `failed`. Klien tidak mengirim perintah lewat WebSocket. Tiap pelanggan menampung paling banyak 64 peristiwa terbaru. Tidak ada pemutaran ulang setelah sambungan putus. Respons HTTP `/build` menentukan hasil akhir.

## Penyedia AI

`GET /provider` mengembalikan `provider` (`openai`, `openai-responses`, atau `anthropic`), `baseURL`, `model`, `visionModel`, dan `hasKey`. Isi `visionModel` dengan string kosong untuk menggunakan model utama. `POST /provider` menyimpan empat bidang pertama ke `provider.json` dan mengembalikan bentuk respons yang sama. Gunakan URL dasar HTTPS tanpa kredensial, kueri, atau fragmen. HTTP hanya untuk alamat lokal `127.0.0.1`, `localhost`, atau `[::1]`. Sertakan `/v1` bila penyedia memerlukannya.

Bidang opsional `apiKey` hanya boleh ada dalam permintaan. Nilai baru mengganti kunci, string kosong menghapusnya, dan bidang yang tidak dikirim mempertahankan kunci hanya jika penyedia dan URL dasar tetap sama. Server menyimpan kunci di memori selama proses berjalan, terpisah dari pengaturan desktop dan variabel lingkungan CLI.

`POST /provider/test` menerima bentuk masukan yang sama tanpa menyimpannya. Server meminta `GET <baseURL>/models` dengan kredensial yang sesuai dan menolak pengalihan. Respons 2xx dengan larik `data` menghasilkan `{"ok":true}`. Pemeriksaan ini tidak mengirim percakapan, memeriksa kemampuan gambar, atau menjamin model yang dipilih tersedia.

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
