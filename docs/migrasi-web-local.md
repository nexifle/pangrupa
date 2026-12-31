# Migrasi Pangrupa: Web dan Local

**Fase 7: Web dan Local kini memakai satu [ruang kerja React](ux.md).** Perubahan kode ini tidak menerbitkan paket, mengganti instalasi pengguna, atau memindahkan data secara otomatis. Untuk mulai menggunakan Pangrupa, lihat [panduan pengguna](../README.id.md).

## Keputusan arsitektur

| Fungsi | Mode B · Local | Mode A · Web |
|---|---|---|
| Distribusi | Aplikasi Swift menyajikan aset React dari alamat lokal dan membuka peramban | Situs statis HTTPS, tanpa instalasi |
| CAD | Swift native dan CManifold | Swift WASM dan Manifold dalam Web Worker |
| Tampilan 3D | WebGPU atau WebGL2, cadangan `MeshRaster` di server lokal | WebGPU atau WebGL2, cadangan `MeshRaster` di worker WASM |
| AI | Semua permintaan melalui Swift lokal, termasuk daftar model, gambar, uji koneksi, dan pembatalan | Langsung ke penyedia pilihan pengguna jika kebijakan peramban dan penyedia mengizinkan |
| ACP | `agy acp --stdio` atau agen ACP milik pengguna | Tidak tersedia, baik lokal maupun jarak jauh |
| Kunci API | Penyimpanan kredensial sistem operasi atau hanya selama sesi | Hanya selama sesi secara bawaan, penyimpanan terenkripsi di `localStorage` atas pilihan pengguna |
| Proyek | Berkas proyek bersama CLI, dengan opsi impor dari jurnal | IndexedDB untuk metadata, OPFS untuk berkas jika tersedia |

Mode B tidak pernah beralih diam-diam ke permintaan AI langsung dari peramban. Mode A tidak mencari server lokal secara otomatis. Keduanya dapat membuka, mengedit, dan mengekspor model tanpa AI. Pangrupa tidak menyediakan akun AI atau perantara permintaan.

## Kontrak dan bukti fase 0–6

- [API Local](api-local.md) menjelaskan URL peluncuran pribadi, sesi, kredensial, proyek dan peristiwa pekerjaan. Hanya Local yang menjalankan agen ACP. CLI dan server memakai penyimpanan yang sama.
- [Distribusi Web](web-offline.md) menjelaskan penyimpanan peramban, batas akses penyedia, integritas paket luring dan pemindahan proyek. [Skrip persiapan](../Packaging/setup-wasm.sh) memeriksa [SDK Swift 6.4.4](https://download.swift.org/swift-6.4.4-release/wasm-sdk/swift-6.4.4-RELEASE/swift-6.4.4-RELEASE_wasm.artifactbundle.tar.gz) dengan SHA-256 `01e9c7af493f398d545050d5279901fff0fd9f3d0bd2fb345fd5ea862063a734`.
- [Kontrak bersama](../Contracts/v1.json), [uji CAD](../Web/tests/wasm-parity.mjs), [uji renderer](fase-6-renderer.md) dan [pemeriksaan visual](fase-6-visual.md) membandingkan kedua mode. Bukti terdahulu tidak menggantikan pengujian paket baru.
- Untuk memulihkan proyek, hentikan semua penulis dan buat salinan direktori berisi `owner.txt` dan `journal.jsonl`. Jalankan `pangrupa serve --import DIREKTORI_SALINAN` sekali. Setiap impor membuat proyek baru. Periksa pesan, skrip dan hasil ekspor sebelum melanjutkan. Simpan perubahan baru secara terpisah. Jangan menyalin kunci dari berkas konfigurasi ke JSON baru. Lihat [latihan pemulihan](../Packaging/README.md).

Riwayat keputusan dan hasil pengukuran pada revisi `85e50b9`: [Batas modul](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/fase-0-arsitektur.md), [Kriteria alur kerja](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/fase-0-paritas.md), [Perbandingan tampilan](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/fase-3-paritas.md), [Uji rilis](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/fase-6-rilis.md), [Pengujian paket](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/fase-6-1-local.md), [rencana semula](https://github.com/nexifle/pangrupa/blob/85e50b93baf825e02345d0a63cbf76c8e39d823e/docs/migrasi-web-local.md).

## 7. Satu antarmuka untuk kedua mode

- [x] Gabungkan server dan CLI dalam produk `pangrupa`. Pertahankan `pangrupa-cli` sebagai nama kompatibilitas bila tersedia. Gunakan `pangrupa-bundle` hanya saat pengemasan.
- [x] Pertahankan aset bersama, lisensi dan pengujiannya. Periksa ikon, pintasan dan pemanggilan CLI dari paket.
- [x] Pusatkan interaksi ruang kerja di React. Pertahankan pengujian perilaku inti dan ganti pengujian tampilan dengan Playwright.
- [x] Sederhanakan [manifest SwiftPM](../Package.swift) beserta dependensinya tanpa menghapus mesin CAD, bahasa skrip, penyedia, atau dukungan jurnal. Ikon opsional Linux memakai GTK 3 saat berjalan, bukan saat kompilasi.
- [x] Perbarui [paket dan petunjuk pemasangan](../Packaging/README.md), [skrip tangkapan layar](../Packaging/visual-check.sh), [alur kerja](ux.md) serta [pedoman desain dan gerak](design.md).
- [ ] Selesaikan matriks penerimaan untuk ketiga sistem. Jalankan [CI](../.github/workflows/local.yml), periksa paket hasil ekstraksi, lalu uji pintasan, ikon, penyimpanan aman, pembukaan kembali dan penghentian di sistem tujuan. Verifikasi impor, ekspor dan ACP khusus Local.

Di Linux, pengujian Swift mencatat 729 kasus lulus dan satu uji ACP langsung dilewati. Biner rilis serta alat pengemasan dapat dibangun tanpa GTK. Sebanyak 77 uji Vitest dan 141 uji Playwright lulus di Linux. Dua uji visual Web berjalan terpisah dari 139 uji lainnya di Chrome. Hasil CAD Web dan Local cocok untuk tiga model serta ekspor STL, 3MF, STEP dan GLB. Pengujian peramban memakai penyedia simulasi, bukan akun sungguhan.

**Rilis masih menunggu** bukti macOS dan Windows serta satu siklus uji pengguna. Hentikan peralihan bila data hilang, kunci bocor, hasil CAD berubah tanpa alasan atau alur utama terhambat. Gunakan paket sebelumnya dan salinan data yang cocok untuk pemulihan.
