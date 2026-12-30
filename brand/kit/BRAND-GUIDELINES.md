# Pangrupa — Panduan Identitas Logo

> Versi ringkas (1 halaman) untuk identitas resmi **Pangrupa — "P Monumental"**.

## 1. Logo & Filosofi
- **Ide**: Huruf **P** yang diekstrusi secara isometrik dari sudut pandang monumental (*worm's-eye*) — menyatukan inisial **Pangrupa** (*pang-* = pembentuk, *rupa* = wujud), operasi `extrude()` pada skrip `.pgs`, dan volume 3D lokal.
- **Konstruksi**: Seluruh tepi berada pada sudut eksak **30° / 90° / 150°** dengan celah ruang negatif seragam. Tidak ada `<text>`, *stroke* liar, *mask*, maupun filter di dalam file master.
- **Struktur folder kit**:
  - `masters/` — file vektor master SVG: `symbol`, `horizontal` (utama), `stacked`, dan `wordmark`, masing-masing dalam varian `color`, `on-dark`, `black`, dan `white` (reversed, ditipiskan secara optis), plus `small` khusus ukuran mikro dan `favicon-tile`.
  - `digital/` — salinan SVG siap pakai + PNG transparan (simbol `64 / 256 / 512 / 1024 px`; lockup & wordmark `1200 px`).
  - `web-icons/` — paket lengkap web/PWA: `favicon.ico` (16/32/48), `favicon.svg`, `favicon-16/32/48.png`, `apple-touch-icon.png` (180), `icon-192.png`, `icon-512.png`, `maskable-512.png`, `site.webmanifest`, dan `head-snippet.html`.
  - `presentation.html` & `slides/` — papan presentasi lengkap dengan 6 mockup perangkat lunak (GitHub README, App Icon, Website, Terminal, Stiker Laptop, Profil Sosial).

## 2. Ruang Kosong (*Clear Space*)
Sisakan ruang kosong minimal **1 × `w`** di keempat sisi logo, di mana **`w`** = lebar batang vertikal depan huruf **`P`** pada simbol (sekitar 22% dari tinggi total simbol). Aturan ini selalu diskalakan secara proporsional bersama ukuran logo — jangan gunakan angka piksel/mm tetap.

## 3. Ukuran Minimum
| Varian | Layar | Cetak | Catatan |
| --- | --- | --- | --- |
| **Horizontal** (utama) | 120 px lebar | 30 mm lebar | Gunakan untuk header aplikasi, README, dan situs |
| **Stacked** (vertikal) | 88 px lebar | 22 mm lebar | Gunakan untuk kartu persegi, kemasan, dan *badge* |
| **Wordmark** | 84 px lebar | 20 mm lebar | Saat simbol sudah tampil terpisah di dekatnya |
| **Simbol standar** | 28 px | 8 mm | Gunakan `masters/pangrupa-symbol-*.svg` |
| **Simbol kecil / favicon** | **16–24 px** | **≤ 6 mm** | **Wajib** gunakan `pangrupa-symbol-small*.svg` atau `web-icons/favicon*` (3 bidang tegas tanpa bidang alas lengkung kecil) |

## 4. Warna Resmi
Palet diambil langsung tanpa campuran di luar sistem desain Pangrupa (`Sources/PangrupaDesign/Color.swift`).

| Nama | HEX | RGB | CMYK (perkiraan) | Pendekatan Pantone* | Peran |
| --- | --- | --- | --- | --- | --- |
| **Espresso** | `#493628` | `73, 54, 40` | `0, 26, 45, 71` | PMS 4625 C *(verifikasi swatch)* | Muka depan `P` (latar terang), wordmark, ubin app-icon/favicon |
| **Clay** | `#AB886D` | `171, 136, 109` | `0, 20, 36, 33` | PMS 7522 C *(verifikasi swatch)* | Bidang ekstrusi 3D (latar terang) & alas bawah (latar gelap) |
| **Sand** | `#E4E0E1` | `228, 224, 225` | `0, 2, 1, 11` | Warm Gray 1 C *(verifikasi swatch)* | Muka depan `P` & wordmark pada latar gelap |
| **Linen** | `#D6C0B3` | `214, 192, 179` | `0, 10, 16, 16` | PMS 7528 C *(verifikasi swatch)* | Dinding vertikal kiri pada latar gelap |

*\*Nilai CMYK & Pantone adalah perkiraan awal dari RGB — wajib lakukan **proofing cetak fisik** pada bahan target sebelum produksi massal.*

**Pasangan latar yang disetujui**:
- Latar **Putih `#FFFFFF`** atau **Sand `#E4E0E1`** → varian **`color`** (Espresso + Clay) atau **`black`**.
- Latar **Espresso `#493628`** atau **Charcoal `#1F1D1C`** → varian **`on-dark`** (Sand + Linen + Clay) atau **`white`** (reversed).
- Tab browser terang **maupun** gelap → `web-icons/favicon.svg` / `favicon.ico` (ubin Espresso bertudung sudut membulat).
- Di atas foto/latar ramai → tempatkan simbol di dalam ubin **Espresso `#493628`** dengan sudut membulat (~20% lebar ubin) atau pakai varian **`white`** / **`black`** di area tenang.

## 5. Tipografi
- **Wordmark**: Di-outline menjadi `<path>` murni dari **Inter SemiBold (`Inter-600.ttf`)**, *tracking* `-0.02em`, koreksi *kerning* optis halus (`Pa` `-36`, `ru` `-12`, `up` `-10` unit). **Jangan pernah** mengetik ulang wordmark sebagai teks hidup.
- **UI & dokumen pendamping**: **Inter** (400 / 500 / 600 / 700), dibundel di `Sources/PangrupaDesign/Resources/Fonts/`.
- **Lisensi font**: **SIL Open Font License 1.1** (`OFL.txt` wajib tetap disertakan dalam distribusi aplikasi).

## 6. Boleh & Tidak Boleh
**Boleh**: gunakan file master langsung dari `masters/` atau `digital/`; gunakan `white` (reversed) pada latar gelap agar bobot garis tetap seimbang; gunakan `small` untuk ≤ 24 px.

**Jangan**:
- Jangan meregangkan, memipihkan, memutar (kecuali aturan desain khusus), atau membalik *mirror* logo (rotasi 180° membuat `P` terbaca sebagai huruf `d`).
- Jangan mengganti warna di luar palet resmi atau menambahkan gradasi, *drop shadow*, *outline*, maupun efek *glow*.
- Jangan mengubah proporsi atau jarak antara simbol dan wordmark pada lockup.
- Jangan menaruh varian `on-dark` langsung di atas latar putih atau `color` langsung di atas latar hitam/Espresso.

## 7. Catatan Audit & Serah Terima
- **Hasil uji otomatis (`svg_audit.py`)**: seluruh 8 file simbol master **100/100** (0 masalah); lockup horizontal, bertumpuk, dan wordmark **99/100** (hanya *info* jumlah *anchor* normal dari huruf Inter yang di-outline).
- **Penyesuaian optis yang sudah diterapkan**:
  - Pusat optis simbol digeser ke atas `1.5` unit dari tengah geometris agar tidak tampak "turun".
  - Versi `white` (reversed) menggunakan celah *seam* lebih lebar (`12.0 → 13.5` unit) dan lubang *counter* sedikit lebih besar untuk mencegah efek *irradiation* (tampak membengkak di latar gelap).
  - Versi `small` (16–24 px) menggunakan celah `15.0` unit, *counter* lebih lega, dan menghilangkan bidang kecil alas bawah lengkung agar tersisa 3 massa tajam.
  - *Favicon* memakai ubin Espresso penuh agar terbaca jelas di tab browser terang maupun gelap (terverifikasi pada render `16 / 32 / 48 px`).
- **Tindak lanjut yang masih perlu dilakukan**:
  1. Lakukan pencarian **merek dagang resmi** dan *reverse image search* sebelum peluncuran publik (panduan ini bukan jaminan hukum).
  2. Lakukan *proofing* warna CMYK/Pantone fisik bila memproduksi stiker, kemasan, atau *merchandise*.
  3. Bila diperlukan untuk mesin potong/bordir tertentu, jalankan perintah *Path Union* / *Outline* akhir di editor vektor.
