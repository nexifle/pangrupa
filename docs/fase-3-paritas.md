# Fase 3: perbandingan ruang kerja desktop dan web

Pada proyek *A Scandinavian nightstand*, aplikasi desktop dan Local (B) menampilkan ukuran **350 × 300 × 550 mm**, 724 segitiga, dan volume 10.157.224 mm³. Pada tema terang, siluet model di kedua jendela berukuran 391 × 562 piksel dan mulai di posisi yang sama (x = 550, y = 193).

## Perbandingan tampilan

Pengujian [§3.3 rencana migrasi](migrasi-web-local.md) memakai Ubuntu 26.04.1, Xvfb pada skala 1×, GTK4 dengan Cairo untuk desktop, serta Chrome 158 dengan WebGPU melalui Vulkan pada GPU NVIDIA Ampere untuk B. Kedua aplikasi membuka salinan jurnal yang sama.

| Jendela | Tampilan yang diperiksa | Hasil |
|---|---|---|
| Desktop dan B, 1.440 × 900 | Layar awal, model terang dan gelap, `View`, `Export`, `Settings`, serta `Inspector` dengan `Script` dan `Details` terbuka | B menampilkan nama berkas ekspor dan pilihan bagian. Pesan pengguna, waktu pembuatan model (69 ms), serta blok PGS terlipat (42 baris) tampak tanpa menggulir percakapan. |
| Desktop dan B, 820 × 760 | Model dengan dan tanpa `Inspector` | Panel kanan menggantikan kolom kiri sementara. Kanvas tetap terlihat. Saat panel ditutup, kolom kiri kembali seperti semula. |
| B dan Web (A), 1.440 × 900 | Layar awal dan `Settings` tanpa proyek | Tata letak dasar sama. A menyimpan proyek di peramban dan tidak menawarkan ACP. Perbandingan ini tidak menguji CAD atau AI di A. |

Di B, panel lebih netral daripada di desktop. Saat model bergeser di balik bilah alat, warna model masih tampak samar melalui tombol pada kedua tema. Efek kaca mengambil warna dari isi halaman. Jarak antarbaris percakapan sedikit lebih besar daripada di desktop.

Judul setiap kelompok di `Inspector` kini berjarak dari baris di atasnya. Pada tinggi 900 piksel, pengguna perlu menggulir panel untuk melihat kelompok terakhir jika semua hasil pengukuran dan ekspor terbuka. Tombol rincian menampilkan `Script` dan `Details` sekaligus tanpa perlu menggulir panel.

## Tampilan model di paket Linux

Tiga uji dengan Chrome dan Vulkan lulus pada paket Local dengan aset bawaan. [Uji kamera](../Web/tests/viewport.spec.ts) memastikan bahwa setelah satu kali pengambilan mesh, gerakan kamera, pergantian tema, dan pemilihan bagian tidak mengirim permintaan API baru. Saat pengujian memutus akses WebGPU, MeshRaster mempertahankan posisi kamera, tema, dan bagian terpilih.

[Uji menu View dan pilihan CPU](../Web/tests/view-modes.spec.ts) mencakup gaya permukaan, garis tepi, dan tiga proyeksi. Setelah peralihan ke MeshRaster, dimensi dan garis bantu tetap di posisi yang sama. Pilihan CPU bertahan setelah halaman dimuat ulang tanpa meminta akses GPU. Pilihan `Auto` mengaktifkan kembali WebGPU pada perangkat uji.

## Interaksi dan batas pengujian

Pada pemeriksaan awal, 31 uji Playwright dalam enam berkas di bawah ini lulus. Jumlah tersebut tidak mencakup uji tambahan untuk pemilih model, arahan, ringkasan publik, atau lebar panel. Pengujian memakai paket Local dengan aset bawaan dan versi statis Web. Uji [efek kaca](../Web/tests/glass.spec.ts) menggeser model dengan `MeshRaster` dan memeriksa pengurangan transparansi. Uji [Local](../Web/tests/local.spec.ts) mencakup penyimpanan, pembukaan ulang, dan ekspor STL biner.

Keenam uji [percakapan](../Web/tests/conversation.spec.ts) lulus. `New part` memindahkan fokus ke kolom pesan. Saran hanya mengisi draf. Pengujian mencakup penyalinan 1.000 baris kode, rincian galat, `Retry`, posisi gulir saat balasan masuk, pemulihan lampiran setelah `Stop`, pencarian, serta pembaruan miniatur setelah model disimpan. Fokus tetap pada kontrol yang sesuai saat lebar jendela berubah antara 1.099 dan 1.100 piksel.

