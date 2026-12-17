# Final Architecture & Analytical Report: Time-Windowed Cloud Data Platform

> **Draf.** Isi semua bagian bertanda `[ISI]`, hapus catatan seperti ini, baru ekspor ke `Report_FinalProject_IPSD_GroupX.pdf`.

## 1. Identitas Tim & Matriks Atribusi

Kelompok: `[ISI]` · Mata kuliah: Infrastructure and Platforms Data Science · Dosen: Reinal Ariyuda

| Anggota | NIM | Role | Commit | Modul PySpark | Tabel SQL | Komponen Streamlit | Bagian laporan |
|---|---|---|---|---|---|---|---|
| Airlangga Pradana Prakusa | L200240178 | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` |
| `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` |
| `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` | `[ISI]` |

Role 4 (arsitektur, QA, laporan) dikerjakan semua anggota.

## 2. Problem Framing & Arsitektur

**Tujuan analitik:** (a) bagaimana sebaran gempa menurut waktu, wilayah, magnitudo, dan kedalaman dalam suatu window UTC; (b) apakah kedalaman berhubungan dengan skor significance dan flag tsunami; (c) seberapa baik kualitas data sumber.

![Diagram arsitektur](arsitektur.png)

**Batas keamanan:** kredensial hanya disimpan di Colab Secrets dan Streamlit Secrets; koneksi database memakai TLS; dashboard sebaiknya memakai user read-only.

**Perubahan dari spesifikasi:** database memakai Neon sebagai pengganti Supabase, dengan izin dosen. `[ISI: lampirkan bukti izin]`

## 3. Code Snippet Beranotasi

### 3.1 UTC Ingestion
```python
offset, got = 1, 0
while True:
    page = request_json(session, "query", {
        "format": "geojson", "starttime": iso(chunk_start), "endtime": iso(chunk_end),
        "orderby": "time-asc", "limit": PAGE_SIZE, "offset": offset,
    })["features"]
    features.extend(page)
    if len(page) < PAGE_SIZE:
        break
    offset += PAGE_SIZE
```
| Perintah | Fungsi dan alasan |
|---|---|
| `starttime`, `endtime` | Batas UTC eksplisit per sub-window harian |
| `limit`, `offset` | Pagination; `offset` mulai dari 1 |
| `orderby=time-asc` | Urutan halaman dibuat konsisten |
| `len(page) < PAGE_SIZE` | Halaman tidak penuh berarti data habis |
| `request_json` | Retry dengan exponential backoff untuk timeout, 429, 5xx |

`endtime` API bersifat inklusif, sehingga filter half-open `[start, end)` diterapkan ulang di PySpark.

### 3.2 PySpark Quality Gates & Feature Engineering
```python
newest = Window.partitionBy("_key").orderBy(F.col("updated_ms").desc_nulls_last())
dedup = keyed.withColumn("_rn", F.row_number().over(newest)).filter("_rn = 1")

reasons = F.concat_ws(";",
    rule((F.col("time_ms") < start_ms) | (F.col("time_ms") >= end_ms), "time_outside_window"),
    rule(F.col("magnitude") < 0, "negative_magnitude"),
    ...)
valid = flagged.filter(F.col("rejection_reasons") == "")
```
| Perintah | Fungsi dan alasan |
|---|---|
| `RAW_SCHEMA` | Schema eksplisit; tipe tidak bergantung pada inferensi |
| `row_number().over(newest)` | Satu baris per ID, versi `updated` terbaru |
| `>= end_ms` | Batas akhir eksklusif |
| `concat_ws` | Menggabungkan semua alasan penolakan; `NULL` otomatis dilewati |
| `timestamp_millis` | Epoch milidetik menjadi timestamp (session timezone UTC) |
| `when/otherwise` | Tier magnitudo (<4, 4–<5, 5–<6, ≥6) dan zona kedalaman (<70, 70–300, >300) |
| `split` / `regexp_replace` | Ekstraksi wilayah dari teks `place` |

### 3.3 Multi-Dimensional Aggregations
```python
"summary_time":   fact.groupBy("event_date_utc", "hour_utc").agg(count, avg_mag, max_mag),
"summary_region": fact.groupBy("region").agg(count, avg_mag, max_mag, avg_depth, tsunami),
```
Agregasi dihitung dari **seluruh** fact table setelah upsert, bukan hanya batch run terakhir, sehingga window yang tumpang tindih tidak menghasilkan angka ganda. `DELETE` lalu `INSERT` berada dalam transaksi yang sama, jadi dashboard tidak melihat tabel setengah terisi.

### 3.4 Idempotent Load & Audit
```sql
INSERT INTO fact_earthquakes (...) VALUES %s
ON CONFLICT (event_id) DO UPDATE SET ..., loaded_at = now()
WHERE fact_earthquakes.updated_time IS NULL
   OR EXCLUDED.updated_time >= fact_earthquakes.updated_time
RETURNING (xmax = 0)
```
| Perintah | Fungsi dan alasan |
|---|---|
| `ON CONFLICT (event_id)` | ID yang sudah ada diperbarui, bukan diduplikasi |
| `WHERE ... >=` | Data lama tidak menimpa data yang lebih baru |
| `RETURNING (xmax = 0)` | Membedakan insert dan update (perilaku internal PostgreSQL) |
| `pg_advisory_xact_lock` | Mencegah dua run me-load bersamaan |
| Status `RUNNING` → `SUCCESS`/`FAILED` | Run gagal tetap tercatat; data di-rollback |

### 3.5 Streamlit Filtering & Caching
```python
@st.cache_data(ttl=300)
def run_query(sql): ...

