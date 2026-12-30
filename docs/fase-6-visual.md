# Fase 6: tampilan dan interaksi Web serta Local

[Uji Playwright](../Web/tests/phase6-visual.spec.ts) mengganti 31 keadaan dan lima langkah dari [pemeriksaan desktop](../Packaging/visual-check.sh). Setiap nama di tabel menunjuk ke berkas PNG dengan nama yang sama di direktori `Web/` atau `Local/`. Hanya Local yang menampilkan ACP. Uji Web memastikan pilihan itu tidak muncul. `probe` di skrip lama hanya mencari koordinat kontrol, sedangkan Playwright mencari kontrol berdasarkan peran dan namanya.

Uji dibuka di jendela Chrome dengan proyek kosong. Penyedia simulasi di alamat lokal mengirim potongan jawaban, skrip yang sengaja salah, perbaikan, dan galat HTTP. Web menjalankan skrip lewat Swift WASM. Local memakai mesin Swift dari paket produksi. Uji ini tidak memanggil agen ACP atau memakai akun penyedia sungguhan.

## Pemetaan keadaan

| Nama lama | Tindakan dan hasil yang diperiksa |
| --- | --- |
| `empty` | Daftar komponen kosong. Web menawarkan contoh skrip sebelum pengguna memasukkan kunci. |
| `chat`, `light` | Percakapan dan pelat berlubang tampil dalam tema terang, termasuk setelah kembali dari tema gelap. |
| `running` | Penyedia menahan akhir jawaban. Teks pertama sudah terbaca dan **Stop** aktif. |
| `model`, `i-export` | Klik **Export**, periksa pilihan **STL mesh**, tekan Escape, lalu buka kembali menunya. |
| `guides`, `guides-off`, `i-dock` | Klik **Guides** untuk mematikan garis ukuran. Lapisan ukuran kosong, model tetap terlihat. |
| `guides-dark`, `dark`, `i-theme` | Nyalakan kembali garis ukuran dan klik tombol tema. Label ukuran harus selesai digambar ulang. |
| `settings`, `acp` | Buka **Settings**. Di Local, pilih **ACP** dan periksa **Agent profile**. |
| `error` | Matikan perbaikan otomatis, kirim skrip gagal, baca penyebabnya (buka **Error details** di Web atau baca pesan langsung di Local), lalu coba lagi dengan **Retry**. |
| `repaired` | Skrip pertama tidak menghasilkan model. Permintaan perbaikan memuat skrip gagal. Setelah berhasil, lebar berubah dari 64 menjadi 70 mm dan riwayat menandai perbaikan otomatis. |
| `attach`, `photo` | Klik ikon lampiran, pilih PNG hasil tangkapan kanvas, kirim, lalu lampirkan PNG kedua. Periksa gambar dalam permintaan, riwayat, dan draf. |
| `busy` | Selama giliran aktif, lampiran terkunci. Teks baru mengubah fungsi **Send** menjadi **Send instruction**. Uji [Web](../Web/tests/web-turn.spec.ts) dan [Local](../Web/tests/steering.spec.ts) memeriksa pengiriman arahan ini. |
| `saved`, `i-saved` | **Save** menutup dialog. Buka kembali untuk memeriksa alamat penyedia dan nilai **Max tokens** yang tersimpan. |
| `1024`, `narrow` | Atur ukuran ke 1024 × 720 dan 820 × 900. Percakapan tetap terbuka di samping model. Pada lebar 820 piksel, buka Inspector untuk menggantikan panel kiri. |
| `wide1100`, `shrink` | Buka proyek di tab baru berukuran 1100 × 760. Kecilkan tab asal dari 1440 × 900 ke ukuran itu dan bandingkan lebar kanvas. |
| `i-typed`, `i-send` | Ketik permintaan, klik **Send**, periksa kolom kosong dan satu permintaan yang diterima penyedia. |
| `i-suggestion` | Pilih saran label nama. Kolom pesan menerima fokus dan teks lengkap saran. |
| `i-copy` | Salin skrip dari jawaban. Teks **Copied** muncul lalu hilang. |
| `i-new` | Klik **New part**. Saran kembali dan kanvas model sebelumnya hilang. |
| `i-cancel` | Ubah batas token lalu klik **Cancel**. Nilai sebelumnya tetap tersimpan saat dialog dibuka kembali. |

