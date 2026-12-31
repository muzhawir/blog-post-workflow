# Blog Post Workflow

> [!NOTE]
> Dokumen ini adalah spesifikasi perilaku yang sudah diimplementasikan di `lib/` dan diuji di `test/`. Repo `muzhawir/blog-post-workflow` sudah dibuat (private) dengan tag `v1.0.0`. Yang belum dilakukan: menjadikan repo public, branch protection, dan uji action di repo demo.

## Apa yang dibangun

Blog Post Workflow versi Elixir adalah GitHub Action yang mengambil blog post terbaru dari RSS/Atom feed, lalu menulis daftarnya ke README di antara dua komentar penanda. Action ini adalah rebuild dari [gautamkrishnar/blog-post-workflow](https://github.com/gautamkrishnar/blog-post-workflow), dengan nama input dan bentuk hasil yang sama supaya workflow yang sudah ada cukup mengganti baris `uses:`.

Selain menulis README, action bisa hanya mengeluarkan daftar post sebagai JSON (`output_only`), dan bisa dipakai lokal lewat CLI untuk mencoba konfigurasi sebelum commit.

### Contoh

README sebelum dijalankan:

```markdown
## Tulisan terbaru

<!-- BLOG-POST-LIST:START -->
<!-- BLOG-POST-LIST:END -->
```

Workflow di repo konsumen:

```yaml
name: Latest blog post workflow
on:
  schedule:
    - cron: '0 0 * * *'
  workflow_dispatch:

permissions:
  contents: write

jobs:
  update-readme:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: muzhawir/blog-post-workflow@v1.0.0
        with:
          feed_list: "https://example.com/feed.xml,https://dev.to/feed/username"
          feed_names: "Blog,Dev.to"
```

README sesudah dijalankan:

```markdown
## Tulisan terbaru

<!-- BLOG-POST-LIST:START -->
- [Belajar Elixir](https://example.com/elixir)
- [Otomasi README](https://dev.to/username/otomasi-readme)
<!-- BLOG-POST-LIST:END -->
```

## Prinsip

**Pengganti langsung.** Nama input, default, nama output, penanda README, dan susunan daftar sama dengan versi JavaScript. Perbedaan yang disengaja dicatat di bagian [Perbedaan dengan versi JavaScript](#perbedaan-dengan-versi-javascript).

**Satu kali jalan, tanpa state.** Setiap pemanggilan membaca input, mengambil feed, menulis file, lalu selesai. Tidak ada daemon, database, atau cache antar run.

**Otak dan pembungkus terpisah.** Semua logika ada di fungsi yang menerima data dan mengembalikan data. Pembacaan environment GitHub, HTTP, filesystem, jam, dan git dibungkus di lapisan tipis supaya bisa diuji tanpa jaringan dan tanpa repo sungguhan.

**Aman secara default.** Token tidak pernah ditulis ke log atau ke `.git/config`. Isi feed diperlakukan sebagai teks, tidak pernah dijalankan.

## Cara menjalankan

### Di GitHub Actions

Repo ini sendiri adalah action. File `action.yml` di root memakai model *composite*:

1. Pasang Erlang dan Elixir dengan `erlef/setup-beam` (versi sama dengan `mise.toml`).
2. Build escript di `$GITHUB_ACTION_PATH`: `MIX_ENV=prod mix deps.get --only prod && MIX_ENV=prod mix escript.build`.
3. Jalankan `blog_post_workflow` dengan environment `INPUTS_JSON` berisi `${{ toJSON(inputs) }}`, ditambah environment bawaan GitHub (`GITHUB_ACTIONS`, `GITHUB_REPOSITORY`, `GITHUB_OUTPUT`, dan workspace).

Konsumen memakainya seperti action lain: `uses: muzhawir/blog-post-workflow@v1.0.0` lalu isi `with:`. Workflow konsumen tetap yang mengatur jadwal (`schedule`), `workflow_dispatch`, dan `permissions: contents: write`. Action tidak bisa dan tidak perlu mendaftarkan dirinya ke workflow konsumen.

Konsekuensinya setiap run memasang Elixir lalu build escript, kira-kira 30-60 detik. Untuk job terjadwal harian itu wajar. Kalau nanti terlalu lambat, image Docker di GHCR bisa menggantikannya tanpa mengubah kode pipeline (lihat [Yang masih perlu diputuskan](#yang-masih-perlu-diputuskan)).

### Di lokal

```shell
mix deps.get
mix escript.build
./blog_post_workflow --help
./blog_post_workflow --feed-list=https://example.com/feed.xml --readme-path=./README.md
```

Di lokal, input bisa datang dari flag (`--feed-list`, `--max-post-count`, dan seterusnya), dari `INPUTS_JSON`, atau dari environment `INPUT_<NAMA>`. Git pull/commit/push tidak jalan kecuali ada `GITHUB_ACTIONS=true` atau flag `--commit`. Jadi menjalankan lokal tanpa flag hanya mengubah file README.

## Input

Nama input sama dengan upstream. Nilai boolean dibaca dari string `"true"`/`"false"`.

### Sumber feed

| Input | Default | Perilaku |
|---|---|---|
| `feed_list` | kosong | Wajib. URL feed dipisah koma, spasi di-trim. Kosong atau bukan URL → gagal di awal. |
| `feed_names` | `""` | Nama feed dipisah koma, dipasangkan dengan `feed_list` berdasarkan urutan. Entri kosong berarti post feed itu tidak punya `feedName`. |
| `user_agent` | `rss-parser` | Header `User-Agent` saat mengambil feed. |
| `accept_header` | `application/rss+xml` | Header `Accept` saat mengambil feed. |
| `retry_count` | `0` | Jumlah pengulangan setelah percobaan pertama gagal. Total percobaan = `retry_count + 1`. Berlaku untuk fetch dan parse. |
| `retry_wait_time` | `1` | Jeda dalam detik di antara percobaan, tetap (tidak berlipat). |

### Tampilan

| Input | Default | Perilaku |
|---|---|---|
| `max_post_count` | `5` | Jumlah post maksimal di README, gabungan semua feed. Bilangan bulat ≥ 0. |
| `readme_path` | `./README.md` | Path README dipisah koma. Semua file diisi blok yang sama. |
| `comment_tag_name` | `BLOG-POST-LIST` | Nama penanda: `<!-- NAMA:START -->` sampai `<!-- NAMA:END -->`. |
| `template` | `default` | `default` menghasilkan daftar markdown; nilai lain adalah template sendiri (lihat [Template](#template)). |
| `categories_template` | `default` | `default` menggabungkan kategori dengan `, `. Nilai lain adalah template per kategori dengan variabel `$category`. |
| `date_format` | `UTC:ddd mmm dd yyyy h:MM TT` | Format `$date` (lihat [Format tanggal](#format-tanggal)). |
| `custom_tags` | `""` | Daftar `namaVariabel/namaTag/,...` untuk mengambil elemen khusus dari item feed. |
| `title_max_length` | `""` | Kosong = tidak dipotong. Angka = potong title setelah N grapheme, tambah `...`. |
| `description_max_length` | `""` | Sama seperti `title_max_length`, untuk description. |
| `tag_post_pre_newline` | `"false"` | `"true"` menambah satu newline setelah komentar START dan sebelum komentar END. |
| `disable_html_encoding` | `"false"` | Default: title, description, dan custom tag di-escape (`&`, `<`, `>`, `'`, `"`, `(`, `)`). `"true"` mematikan escape. |
| `rand_seed` | `""` | Benih untuk `$randomEmoji`. Lihat [Emoji](#emoji). |

### Filter

| Input | Default | Perilaku |
|---|---|---|
| `disable_sort` | `"false"` | `"true"` mematikan urutan berdasarkan tanggal. |
| `sort_order` | `desc` | `asc` (terlama dulu) atau `desc` (terbaru dulu). Hanya berlaku saat sorting aktif. |
| `reverse_order` | `"false"` | `"true"` membalik urutan gabungan saat sorting mati. |
| `filter_comments` | `stackoverflow/Comment by $author/,stackexchange/Comment by $author/` | Filter komentar StackOverflow/StackExchange (lihat [Filter komentar](#filter-komentar)). |
| `filter_dates` | `""` | `daysAgo/N/`, `currentMonth`, atau `currentYear` (lihat [Filter tanggal](#filter-tanggal)). |
| `remove_duplicates` | `"false"` | `"true"` membuang post duplikat berdasarkan title atau description yang sudah muncul. |
| `disable_item_validation` | `"false"` | `"true"` mematikan fallback/pemeriksaan title dan link. |
| `item_exec` | `""` | **Tidak didukung** di versi Elixir (lihat [Perbedaan dengan versi JavaScript](#perbedaan-dengan-versi-javascript)). Input ini ditolak dengan pesan jelas kalau diisi. |

### Git dan output

| Input | Default | Perilaku |
|---|---|---|
| `output_only` | `"false"` | `"true"` hanya menulis output `results` dan file JSON; README dan git tidak disentuh. |
| `skip_commit` | `"false"` | `"true"` menulis README tanpa commit. Keepalive tetap jalan kalau `enable_keepalive` bukan `"false"`. |
| `enable_keepalive` | `"true"` | `"true"` membuat empty commit kalau commit terakhir lebih dari 50 hari lalu dan tidak ada perubahan README yang di-commit. |
| `gh_token` | `${{ github.token }}` | Token untuk push. Tidak pernah dicetak ke log. |
| `commit_message` | `Updated with the latest blog posts` | Pesan commit README. |
| `committer_username` | `blog-post-bot` | `user.name` untuk commit. |
| `committer_email` | `blog-post-bot@example.com` | `user.email` untuk commit. |
| `dummy_commit_message` | `dummy commit to keep the repository active, see https://git.io/Jtm4V` | Pesan empty commit keepalive. |

## Output

Action punya satu output, `results`: array JSON post yang lolos filter dan batas `max_post_count`, dalam urutan akhir. Format tiap post:

```json
{
  "title": "Belajar &amp; menulis Elixir",
  "url": "https://example.com/elixir",
  "description": "&lt;p&gt;Catatan pertama&lt;/p&gt;",
  "categories": ["Elixir", "Belajar"],
  "feedName": "Blog",
  "date": "2026-12-01T10:00:00Z",
  "poster": "https://example.com/poster.png"
}
```

- `title`, `url`, `description` (string, bisa kosong), `categories` (array, bisa kosong) selalu ada.
- `feedName` hanya ada kalau `feed_names` untuk feed itu tidak kosong.
- Custom tag hanya ada kalau elemennya ada di item feed.
- `date` (ISO 8601 UTC) hanya ada kalau sorting aktif (`disable_sort` bukan `"true"`) dan post punya tanggal.
- Escape HTML sudah diterapkan ke `title`, `description`, dan nilai custom tag sebelum masuk output. `url`, `categories`, `feedName` tidak di-escape.

Saat `output_only=true`, array yang sama ditulis ke `$GITHUB_OUTPUT` sebagai `results=<json satu baris>` dan ke file `/tmp/blog_post_workflow_output.json`.

## Cara kerja

Urutan langkah menentukan hasil, jadi ditulis lengkap:

1. **Baca input.** Gabungkan default, `INPUTS_JSON` atau `INPUT_*`, lalu flag CLI. Validasi tipe: boolean harus `"true"`/`"false"`, angka harus bilangan bulat, `sort_order` harus `asc`/`desc`, `feed_list` tidak boleh kosong dan tiap entri harus URL `http`/`https`. Input tidak valid → pesan jelas, exit 1 sebelum jaringan disentuh.
2. **Ambil feed.** Semua feed diambil paralel. Tiap feed: GET dengan header `User-Agent` dan `Accept`, ikuti redirect (maksimal 5), timeout koneksi 10 detik dan baca 60 detik, status 2xx wajib. Gagal (jaringan, status, parse, charset) diulang sampai `retry_count` kali dengan jeda `retry_wait_time` detik. Feed yang tetap gagal dicatat sebagai error, tidak menghentikan feed lain.
3. **Parse.** Response diubah jadi daftar item feed (lihat [Format data post](#format-data-post)). Response yang bukan RSS/Atom dikenali → feed gagal.
4. **Normalisasi dan filter per item**, urut sesuai urutan item di feed:
   1. Normalisasi jadi post (trim title, trim link, description, kategori, custom tag, author internal, tanggal internal).
   2. Filter komentar, lalu filter tanggal.
   3. Validasi item.
   4. Potong title dan description sesuai `*_max_length`.
   5. Buang duplikat.
   6. Escape HTML.
   7. Pasang `feedName` sesuai indeks feed.
5. **Gabung dan pilih.** Gabungkan post semua feed sesuai urutan `feed_list`. Kalau sorting aktif, urutkan berdasarkan tanggal (post tanpa tanggal selalu di belakang; tanggal sama mempertahankan urutan asal). Kalau sorting mati dan `reverse_order=true`, balik seluruh daftar. Ambil `max_post_count` teratas.
6. **Kosong?** Kalau tidak ada post: catat `0 blog posts fetched`, jangan sentuh README atau git, exit 1 kalau ada feed gagal, selain itu exit 0.
7. **Render.** Susun teks blok dari template.
8. **Mode output.** Kalau `output_only=true`: tulis output `results` dan file JSON, exit (1 kalau ada feed gagal).
9. **Git pull.** Kalau berjalan di Actions atau `--commit`, jalankan `git config pull.rebase true` dan `git pull` sebelum membaca README.
10. **Tulis README.** Untuk tiap `readme_path`: baca file, cari penanda, sisipkan blok, tulis hanya kalau isinya berubah. Penanda tidak ditemukan → error, exit 1.
11. **Commit atau keepalive.**
    - Ada perubahan dan `skip_commit` bukan `"true"` → `git add` path README, commit dengan pesan dan identitas komitter, lalu push.
    - Selain itu, kalau `enable_keepalive=true`: kalau commit terakhir lebih dari 50 hari lalu, buat empty commit dengan `dummy_commit_message` lalu push. Kalau belum 50 hari, catat `No change detected, skipping`.
    - Di lokal tanpa `--commit`, langkah ini dilewati.
12. **Exit.** Exit 1 kalau ada feed gagal atau langkah fatal gagal (README, git), selain itu 0. Perubahan README dari feed yang berhasil tetap ditulis walaupun feed lain gagal.

## Format data post

Format feed dikenali dari root element dan namespace, bukan dari prefix: Atom (`<feed>`), RSS 2.0 dan 0.9 (`<rss version="2…">`, `<rss version="0.9…">`), RSS 1.0/RDF (`<rdf:RDF>`). RSS 0.9 dan 1.0 diperlakukan seperti RSS 2.0 untuk field yang sama.

| Field post | RSS | Atom | Catatan |
|---|---|---|---|
| `title` | `<title>` | `<title>` | Teks di-trim. |
| `url` | `<link>` | `<link rel="alternate">`, kalau tidak ada pakai `<link>` pertama | Teks di-trim. |
| `description` | `<description>` | `<content>` | Tidak memakai `content:encoded` atau `<summary>`, sama seperti upstream. Default `""`. |
| tanggal internal | `<pubDate>`, fallback `<dc:date>` | `<published>`, fallback `<updated>` | Tidak wajib ada. |
| `categories` | semua `<category>` | semua `<category term="…">` | RSS: teks elemen (atribut diabaikan). |
| author internal | `<author>` | `<author><name>` | Hanya untuk filter komentar. |
| custom tag | elemen anak dengan nama tag sesuai `custom_tags` | sama | Nilai = teks elemen. Prefix namespace ditulis apa adanya (`media:content`). Elemen tanpa teks dianggap tidak ada. |
| `feedName` | dari `feed_names` | sama | Tidak di-escape. |

Tanggal diparse ke UTC dari ISO 8601, RFC 2822/RFC 1123 (`Tue, 01 Dec 2026 10:00:00 GMT`), atau asctime (`Tue Dec  1 10:00:00 2026`). Tanggal yang tidak bisa diparse dianggap tidak ada dan tidak membuat feed gagal. Saat sorting mati, tanggal tetap diparse untuk `$date` dan `filter_dates`, tapi tidak masuk output `results`.

Encoding response: UTF-8 default; `iso-8859-1`/`latin1` dan `us-ascii` dikonversi ke UTF-8 berdasarkan charset di `Content-Type` atau deklarasi XML. Charset lain → feed gagal dengan pesan jelas.

## Template

### Variabel

Template berjalan per post, lalu hasil semua post digabung tanpa pemisah tambahan.

| Variabel | Isi |
|---|---|
| `$title` | Title post (setelah potong dan escape). |
| `$url` | URL post. |
| `$description` | Description post. |
| `$date` | Tanggal sesuai `date_format`; kosong kalau post tidak punya tanggal. |
| `$counter` | Nomor urut mulai 1 di daftar akhir. |
| `$feedName` | Nama feed; kosong kalau tidak diset. |
| `$categories` | Kategori sesuai `categories_template`. |
| `$newline` | Satu newline. |
| `$randomEmoji(a,b,c)` | Satu emoji acak per post (deterministik). |
| `$emojiKey(a,b,c)` | Emoji berdasarkan nomor urut post. |
| `$namaVariabel` | Nilai custom tag; kosong kalau tidak ada. |

Penggantian dilakukan satu kali jalan (*single pass*): nilai yang sudah disisipkan tidak dipindai ulang. Nama variabel hanya diganti kalau diikuti karakter bukan huruf, angka, atau `_`. `$` yang tidak dikenal dibiarkan apa adanya. Nama custom tag tidak boleh sama dengan nama variabel bawaan.

### Template default

Kalau `template=default`, blok yang dihasilkan untuk N post adalah:

```text
\n- [title](url)\n- [title](url)\n
```

yaitu diawali newline, tiap post satu baris `- [title](url)`, dan diakhiri newline. Contoh untuk dua post: `"\n- [A](a)\n- [B](b)\n"`.

Kalau `template` berisi teks lain, teks itu dipakai apa adanya setelah variabel diganti. Tidak ada newline otomatis; penulis template memakai `$newline` sendiri.

### Kategori

- `categories_template=default`: `$categories` menjadi kategori digabung `", "`; tanpa kategori menjadi `""`.
- Nilai lain: untuk tiap kategori, `$category` diganti kategori itu, lalu semua hasilnya digabung. Contoh `<code>$category</code> ` untuk dua kategori menghasilkan `<code>satu</code> <code>dua</code> `.
- Kategori tidak di-escape HTML.

### Emoji

Parameter diambil dari kemunculan pertama `$randomEmoji(...)` atau `$emojiKey(...)`: teks di dalam tanda kurung dipisah koma lalu di-trim. Semua kemunculan di template memakai pilihan yang sama untuk satu post.

- `$emojiKey(a,b,c)`: post indeks 0 memakai pilihan pertama, indeks 1 pilihan kedua, dan seterusnya dengan modulo jumlah pilihan.
- `$randomEmoji(a,b,c)`: indeks pilihan = angka dari 8 byte pertama SHA-256 atas `"blog-post-workflow:" + benih`, modulo jumlah pilihan. Benih = `(rand_seed kalau diisi, selain itu GITHUB_REPOSITORY saat di Actions, selain itu "example") + indeks post`. Deterministik: konfigurasi dan daftar post yang sama selalu memberi emoji yang sama, dan bisa diubah dengan `rand_seed`.
- Kalau kurung tutup tidak ada, kemunculan itu dibiarkan apa adanya.

### Format tanggal

Semua waktu UTC. Prefix `UTC:` (atau `GMT:`) di awal mask dibuang dan tidak ditampilkan; tidak ada prefix berarti UTC juga (runner GitHub berjalan di UTC). Token mengikuti `dateformat` npm:

| Token | Arti | Contoh untuk 2026-12-31 07:05:09 UTC |
|---|---|---|
| `d`, `dd` | Tanggal 1-31 tanpa/dengan nol | `31`, `31` |
| `ddd`, `dddd` | Nama hari singkat/panjang (Inggris) | `Thu`, `Thursday` |
| `DDD`, `DDDD` | `Ysd`/`Tdy`/`Tmw` relatif hari ini, fallback ke `ddd`/`dddd` | `Thu` |
| `m`, `mm`, `mmm`, `mmmm` | Bulan angka / singkat / panjang | `12`, `12`, `Dec`, `December` |
| `yy`, `yyyy` | Tahun 2/4 digit | `26`, `2026` |
| `h`, `hh`, `H`, `HH` | Jam 12/24 jam tanpa/dengan nol | `7`, `07`, `7`, `07` |
| `M`, `MM` | Menit tanpa/dengan nol | `5`, `05` |
| `s`, `ss`, `l`, `L` | Detik, milidetik 3/2 digit | `9`, `09`, `000`, `00` |
| `t`, `tt`, `T`, `TT` | Penanda AM/PM kecil/besar | `a`, `am`, `A`, `AM` |
| `S` | Akhiran ordinal | `st` |
| `N` | Hari ISO 1-7 (Senin = 1) | `4` |
| `W`, `WW` | Minggu ISO tanpa/dengan nol | `53`, `53` |
| `o`, `p` | Offset zona waktu | `+0000`, `+00:00` |
| `Z` | Nama zona | `UTC` |
| `'…'`, `"…"` | Teks literal (tanda kutip dibuang) | |

Karakter lain disalin apa adanya. Named mask (`isoDateTime`, `shortDate`, dan sebagainya) tidak didukung; pakai token langsung.

## Filter dan validasi

### Filter komentar

`filter_comments` dipisah koma. Entri `stackoverflow` atau `stackexchange` mengaktifkan filter itu; bentuk `sumber/pola/` mengganti pola default (`Comment by $author`), misalnya `stackoverflow/Comment by $author/`. Pola terakhir yang menang kalau sumber yang sama ditulis dua kali.

- StackOverflow: post dibuang kalau host URL-nya persis `stackoverflow.com` dan title-nya diawali pola dengan `$author` diganti author item.
- StackExchange: sama, host persis `stackexchange.com`.
- Author kosong diganti string kosong.

### Filter tanggal

`filter_dates` boleh kosong, atau salah satu:

- `daysAgo/N/`: post lolos kalau tanggalnya ≥ sekarang − N hari. N bilangan bulat ≥ 0.
- `currentMonth`: bulan dan tahun tanggal post sama dengan bulan dan tahun sekarang (UTC).
- `currentYear`: tahun tanggal post sama dengan tahun sekarang (UTC).

Post tanpa tanggal selalu lolos.

### Remove duplicates

Kalau `remove_duplicates=true`, post dibuang kalau title-nya (setelah trim) sudah muncul di post sebelumnya, atau description-nya (setelah trim) sudah muncul. Title/description kosong tidak dicatat. Pengecekan berlaku untuk seluruh run, lintas feed, sesuai urutan feed lalu item; post pertama yang lolos dipertahankan. Pengecekan dilakukan setelah pemotongan (`*_max_length`) dan sebelum escape HTML.

### Validasi item

Saat `disable_item_validation=false` (default):

- Tanpa `url`: post dibuang dengan warning; feed tetap sukses.
- Tanpa `title`: warning, lalu title diganti `[No Title] - <segmen terakhir URL>`; kalau URL tidak punya segmen, `Post without title`.
- Tanpa tanggal: dibiarkan, diurutkan di belakang saat sorting.

Saat `disable_item_validation=true`: field yang tidak ada dibiarkan string kosong, tanpa warning.

### Escape HTML dan pemotongan

- Escape berlaku saat `disable_html_encoding` bukan `"true"`, setelah truncate. Karakter yang di-escape: `&` → `&amp;`, `<` → `&lt;`, `>` → `&gt;`, `'` → `&#39;`, `"` → `&quot;`, `(` → `&lpar;`, `)` → `&rpar;`. Urutan penting: `&` pertama.
- Yang di-escape hanya `title`, `description`, dan nilai custom tag. `url`, `categories`, `feedName` tidak.
- Truncate: trim dulu, ambil N grapheme, kalau panjangnya melebihi N hasilnya di-trim lagi lalu ditambah `...`. Panjang ≤ N tidak berubah. N = 0 menghasilkan `...`.

## README

Penanda yang dicari untuk `comment_tag_name=NAMA`:

```markdown
<!-- NAMA:START -->
<!-- NAMA:END -->
```

Pencarian persis seperti upstream: cari `<!-- NAMA:START` pertama, lalu `-->` pertama sesudahnya, lalu `<!-- NAMA:END` pertama sesudahnya. Kalau salah satu tidak ada → error yang menyebut nama penanda, exit 1, tidak ada file ditulis.

Isi yang diganti hanya bagian antara akhir komentar START dan awal komentar END:

```text
sebelum  + isi_baru_sebelum_penutup_START + ("\n" kalau tag_post_pre_newline) + blok + ("\n" kalau tag_post_pre_newline) + mulai_dari_komentar_END + sesudah
```

Karakter lain di file tidak diubah. Beberapa `readme_path` diproses berurutan dengan blok yang sama; file hanya ditulis kalau hasilnya berbeda dari isi lama.

## Git dan keepalive

Semua perintah git dijalankan lewat `System.cmd` dengan path relatif terhadap direktori kerja.

- Pull: `git config pull.rebase true` lalu `git pull`. Hanya saat di Actions atau `--commit`.
- Commit: `git -c user.name=... -c user.email=... commit -m <commit_message>` atas path README yang dikonfigurasi.
- Push: token dikirim lewat environment `GIT_CONFIG_COUNT/KEY_0/VALUE_0` sebagai header `Authorization: Basic base64("x-access-token:" + token)`, bukan dengan menempel token di URL remote. Remote tetap `origin`. Fallback kalau `gh_token` kosong: tetap `git push` memakai kredensial checkout yang ada.
- Kalau `actions/checkout` sudah menyimpan header Authorization lokal (default `persist-credentials: true`) dengan token yang sama, header itu dipakai apa adanya; kalau tokennya berbeda, header lokal dilepas sementara selama push lalu dikembalikan. Ini mencegah dua header Authorization yang ditolak GitHub dengan 400 `Duplicate header: "Authorization"`.
- Push gagal dengan 403/permission denied → log menyebut `permissions: contents: write`, lalu exit 1.
- Keepalive: baca waktu commit terakhir (`git log -1 --format=%ct`). Kalau tidak ada commit atau umurnya ≤ 50 hari, tidak ada yang dilakukan. Kalau > 50 hari, buat empty commit (`git commit --allow-empty -m <dummy_commit_message>`) dengan identitas komitter lalu push. Keepalive tetap jalan saat `skip_commit=true`, sama seperti upstream; matikan lewat `enable_keepalive=false`.

## Error dan exit code

- Exit 0: selesai, termasuk saat tidak ada perubahan README.
- Exit 1: input tidak valid, README atau penanda tidak ditemukan, gagal baca/tulis file, git pull/commit/push gagal, atau minimal satu feed gagal setelah semua percobaan. Feed yang gagal tidak membatalkan feed lain dan tetap ada percobaan menulis README.
- Log ditulis ke stdout; error memakai format anotasi GitHub `::error::` saat `GITHUB_ACTIONS=true`, warning memakai `::warning::`, selain itu `error: ` / `warning: `. Pesan baru di-escape sesuai aturan anotasi (`%` → `%25`, newline → `%0A`, `\r` → `%0D`).
- Token tidak pernah muncul di log atau pesan error.

## Arsitektur

```text
lib/
  blog_post_workflow.ex
  blog_post_workflow/
    cli.ex          # flag CLI, panggil Pipeline, tentukan exit code
    action.ex       # environment GitHub: input, GITHUB_OUTPUT, anotasi
    options.ex      # struct opsi + validasi
    pipeline.ex     # urutan langkah, hasil {status, exit_code}
    feed.ex         # fetch + retry + charset + parse XML jadi item mentah
    feed/parser.ex  # handler Saxy untuk Atom, RSS 0.9/1.0/2.0
    post.ex         # struct post + normalisasi item -> post
    filter.ex       # filter komentar, filter tanggal, duplikat
    template.ex     # tokenizer single-pass, template default, kategori, emoji
    date_format.ex  # token dateformat
    readme.ex       # cari penanda dan sisipkan blok
    git.ex          # pull, commit, push, keepalive
    log.ex          # info/warning/error + anotasi GitHub
```

Data yang mengalir:

```text
input map -> Options -> [feed URL]
  -> Feed.fetch_parse (paralel) -> [item mentah] + [error feed]
  -> Post.normalize -> Filter -> Post.transform -> [post]
  -> sort/select -> Template.render -> blok teks
  -> output_only ? output : Readme.update -> Git
```

`Pipeline.run(options, deps)` menerima *dependency* yang bisa diganti saat tes: `http`, `clock`, `fs`, `git`, `output`, `repo`. Versi produksi memakai Req, `DateTime.utc_now/0`, filesystem asli, `Git`, `Action`, dan `System.get_env("GITHUB_REPOSITORY")`. Fungsi murni (parser, template, filter, date format, readme) tidak menyentuh IO sama sekali.

Dependensi runtime: `req` (HTTP), `saxy` (XML), `jason` (JSON untuk input/output). Dependensi dev/test: `credo`, `dialyxir`, `styler`.

## Pengujian

- **Unit murni**: options, parser feed dengan fixture XML (RSS 2.0, RSS 0.9, RSS 1.0, Atom, CDATA, entity, custom tag, kategori, tanggal berbagai format, XML rusak, bukan feed), filter, duplikat, truncate unicode, escape HTML, template semua variabel, date format semua token, readme (penanda ada/tidak, beberapa path, pre-newline).
- **Feed**: `Req.Test` stub untuk 200, 4xx, 5xx, redirect, timeout, XML invalid, charset latin1, retry (jumlah percobaan dan jeda dicatat lewat `clock` palsu).
- **Golden**: port snapshot upstream yang relevan (default, custom template, categories, categories_template, counter, feed names, emojiKey, random emoji, sort asc/desc, reverse, max count, multiple feed, duplicate, truncated title/description, validation, tanpa filter, custom tags, output_only) dan bandingkan blok README atau JSON `results` persis.
- **Git**: repo sementara + bare repo lokal sebagai remote; cek commit message, author, file yang diubah, `skip_commit`, keepalive dengan jam palsu (≤ 50 hari vs > 50 hari), pull rebase, penolakan push (hook) menghasilkan pesan yang benar.
- **CLI**: `INPUTS_JSON` dan flag, `--help`, exit code.
- **CI** (`.github/workflows/ci.yml`): Elixir tertua 1.15.8/OTP 26, Elixir sekarang 1.20.5/OTP 29 dengan `format --check-formatted` dan `credo --strict`, plus Dialyzer dengan cache PLT.

## Rencana pengerjaan

1. **Selesai**: kerangka Mix, dependensi, formatter, Dialyzer, Credo, CI, CLI, spec ini.
2. **Selesai**: Options, Action (`INPUTS_JSON`/`INPUT_*`, `GITHUB_OUTPUT`, anotasi), Log.
3. **Selesai**: Feed fetch (Req), parser Saxy (Atom + RSS), Post.
4. **Selesai**: Filter, transform, sort/select, Template, DateFormat.
5. **Selesai**: Readme, mode `output_only`.
6. **Selesai**: Git pull/commit/push + keepalive.
7. **Selesai**: `action.yml` composite + build escript; repo GitHub `muzhawir/blog-post-workflow` dibuat private, `main` di-push, tag `v1.0.0` dibuat, dan CI sukses di runner GitHub. **Belum**: repo dijadikan public, branch protection, action diuji di repo demo lewat `workflow_dispatch` dan `schedule`, dan output `results` dibaca `jq` di sana.

Syarat selesai versi pertama: semua input di atas berfungsi kecuali `item_exec` yang ditolak jelas; `mix compile --warnings-as-errors`, `mix format --check-formatted`, `mix credo --strict`, `mix dialyzer`, dan `mix test` hijau; action terbukti memperbarui README di repo demo dan output `results` bisa dibaca `jq`.

## Perbedaan dengan versi JavaScript

| Hal | Versi JavaScript | Versi Elixir | Alasan |
|---|---|---|---|
| `item_exec` | Menjalankan kode JavaScript bebas per item | Tidak didukung; input ditolak | Butuh mesin JS (runtime atau NIF) dan membuka eksekusi kode dari input. |
| `remove_duplicates` | Hanya dalam satu feed | Lintas semua feed | README menjanjikan duplikat lintas sumber; perilaku lama adalah bug. |
| Validasi item | `reject` di dalam `map` tidak berefek | Tanpa link dibuang, tanpa title pakai fallback, sesuai aturan di atas | Perilaku yang dijanjikan kode lama tidak pernah terjadi. |
| Input tidak valid | Sering jatuh ke default/NaN | Ditolak dengan pesan jelas | Lebih mudah didiagnosis; tidak mengubah konfigurasi yang valid. |
| `output_only` | Masih menjalankan `git pull` | Tidak menyentuh git | Mode output tidak perlu repo; tetap berfungsi tanpa checkout. |
| Template | Replace berurutan; nilai bisa memicu replace berikutnya | Single pass | Nilai post tidak boleh ditafsirkan sebagai template. |
| Truncate | Per code point JavaScript | Per grapheme | Emoji dan combining character tidak terpotong di tengah. |
| `$randomEmoji` | PRNG `random-seed` npm | SHA-256 dari benih + indeks | Deterministik, stabil antar versi OTP, tanpa dependensi tambahan. Urutan emoji bisa berbeda dari upstream. |
| `$date` tanpa tanggal / saat sorting mati | Bergantung `dateFormat(undefined)` | Tanggal diparse selalu; kosong kalau tidak ada | Hasil jelas dan tetap cocok untuk filter tanggal. |
| Kategori Atom | Tidak dibaca | Dibaca dari `category term` | Feed Atom standar punya kategori. |
| Tanggal RSS 1.0 | `<dc:date>` tidak dipakai untuk sorting | `<dc:date>` dipakai kalau `<pubDate>` tidak ada | RSS 1.0 tidak punya `pubDate`. |
| Keepalive | Paket `keepalive-workflow` | Empty commit lewat git | Tanpa dependensi dan token tetap tidak bocor di URL remote. |
| Charset selain UTF-8/latin1/ascii | Didukung sebagian oleh Node | Charset lain → feed gagal | Hindari tabel konversi besar di versi pertama. |
| Atom `content type="xhtml"` | Diserialkan kembali jadi HTML | Teksnya saja | Konten XHTML bersarang jarang; bisa ditambah kalau perlu. |

## Keputusan yang sudah diambil

- **`item_exec`**: dibuang permanen. Input yang diisi ditolak dengan pesan jelas; tidak ada eksekusi kode dari input.
- **Kemasan action**: composite + escript. Image Docker di GHCR baru dipertimbangkan kalau overhead 30-60 detik per run mengganggu; pipeline tidak terpengaruh.
- **Repo**: sudah dibuat sebagai `muzhawir/blog-post-workflow` dan masih private atas permintaan pemilik. Branch protection dan uji di repo demo menunggu repo dijadikan public.
- **Keepalive**: tetap jalan saat `skip_commit=true`, sama seperti upstream; matikan lewat `enable_keepalive=false`.
- **Format tanggal**: hanya token `dateformat` dengan waktu UTC; named mask dan zona lain tidak didukung.
- **Feed non-UTF-8**: hanya UTF-8, US-ASCII, dan ISO-8859-1/latin1; charset lain (termasuk windows-1252) membuat feed gagal dengan pesan jelas.
- **Rilis**: satu versi saja, tag `v1.0.0` (tanpa tag mengambang `v1`). Versi berikutnya memakai tag tetap seperti `v1.0.1` atau `v1.1.0`, dibuat manual saat rilis; belum ada workflow rilis otomatis.
