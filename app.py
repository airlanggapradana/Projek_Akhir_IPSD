"""Dashboard gempa: membaca data dari Neon PostgreSQL (tidak memanggil API USGS)."""
import math
from datetime import timedelta

import pandas as pd
import plotly.express as px
import psycopg2
import streamlit as st

st.set_page_config(page_title="Dashboard Gempa UTC Window", layout="wide")

MAG_ORDER = ["Minor", "Light", "Moderate", "Strong"]
DEPTH_ORDER = ["Shallow", "Intermediate", "Deep"]


@st.cache_data(ttl=300, show_spinner="Memuat data dari Neon...")
def run_query(sql: str) -> pd.DataFrame:
    conn = psycopg2.connect(st.secrets["DATABASE_URL"], connect_timeout=30)
    try:
        with conn, conn.cursor() as cur:
            cur.execute(sql)
            return pd.DataFrame(cur.fetchall(), columns=[c[0] for c in cur.description])
    finally:
        conn.close()


def range_slider(label: str, series: pd.Series):
    low, high = float(series.min()), float(series.max())
    low, high = math.floor(low * 10) / 10, math.ceil(high * 10) / 10  # bulatkan keluar
    if low == high:  # st.slider butuh min < max
        high = low + 0.1
    return st.sidebar.slider(label, low, high, (low, high), step=0.1)


st.title("Dashboard Gempa: Time-Windowed Data Platform")
st.caption("Sumber: USGS Earthquake Catalog. Semua waktu dalam UTC. "
           "Flag tsunami menandai gempa besar di wilayah laut, bukan bukti tsunami terjadi.")

if st.sidebar.button("Muat ulang data"):
    st.cache_data.clear()

try:
    events = run_query("SELECT * FROM fact_earthquakes ORDER BY event_time")
except Exception as exc:  # pesan asli tidak ditampilkan agar detail koneksi tidak bocor
    st.error(f"Gagal terhubung ke database ({type(exc).__name__}). Periksa DATABASE_URL di Streamlit Secrets.")
    st.stop()

if events.empty:
    st.warning("Fact table masih kosong. Jalankan notebook ETL terlebih dahulu.")
    st.stop()

events["event_time"] = pd.to_datetime(events["event_time"], utc=True).dt.tz_localize(None)

# ---------- Filter ----------
st.sidebar.header("Filter")
t_min = events["event_time"].min().floor("h").to_pydatetime()
t_max = (events["event_time"].max().floor("h") + timedelta(hours=1)).to_pydatetime()
t_range = st.sidebar.slider("Rentang waktu (UTC)", t_min, t_max, (t_min, t_max),
                            step=timedelta(hours=1), format="DD MMM HH:mm")
regions = st.sidebar.multiselect("Negara / wilayah", sorted(events["region"].unique()),
                                 placeholder="Semua wilayah")
mag_range = range_slider("Magnitudo", events["magnitude"])
mag_cats = st.sidebar.multiselect("Kategori magnitudo", MAG_ORDER, default=MAG_ORDER)
depth_range = range_slider("Kedalaman (km)", events["depth_km"])
depth_cats = st.sidebar.multiselect("Kategori kedalaman", DEPTH_ORDER, default=DEPTH_ORDER)
tsunami = st.sidebar.selectbox("Flag tsunami", ["Semua", "Ya", "Tidak"])
alerts = st.sidebar.multiselect("Level alert", sorted(events["alert"].unique()), placeholder="Semua level")
types = st.sidebar.multiselect("Tipe event", sorted(events["event_type"].unique()), placeholder="Semua tipe")

mask = (
    events["event_time"].between(t_range[0], t_range[1])
    & events["magnitude"].between(*mag_range)
    & events["depth_km"].between(*depth_range)
    & events["mag_category"].isin(mag_cats)
    & events["depth_category"].isin(depth_cats)
)
if regions:
    mask &= events["region"].isin(regions)
if tsunami != "Semua":
    mask &= events["tsunami"] == (1 if tsunami == "Ya" else 0)
if alerts:
    mask &= events["alert"].isin(alerts)
if types:
    mask &= events["event_type"].isin(types)
view = events[mask]

# ---------- KPI ----------
cols = st.columns(5)
cols[0].metric("Event (hasil filter)", f"{len(view):,}")
cols[1].metric("Total di database", f"{len(events):,}")
cols[2].metric("Magnitudo maks.", f"{view['magnitude'].max():.1f}" if len(view) else "-")
cols[3].metric("Rata-rata kedalaman", f"{view['depth_km'].mean():.0f} km" if len(view) else "-")
cols[4].metric("Flag tsunami", f"{int(view['tsunami'].sum()):,}")