mask = events["event_time"].between(*t_range) & events["magnitude"].between(*mag_range) & ...
view = events[mask]
```
`cache_data(ttl=300)` menghindari query pada setiap interaksi; data paling lama tertinggal 5 menit atau sampai tombol *Muat ulang data* ditekan. Filter digabung dengan operator `&` sehingga seluruh KPI dan grafik memakai subset yang sama.

## 4. Keputusan Desain & Justifikasi

**Micro-batch time window vs streaming.** API diakses dengan request/response berdasarkan rentang waktu, dan analisisnya tidak butuh latensi detik. Window berparameter bisa diulang dan diaudit. Update inkremental: jalankan window baru yang sedikit tumpang tindih; upsert menangani revisi. Kekurangannya: data tidak real-time.

**PySpark vs Pandas.** PySpark memberi schema eksplisit, lazy transformation, dan logika yang bisa dipindah ke cluster. Untuk volume proyek ini (ribuan baris) Pandas lebih sederhana dan kemungkinan lebih cepat. Penulisan database masih lewat `collect()` di driver, jadi skalabilitas belum penuh.

**Neon pooled vs direct connection.** Pooled (PgBouncer, transaction mode) dipakai Streamlit karena banyak koneksi pendek; aplikasi tidak bergantung pada state sesi. ETL memakai direct connection karena hanya satu koneksi pada satu waktu. Transaction mode tidak mendukung `SET` tingkat sesi dan tabel sementara lintas transaksi.

**UPSERT vs append/overwrite.** Append menggandakan data pada run ulang; overwrite menghapus window lain. Upsert mempertahankan primary key dan menyerap revisi.

**Database-backed vs direct API.** Dashboard tidak terpengaruh rate limit atau gangguan API, data sudah tervalidasi, dan riwayat tersimpan. Kekurangannya: kesegaran data bergantung pada jadwal ETL.

## 5. Bukti Verifikasi

| Gambar | Isi | Screenshot |
|---|---|---|
| 1 | Neon Tables: fact, summary, audit terisi | `[ISI]` |
| 2 | Query 1–5 dari `verification.sql` setelah re-run (nol duplikat) | `[ISI]` |
| 3 | Dashboard live: filter rentang tanggal UTC | `[ISI]` |
| 4 | Filter wilayah + tier magnitudo | `[ISI]` |
| 5 | Filter tier kedalaman + tsunami/alert | `[ISI]` |

### Matriks pengujian QA (diisi dari run nyata)

| No | Skenario | Hasil yang diharapkan | Hasil aktual |
|---|---|---|---|
| 1 | Event tepat di `start` / tepat di `end` (notebook section 6) | Diterima / ditolak | `[ISI]` |
| 2 | Run ulang window sama | `inserted=0` kecuali sumber bertambah, nol duplikat | `[ISI]` |
| 3 | Perluas window 1 hari | Hanya event hari tambahan yang insert | `[ISI]` |
| 4 | Window kosong (tahun mendatang) | `SUCCESS`, raw 0 | `[ISI]` |
| 5 | Password salah di dashboard | Pesan error tanpa membocorkan kredensial | `[ISI]` |
| 6 | Filter tanpa hasil | Pesan "tidak ada event" | `[ISI]` |

## 6. Temuan, Keterbatasan & Pengembangan

### 6.1 UTC windowing
Window: `[ISI]`. Event pertama/terakhir: `[ISI, query 7]`. Hasil run ulang dan perluasan: `[ISI, query 3]`.

### 6.2 Data quality
| Aturan | Jumlah ditolak |
|---|---|
| `[ISI, query 6]` | `[ISI]` |

Atribut dengan null tertinggi: `[ISI, notebook section 10]`.
Record tanpa magnitudo, kedalaman, waktu, atau koordinat di-drop karena mengimputasi besaran fisik akan menciptakan data palsu. `alert` kosong diisi `none`.
Aturan tolak nilai negatif mengikuti spesifikasi, padahal magnitudo sangat kecil dan kedalaman sangat dangkal bisa sah bernilai negatif. Dampaknya: `[ISI jumlah dan persentase]`.

### 6.3 Insight lintas dimensi
`[ISI, query 8 dan 9]`. Bandingkan di dalam tier magnitudo yang sama, karena flag tsunami dan significance sangat dipengaruhi magnitudo. Flag tsunami bukan bukti tsunami terjadi, dan korelasi di sini bukan sebab-akibat.

### 6.4 Skalabilitas: 12 hari → 1 tahun
| Bottleneck | Mengapa | Perbaikan |
|---|---|---|
| Memori driver | Fitur mentah, `collect()`, dan agregasi ulang seluruh fact ada di driver | Proses per bulan; JDBC write ke staging lalu upsert; agregasi inkremental atau di SQL |
| Waktu ingestion | Request berurutan, minimal satu per hari | Paralelisme terbatas dengan menghormati rate limit |
| Dashboard | Memuat seluruh fact ke memori | Filter dan agregasi di SQL; paginasi data explorer |
| Database | Kuota storage dan compute paket gratis; batas koneksi pooler | Cek batas paket Neon; partisi per bulan; index sesuai query |
| Cache | TTL 300 detik memicu muat ulang penuh | TTL lebih panjang atau invalidasi berdasarkan `run_id` terakhir |

### 6.5 Keterbatasan
- Trigger manual, tanpa orkestrasi terjadwal.
- Ekstraksi wilayah berbasis teks: tingkat detail tidak seragam (negara, negara bagian AS, atau nama laut).
- Event yang dihapus atau berganti ID di sumber tidak terdeteksi.
- Jika run terputus paksa (runtime Colab mati), baris audit bisa tertinggal berstatus `RUNNING`.

### 6.6 Pengembangan
Penjadwalan (GitHub Actions atau Airflow) dengan window yang tumpang tindih, reverse geocoding berbasis polygon negara, unit test otomatis, dan notifikasi saat run gagal.