Uji [gerak](../Web/tests/motion.spec.ts) dan [navigasi](../Web/tests/navigation.spec.ts) mencakup pembalikan animasi dan pengurangan gerak. Uji [pekerjaan](../Web/tests/jobs.spec.ts) memakai penyedia lokal untuk memeriksa aliran balasan dan pemulihan koneksi tanpa mengirim ulang permintaan. Pengujian menyimulasikan peristiwa seret dan tempel, penolakan akses berkas dan papan klip, serta kegagalan sebelum `Retry`.

Draf dan berkas yang belum terkirim hanya bertahan di tab aktif sampai halaman dimuat ulang. Daftar proyek memakai ikon kubus jika miniatur belum tersedia. B membuat miniatur saat model dibuka, tanpa menjalankan semua skrip di daftar.

## Model dan penalaran

Di sebelah `Send`, pilih nama model untuk mencari model lain. Menu `Reasoning` hanya muncul jika model mendukung penalaran atau kemampuannya belum diketahui. Misalnya, GPT-4.1 tidak menampilkan menu ini. Di `Settings`, pengguna dapat mengatur `Thinking` dan `Effort` secara terpisah.

Pilih `Apply` untuk memakai pilihan baru pada pesan berikutnya. `Escape` membatalkan perubahan sebelum disimpan. [Uji pemilih model](../Web/tests/composer-picker.spec.ts) memakai penyedia lokal untuk memeriksa isi permintaan, draf, dan lampiran. [Uji daftar model](../Web/tests/models.spec.ts) menyimulasikan profil `agy` dan memeriksa bahwa Pangrupa menyimpan ID varian, bukan nama tampilannya. Pilihan `Effort` mengikuti varian yang tersedia untuk tiap model.

Di `Settings`, pilih `Fetch models` untuk mengambil daftar model dari penyedia. [Uji penalaran](../Web/tests/reasoning-settings.spec.ts) memeriksa pilihan bawaan di A dan B serta varian `agy` di B.

## Pilihan model di terminal

Di paket Local, jalankan `pangrupa models` untuk melihat nama dan ID model dari penyedia aktif. Gunakan `pangrupa models --json` untuk membaca `id`, `name`, `base`, dan `efforts` dari skrip. Perintah ini tidak membuka peramban atau mengirim pesan ke model. Untuk `agy`, dua contoh berikut memilih varian yang sama jika penyedia menawarkannya. Jalankan salah satu saja karena setiap `ask` mengirim permintaan tersendiri.

```sh
pangrupa ask "Buat balok 40 × 30 × 10 mm" --model gemini-4-neon --effort high
pangrupa ask "Buat balok 40 × 30 × 10 mm" --model gemini-4-neon-high
```

Opsi `--model`, `--vision-model` (HTTP), `--thinking` dan `--effort` berlaku untuk satu giliran beserta perbaikan otomatisnya. Tanpa opsi tersebut, Pangrupa memakai pilihan tersimpan lalu nilai bawaan penyedia. Gunakan `pangrupa settings set effort high` untuk menyimpan pilihan jika model mendukungnya. Jangan gabungkan opsi model dengan `--offline-demo`.

[Uji layanan Swift](../Tests/PangrupaCoreTests/SharedModelDiscoveryTests.swift) memakai agen tiruan untuk memeriksa daftar model ACP dari `session/new`, termasuk agen yang hanya mengirim `configOptions`. Jika agen tidak dapat memilih model yang diminta, giliran berhenti sebelum pengiriman pesan. ID khusus HTTP tetap bisa dipakai tanpa mengambil daftar model. Uji CLI dengan penyedia pengganti mencakup perbaikan otomatis, dua cara memilih varian `agy`, serta penolakan tingkat upaya yang bertentangan dengan ID varian.

## Peluncuran di Linux

Uji CLI tanpa sesi grafis lulus. Antarmuka Local dapat membuka sesi buatan CLI, dan CLI dapat membaca sesi buatan Local.

Di Xfce pada Xvfb (X11), pintasan yang sudah terpasang membuka Local di Chrome. Setelah tab ditutup, klik utama ikon tray, peluncuran kedua, dan menu `Open` masing-masing membuka kembali Local. Peluncuran kedua memakai port yang sama. `Quit` menutup port dan menghapus saluran komunikasi antarproses. Peluncuran berikutnya memakai port baru. Kelima pembukaan memakai tautan yang berbeda. Uji ini memakai ikon GTK3 melalui XEmbed, bukan sesi Wayland.

## Arahan saat pemodelan berlangsung

Selama Pangrupa mengerjakan permintaan, tombol di kolom pesan menampilkan `Stop`. Ketik arahan untuk mengubahnya menjadi `Send`. Tekan `Enter` atau pilih `Send` untuk mengirim arahan tanpa mengaktifkan pengaturan khusus. `Shift+Enter` membuat baris baru. `Enter` pada kolom kosong tidak menghentikan pekerjaan. Untuk berhenti saat masih mengetik, tekan `Escape` di kolom pesan setelah menutup menu atau dialog. Lampiran baru hanya tersedia untuk permintaan baru.

