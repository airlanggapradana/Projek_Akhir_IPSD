-- Time-Windowed Cloud Data Platform: DDL PostgreSQL (Neon)
-- Jalankan sekali di Neon Console > SQL Editor. Aman dijalankan ulang.

CREATE TABLE IF NOT EXISTS audit_pipeline_runs (
    run_id                 TEXT PRIMARY KEY,
    window_start_utc       TIMESTAMPTZ NOT NULL,
    window_end_utc         TIMESTAMPTZ NOT NULL,          -- eksklusif
    raw_count              INTEGER,
    clean_count            INTEGER,
    rejected_count         INTEGER,
    duplicate_count        INTEGER,
    inserted_count         INTEGER,
    updated_count          INTEGER,
    execution_duration_sec NUMERIC(10,2),
    status                 TEXT NOT NULL CHECK (status IN ('RUNNING','SUCCESS','FAILED')),
    error_message          TEXT,
    created_at             TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS fact_earthquakes (
    event_id       TEXT PRIMARY KEY,
    event_time     TIMESTAMPTZ      NOT NULL,
    updated_time   TIMESTAMPTZ,
    event_date_utc DATE             NOT NULL,
    hour_utc       SMALLINT         NOT NULL CHECK (hour_utc BETWEEN 0 AND 23),
    day_of_week    TEXT             NOT NULL,
    magnitude      DOUBLE PRECISION NOT NULL CHECK (magnitude >= 0),
    mag_type       TEXT,
    mag_category   TEXT             NOT NULL,
    depth_km       DOUBLE PRECISION NOT NULL CHECK (depth_km >= 0),
    depth_category TEXT             NOT NULL,
    latitude       DOUBLE PRECISION NOT NULL CHECK (latitude BETWEEN -90 AND 90),
    longitude      DOUBLE PRECISION NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    place          TEXT,
    region         TEXT             NOT NULL,
    tsunami        SMALLINT         NOT NULL,
    alert          TEXT             NOT NULL,
    significance   INTEGER,
    event_type     TEXT             NOT NULL,
    status         TEXT,
    url            TEXT,
    run_id         TEXT             NOT NULL REFERENCES audit_pipeline_runs(run_id),
    loaded_at      TIMESTAMPTZ      NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_fact_event_time ON fact_earthquakes (event_time);
CREATE INDEX IF NOT EXISTS idx_fact_region     ON fact_earthquakes (region);
CREATE INDEX IF NOT EXISTS idx_fact_mag        ON fact_earthquakes (magnitude);

CREATE TABLE IF NOT EXISTS quarantine_earthquakes (
    id                BIGSERIAL PRIMARY KEY,
    run_id            TEXT NOT NULL REFERENCES audit_pipeline_runs(run_id),
    event_id          TEXT,
    rejection_reasons TEXT NOT NULL,      -- dipisah ';'
    raw_payload       JSONB,
    quarantined_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_quarantine_run ON quarantine_earthquakes (run_id);

-- Summary dihitung ulang dari SELURUH fact table pada setiap run.
CREATE TABLE IF NOT EXISTS summary_magnitude (
    mag_category  TEXT PRIMARY KEY,
    event_count   INTEGER NOT NULL,
    avg_magnitude DOUBLE PRECISION,
    max_magnitude DOUBLE PRECISION,
    avg_depth_km  DOUBLE PRECISION,
    tsunami_count INTEGER
);

CREATE TABLE IF NOT EXISTS summary_depth (
    depth_category   TEXT PRIMARY KEY,
    event_count      INTEGER NOT NULL,
    avg_magnitude    DOUBLE PRECISION,
    avg_significance DOUBLE PRECISION,
    tsunami_count    INTEGER
);

CREATE TABLE IF NOT EXISTS summary_time (
    event_date_utc DATE     NOT NULL,
    hour_utc       SMALLINT NOT NULL,
    event_count    INTEGER  NOT NULL,
    avg_magnitude  DOUBLE PRECISION,
    max_magnitude  DOUBLE PRECISION,
    PRIMARY KEY (event_date_utc, hour_utc)
);

CREATE TABLE IF NOT EXISTS summary_region (
    region        TEXT PRIMARY KEY,
    event_count   INTEGER NOT NULL,
    avg_magnitude DOUBLE PRECISION,
    max_magnitude DOUBLE PRECISION,
    avg_depth_km  DOUBLE PRECISION,
    tsunami_count INTEGER
);

-- OPSIONAL (disarankan): user read-only untuk Streamlit.
-- Ganti password, lalu hilangkan tanda komentar dan jalankan.
-- CREATE ROLE dashboard_ro LOGIN PASSWORD 'GANTI_DENGAN_PASSWORD_PANJANG';
-- GRANT USAGE ON SCHEMA public TO dashboard_ro;
-- GRANT SELECT ON ALL TABLES IN SCHEMA public TO dashboard_ro;