Lima langkah berurutan dalam sesi yang sama:

1. `smoke-1-typed`: ganti saran dengan permintaan pelat selebar 64 mm.
2. `smoke-2-sent`: klik **Send** dan tunggu hingga **Stop** aktif.
3. `smoke-3-reply`: biarkan penyedia menyelesaikan jawaban dan tunggu pelat tampil.
4. `smoke-4-settings`: buka pengaturan setelah jawaban diterima.
5. `smoke-5-saved`: simpan batas 8.192 token. Buka kembali dialog untuk memeriksa nilainya.

Beberapa nama merekam tindakan yang sama. Pemeriksaan memakai hasil tindakan dan gambar, bukan syarat bahwa setiap pasangan berkas harus berbeda. Untuk `orbit` dan `zoom`, seret model lalu putar roda mouse. Uji menunggu perubahan gambar pada lapisan ukuran dan resolusi penuh kanvas sebelum merekam. Tombol Home mengembalikan pembesaran ke 100%. Uji juga menyeret pemisah panel (`resized`), membuka Inspector (`narrow-inspector`), dan merekam galat tema gelap (`error-dark`) serta penolakan HTTP 401 (`error-provider`). [Uji renderer](fase-6-renderer.md) mengukur perubahan siluet dan latensi secara terpisah.

## Cara mengulang

Jalankan dari `Web/`. Arahkan `PANGRUPA_WEB_DIST` dan `PANGRUPA_TEST_BINARY` ke hasil produksi yang akan ditinjau. Pilih direktori bukti baru agar gambar lama tidak ikut terhitung.

```sh
release="$HOME/.pangrupa-sup/phase6/release/final"
export PANGRUPA_WEB_DIST="$release/web" PANGRUPA_TEST_BINARY="$release/local/bin/pangrupa"
export PANGRUPA_SHOTS="$HOME/.pangrupa-sup/phase6/visual/ulang"
export TMPDIR="$PANGRUPA_SHOTS/tmp" PANGRUPA_TEST_DIR="$PANGRUPA_SHOTS/data"
mkdir -p "$TMPDIR"
PANGRUPA_BROWSER=chrome xvfb-run -a -s '-screen 0 1920x1200x24' \
  npx playwright test --headed --workers=1 tests/phase6-visual.spec.ts tests/licenses.spec.ts \
  --output="$PANGRUPA_SHOTS/report"
```

[Uji lisensi](../Web/tests/licenses.spec.ts) membandingkan isi **Licenses → NOTICE** dengan [NOTICE](../NOTICE), memastikan nama kedua mode dan versi Manifold terbaca, serta memeriksa teks lisensi. Gambar `Web-notice.png` dan `Local-notice.png` berada di direktori utama bukti.

## Hasil di Linux

Keempat uji lulus di Chrome 158 pada Xvfb dengan hasil produksi Web dan biner Linux `local/bin/pangrupa`. Pemeriksaan mencakup 41 gambar Web dan 42 gambar Local, di luar gambar lisensi. Selisih satu gambar berasal dari pengaturan ACP yang hanya tersedia di Local. Pada kedua mode, pelat tetap terlihat saat tema berubah dan saat panel menyempit. Seretan memutar model, roda mouse mengubah pembesaran, dan **Home** mengembalikan tampilan awal. Setelah skrip gagal, pengguna masih dapat melihat model terakhir dan mencoba lagi. Pengujian ini belum mencakup macOS atau Windows.
