# Time-Windowed Cloud Data Platform (Gempa USGS)

USGS Earthquake API → PySpark (Google Colab) → Neon PostgreSQL → Streamlit Community Cloud

- **Dashboard live:** `[ISI URL Streamlit]`
- **Repository:** `[ISI URL GitHub]`

## Struktur
| File | Fungsi |
|---|---|
| `notebooks/etl_pipeline.ipynb` | Ingestion, quality gate, feature engineering, load, agregasi, audit |
| `sql/schema.sql` | DDL fact, quarantine, summary, audit |
| `sql/verification.sql` | Query bukti verifikasi |
| `app.py`, `requirements.txt` | Dashboard |

## Cara menjalankan

### 1. Neon
1. Buat project, buka **SQL Editor**, jalankan `sql/schema.sql`.
2. (Disarankan) Jalankan bagian opsional di akhir script untuk membuat user read-only `dashboard_ro`.
3. Di tombol **Connect**, salin dua connection string: *direct* (untuk Colab) dan *pooled* (host berakhiran `-pooler`, untuk Streamlit, idealnya dengan user `dashboard_ro`).

### 2. Colab
1. Upload `notebooks/etl_pipeline.ipynb`.
2. **Secrets** → `DATABASE_URL` = connection string direct → aktifkan *Notebook access*.
3. **Runtime > Run all**. Section 9 me-load data, section 11 menguji idempotency.
4. **File > Download > .ipynb** (output ikut tersimpan) dan taruh kembali di folder `notebooks/`.

### 3. GitHub
Upload semua file ke repository publik. `.streamlit/secrets.toml` sudah masuk `.gitignore`; jangan pernah commit password. Setiap anggota commit bagiannya dari akunnya sendiri.

### 4. Streamlit Community Cloud
1. **Create app** → pilih repository, main file `app.py`. Pilih Python 3.12 di *Advanced settings*.
2. Di **Secrets**, isi seperti `.streamlit/secrets.toml.example` (pakai connection string pooled).
3. Deploy, lalu coba semua filter.

### 5. Verifikasi
Jalankan `sql/verification.sql` di Neon, satu query per satu, dan screenshot hasilnya. Jika user `dashboard_ro` dibuat sebelum ada tabel baru, ulangi perintah `GRANT`.

## Perilaku pipeline
- Window half-open `[start, end)` dalam UTC.
- Upsert dengan `event_id` sebagai primary key. Pada run ulang, `updated_count` berarti baris yang ditulis ulang, belum tentu isinya berubah.
- Event yang dihapus USGS atau berganti ID tidak otomatis dihapus dari fact table.