Ketujuh [uji arahan](../Web/tests/steering.spec.ts) lulus. Menahan `Enter` saat mengirim pesan tidak mengaktifkan `Stop`. Spasi saja tidak mengubah `Stop` menjadi `Send`. Salah satu uji mengirim dua perubahan ukuran untuk balok yang sama. Riwayat menyimpan permintaan beserta kedua arahan dan hasil terakhir. Jika pemodelan selesai sebelum arahan diterima, teks tetap ada di kolom pesan. Pangrupa tidak mengirimnya sebagai permintaan baru tanpa persetujuan pengguna.

## Status dan ringkasan publik

Pesan terbaru berada tepat di atas status pekerjaan atau kolom pesan. Jika Anda menggulir ke pesan lama, balasan baru tidak menggeser bacaan. [Uji fokus](../Web/tests/composer-focus.spec.ts) memeriksa garis fokus di sekeliling kolom pesan dan perpindahannya ke tombol saat Anda menekan `Tab`.

Tanpa ringkasan, baris di atas kolom pesan menunjukkan tahap pekerjaan, misalnya `Working` atau `Responding`. Jika ringkasan tersedia, `Thinking` menampilkan paling banyak dua baris terakhir. Pilih `Thinking` untuk membuka atau melipat ringkasan. Gulir ke atas untuk membaca tanpa mengikuti teks baru. Gulir kembali ke bawah untuk mengikuti pembaruan.

Mode B hanya menampilkan ringkasan publik OpenAI Responses atau langkah `in_progress` dalam rencana agen ACP. Pratinjau memuat bagian terbaru hingga 8 KiB. Server menghapusnya saat jawaban mulai muncul, tahap berubah, arahan diterima, atau giliran berakhir. [Uji peramban](../Web/tests/thinking.spec.ts) memakai penyedia tiruan. [Uji server](../Tests/PangrupaServerTests/ProjectIntegrationTests.swift) memeriksa pemotongan teks Unicode, pembaruan terakhir sebelum jeda, dan ketiadaan ringkasan dalam berkas proyek serta catatan pekerjaan. Lihat [batas dan penyaringan data](api-local.md#ringkasan-selama-giliran-aktif).

## Lebar panel

Kedua mode memakai [`react-resizable-panels` 4.28.2](../Web/src/components/ui/resizable.tsx). Seret pemisah atau pindahkan fokus ke pemisah lalu tekan tombol panah kiri atau kanan. Klik dua kali untuk mengembalikan lebar bawaan. Ruang kerja mengingat pilihan lebar selama panel disembunyikan atau jendela dipersempit. Pengujian ini tidak menjamin lebar tersimpan setelah halaman dimuat ulang.

| Bagian | Lebar bawaan | Batas saat berdampingan |
|---|---|---|
| `Parts` dan percakapan di kiri | 23% lebar jendela, dibatasi 320–356 piksel (sekitar 331 pada lebar 1.440) | 320–480 piksel |
| Kanvas | Sisa ruang | Sedikitnya 480 piksel |
| `Inspector` di kanan | 280 piksel | 280–420 piksel |

Pada ukuran huruf bawaan peramban 16 piksel, batas tata letaknya adalah 820 piksel (`51.25rem`) dan 1.100 piksel (`68.75rem`). Mulai 1.100 piksel, kedua panel dapat terbuka bersamaan. Pada 820–1.099 piksel, hanya satu panel yang berdampingan dengan kanvas. Pada lebar 820 piksel, panel itu paling lebar 340 piksel. Di bawah 820 piksel, panel terbuka di atas kanvas tanpa pemisah yang bisa digeser.

Pada lebar 820 piksel, tombol `Save` berbentuk lingkaran. Pada lebar 1.440 piksel, nama tombol muncul di sebelah ikon. Tinggi dan posisi vertikalnya sama dengan tombol `Export` pada kedua ukuran jendela.

Keempat [uji panel](../Web/tests/panel-resize.spec.ts) lulus. Di Local, pengujian mencakup batas seret, tombol panah, klik ganda, draf, dan sudut kamera. Di Web, uji memeriksa pemulihan lebar dan perpindahan fokus saat pemisah menghilang. Pengujian Web ini tidak memerlukan mesin CAD.

## Batas bukti

Uji AI di atas memakai penyedia dan agen pengganti. Hasilnya belum membuktikan dukungan setiap model atau akun. Pengujian Linux tidak mencakup pemasangan, pembaruan, atau perilaku ikon tray di macOS dan Windows. Integrasi CAD dan AI langsung di Web (A) masih mengikuti fase 4 dan 5.
