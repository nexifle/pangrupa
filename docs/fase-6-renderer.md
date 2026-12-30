# Fase 6: uji `Auto` di Web dan Local

[Uji Playwright](../Web/tests/phase6-renderer.spec.ts) memakai paket produksi Web (Swift WASM dalam Web Worker) dan `pangrupa-local` dengan aset bawaan. Keduanya menampilkan balok 40 × 30 × 20 mm dalam mode `Auto`. Chrome 158.0.8127.107 berjalan di Linux dengan Xvfb, Vulkan, GPU NVIDIA Ampere, dan jendela konten 1440 × 900 piksel.

Ketujuh skenario lulus dalam tiga pengulangan (21/21). Setelah kehilangan akses, IoU siluet terendah mencapai 99,89% untuk WebGPU dan 99,92% untuk WebGL2. Pada kedua mode, tinjauan 34 tangkapan layar pengulangan terakhir memperlihatkan sudut balok dan garis dimensi yang tetap sejajar saat beralih. Pada gambar `-zoom.png`, selisih mutlak rata-rata per kanal RGB terhadap WebGPU sebesar 0,09 untuk WebGL2 dan 0,40 untuk `MeshRaster` pada skala 0 sampai 255 (potongan x 360 sampai 1129, y 90 sampai 809).

## Peralihan dan kamera

- WebGPU memakai adaptor asli. Untuk menguji WebGL2 saja, penguji menyembunyikan `navigator.gpu` tanpa mengubah syarat akselerasi WebGL2. Kedua jalur mengambil *mesh* satu kali dan tidak meminta raster selama orbit dan pembesaran.
- Setelah model tampil, Playwright menyeretnya 110 piksel ke kanan dan 32 piksel ke bawah. Roda mouse memperbesar model dengan titik acuan 120 piksel ke kanan dan 80 piksel ke atas dari pusat kanvas. Pergeseran pada kedua sumbu pun ikut teruji.
- Penguji memanggil `GPUDevice.destroy()` atau `WEBGL_lose_context.loseContext()`. Permintaan `MeshRaster` pertama harus mempertahankan azimut, elevasi, pembesaran, pergeseran X dan Y, serta proyeksi paralel. Pengujian ini memicu kehilangan akses lewat API peramban tanpa mencabut perangkat fisik.
- Saat kedua API GPU tidak tersedia, `Auto` langsung memakai `MeshRaster`. Pada setiap jalur, penguji beralih ke tema gelap lalu membalik arah seretan dan putaran roda sampai model kembali ke posisi awal.

Uji membaca warna bahan balok dari tangkapan layar setelah peramban menggabungkan semua lapisan. Dari area model tanpa bilah alat, sedikitnya 10% sampel harus memenuhi `merah − biru > 25` pada kisi 200 × 180. Orbit harus mengubah siluet dan pembesaran harus menambah luasnya lebih dari 25%. Uji membandingkan luas irisan siluet dengan luas gabungannya (IoU). Ambang kelulusan setelah kehilangan akses dan setelah kembali ke posisi awal adalah 97%.

## Latensi interaksi

Waktu mulai dihitung saat halaman menerima `pointermove` atau `wheel` hingga `requestAnimationFrame` berikutnya setelah renderer menggambar ulang lapisan dimensi. Untuk `MeshRaster`, pengukuran mencakup pengiriman permintaan, pemrosesan gambar, dan penggambaran pratinjau. Tangkapan layar menunggu resolusi penuh. Angka ini tidak mengukur waktu sampai monitor menampilkan piksel atau kinerja model yang kompleks.

Median tiga pengulangan dalam milidetik. Dua kolom terakhir mengukur `MeshRaster` pada tema gelap, setelah kehilangan akses untuk baris GPU atau sejak awal untuk baris tanpa GPU.

| Mode | Jalur awal | Orbit | Pembesaran | Orbit balik | Pengecilan |
|---|---|---:|---:|---:|---:|
| Web | WebGPU | 16,2 | 17,1 | 38,6 | 34,3 |
| Web | WebGL2 | 16,5 | 16,9 | 44,6 | 39,4 |
| Web | Tanpa GPU | 47,5 | 33,6 | 33,2 | 39,7 |
| Local | WebGPU | 16,0 | 16,7 | 16,6 | 16,8 |
| Local | WebGL2 | 17,2 | 16,4 | 17,1 | 17,1 |
| Local | Tanpa GPU | 16,3 | 17,0 | 17,3 | 17,3 |

## Uji pilihan bidang

Di Local, penguji menahan jawaban `/mesh`, membuka `Section`, mengeklik `Face` dan permukaan balok, lalu memilih sumbu X. Setelah jawaban tiba dan potongan tampil, sumbu X harus tetap aktif. [Pengendali kanvas](../Web/src/viewport/index.tsx) kini mengabaikan hasil atau galat pilihan lama jika pengguna mengganti alat, memilih lagi, mengubah kamera, atau mengganti renderer.

## Cara mengulang

Dari `Web/`, arahkan kedua variabel pertama ke paket yang akan diuji. Gunakan direktori bukti baru. Tanpa `PANGRUPA_TEST_GPU=1`, Playwright melewati WebGPU dan mengizinkan WebGL2 berbasis perangkat lunak, sehingga hasilnya tidak cukup untuk meluluskan uji perangkat keras.

```sh
export PANGRUPA_WEB_DIST="$HOME/.pangrupa-sup/phase6/release/web"
export PANGRUPA_TEST_BINARY="$HOME/.pangrupa-sup/phase6/release/pangrupa-local"
export PANGRUPA_VIEWPORT_EVIDENCE="$HOME/.pangrupa-sup/phase6/renderer/ulang"
export TMPDIR="$PANGRUPA_VIEWPORT_EVIDENCE/tmp" PANGRUPA_TEST_DIR="$PANGRUPA_VIEWPORT_EVIDENCE/data"
mkdir -p "$TMPDIR"
PANGRUPA_TEST_GPU=1 PANGRUPA_BROWSER=chrome xvfb-run -a -s '-screen 0 1600x1000x24' \
  npx playwright test tests/phase6-renderer.spec.ts --workers=1 --repeat-each=3 \
  --output="$PANGRUPA_VIEWPORT_EVIDENCE/report" > "$PANGRUPA_VIEWPORT_EVIDENCE/log" 2>&1
```

`log` menyimpan nilai `samples` setiap pengulangan dalam urutan orbit, pembesaran, orbit balik, dan pengecilan. PNG dengan nama yang sama memuat hasil pengulangan terakhir. Bandingkan `Web-webgpu-zoom.png`, `Web-webgl2-zoom.png`, dan `Web-raster-zoom.png` pada posisi yang sama. Bandingkan pula setiap gambar GPU berakhiran `-zoom.png` dengan `-loss.png`. Untuk Local, ganti awalan `Web-` dengan `Local-`.
