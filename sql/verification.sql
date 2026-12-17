-- Jalankan di Neon SQL Editor setelah pipeline dijalankan (screenshot untuk laporan bagian 5).

-- 1. Jumlah baris per tabel
SELECT 'fact' AS tabel, count(*) AS baris FROM fact_earthquakes
UNION ALL SELECT 'quarantine', count(*) FROM quarantine_earthquakes
UNION ALL SELECT 'summary_magnitude', count(*) FROM summary_magnitude
UNION ALL SELECT 'summary_depth', count(*) FROM summary_depth
UNION ALL SELECT 'summary_time', count(*) FROM summary_time
UNION ALL SELECT 'summary_region', count(*) FROM summary_region
UNION ALL SELECT 'audit', count(*) FROM audit_pipeline_runs;

-- 2. Nol ID duplikat (hasil harus 0 baris)
SELECT event_id, count(*) FROM fact_earthquakes GROUP BY event_id HAVING count(*) > 1;

-- 3. Riwayat run: run ulang pada window sama harus inserted_count = 0
--    (kecuali sumber menambah event di antara kedua run)
SELECT run_id, window_start_utc, window_end_utc, raw_count, clean_count, rejected_count,
       duplicate_count, inserted_count, updated_count, execution_duration_sec, status
FROM audit_pipeline_runs ORDER BY created_at;

-- 4. Rekonsiliasi: raw = clean + rejected + duplicate (harus 0 baris)
SELECT run_id FROM audit_pipeline_runs
WHERE status = 'SUCCESS' AND raw_count <> clean_count + rejected_count + duplicate_count;

-- 5. Konsistensi summary vs fact (keempat angka harus sama)
SELECT (SELECT count(*) FROM fact_earthquakes)          AS fact,
       (SELECT sum(event_count) FROM summary_magnitude) AS by_magnitude,
       (SELECT sum(event_count) FROM summary_depth)     AS by_depth,
       (SELECT sum(event_count) FROM summary_region)    AS by_region;

-- 6. Kegagalan per aturan kualitas pada run terakhir yang sukses
SELECT rule, count(*) AS jumlah
FROM quarantine_earthquakes q, unnest(string_to_array(q.rejection_reasons, ';')) AS rule
WHERE q.run_id = (SELECT run_id FROM audit_pipeline_runs
                  WHERE status = 'SUCCESS' ORDER BY created_at DESC LIMIT 1)
GROUP BY rule ORDER BY jumlah DESC;

-- 7. Batas window: event pertama dan terakhir
SELECT min(event_time) AS pertama, max(event_time) AS terakhir FROM fact_earthquakes;

-- 8. Insight: kedalaman vs flag tsunami dan significance
--    Flag tsunami BUKAN bukti tsunami terjadi (lihat dokumentasi USGS).
SELECT depth_category, count(*) AS n, round(avg(magnitude)::numeric, 2) AS rata_mag,
       round(avg(significance)::numeric, 1) AS rata_sig,
       round(100.0 * avg(tsunami)::numeric, 2) AS persen_flag_tsunami
FROM fact_earthquakes WHERE event_type = 'earthquake'
GROUP BY depth_category ORDER BY n DESC;

-- 9. Insight yang sama, dikontrol per tier magnitudo (menghindari perancu magnitudo)
SELECT mag_category, depth_category, count(*) AS n,
       round(avg(significance)::numeric, 1) AS rata_sig,
       round(100.0 * avg(tsunami)::numeric, 2) AS persen_flag_tsunami
FROM fact_earthquakes WHERE event_type = 'earthquake'
GROUP BY mag_category, depth_category ORDER BY mag_category, depth_category;