tabs = st.tabs(["Tren", "Distribusi", "Wilayah", "Peta", "Data", "Riwayat run", "Summary table"])

if view.empty:
    for tab in tabs[:5]:
        tab.info("Tidak ada event yang cocok dengan filter.")
else:
    with tabs[0]:
        freq = st.radio("Granularitas", ["Harian", "Per jam"], horizontal=True)
        trend = (view.set_index("event_time").resample("D" if freq == "Harian" else "h")
                 .size().reset_index(name="jumlah"))
        st.plotly_chart(px.bar(trend, x="event_time", y="jumlah", title="Jumlah event menurut waktu (UTC)"))
        st.caption("Hari atau jam di ujung rentang filter bisa tidak penuh.")
        by_hour = view.groupby("hour_utc").size().reset_index(name="jumlah")
        st.plotly_chart(px.bar(by_hour, x="hour_utc", y="jumlah", title="Pola menurut jam UTC"))
        by_dow = view.groupby("day_of_week").size().reset_index(name="jumlah")
        st.plotly_chart(px.bar(by_dow, x="day_of_week", y="jumlah", title="Pola menurut hari",
                               category_orders={"day_of_week": ["Monday", "Tuesday", "Wednesday", "Thursday",
                                                                "Friday", "Saturday", "Sunday"]}))
    with tabs[1]:
        left, right = st.columns(2)
        left.plotly_chart(px.histogram(view, x="magnitude", color="mag_category", nbins=50,
                                       category_orders={"mag_category": MAG_ORDER}, title="Magnitudo"))
        right.plotly_chart(px.histogram(view, x="depth_km", color="depth_category", nbins=50,
                                        category_orders={"depth_category": DEPTH_ORDER}, title="Kedalaman (km)"))
        st.plotly_chart(px.scatter(view, x="depth_km", y="magnitude", color="depth_category",
                                   hover_data=["place"], title="Kedalaman vs magnitudo"))
    with tabs[2]:
        top = (view.groupby("region")
               .agg(jumlah=("event_id", "size"), mag_maks=("magnitude", "max"),
                    sig_rata=("significance", "mean"), flag_tsunami=("tsunami", "sum"))
               .reset_index())
        metric = st.selectbox("Urutkan menurut", ["jumlah", "mag_maks", "sig_rata", "flag_tsunami"])
        st.plotly_chart(px.bar(top.nlargest(15, metric).sort_values(metric), x=metric, y="region",
                               orientation="h", title="15 wilayah teratas"))
    with tabs[3]:
        fig = px.scatter_map(view.assign(ukuran=view["magnitude"] + 1), lat="latitude", lon="longitude",
                             color="depth_category", size="ukuran", size_max=14, zoom=0.6, height=600,
                             category_orders={"depth_category": DEPTH_ORDER}, hover_name="place",
                             hover_data={"magnitude": True, "depth_km": True, "event_time": True, "ukuran": False},
                             map_style="open-street-map")
        st.plotly_chart(fig)
    with tabs[4]:
        keyword = st.text_input("Cari lokasi, wilayah, atau event ID")
        table = view.drop(columns=["run_id", "loaded_at"])
        if keyword:
            hit = table[["place", "region", "event_id"]].fillna("").apply(
                lambda col: col.str.contains(keyword, case=False, regex=False)).any(axis=1)
            table = table[hit]
        st.dataframe(table.sort_values("event_time", ascending=False), hide_index=True)
        st.download_button("Unduh CSV", table.to_csv(index=False), "gempa_terfilter.csv", "text/csv")

with tabs[5]:
    st.dataframe(run_query("SELECT * FROM audit_pipeline_runs ORDER BY created_at DESC LIMIT 100"), hide_index=True)

with tabs[6]:
    st.caption("Agregasi hasil PySpark atas seluruh data (tidak terpengaruh filter).")
    for name, order in [("summary_magnitude", "event_count DESC"), ("summary_depth", "event_count DESC"),
                        ("summary_region", "event_count DESC"), ("summary_time", "event_date_utc, hour_utc")]:
        st.subheader(name)
        st.dataframe(run_query(f"SELECT * FROM {name} ORDER BY {order}"), hide_index=True)
