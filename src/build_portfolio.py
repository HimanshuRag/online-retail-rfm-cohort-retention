#!/usr/bin/env python3
"""Build the Online Retail II BA portfolio outputs end to end.

Steps
  1. Load both Excel sheets ("Year 2009-2010", "Year 2010-2011") into SQLite.
  2. Create the typed, flagged staging table `tx`.
  3. Run sql/01..sql/04 in order.
  4. Export summary tables to outputs/tables/*.csv.
  5. Render four executive charts to outputs/charts/*.svg.

Usage
  python src/build_portfolio.py [--raw-dir DIR] [--db PATH]

Defaults keep the raw workbook and SQLite DB outside the repository, in
../_raw/online-retail-ii/.
"""
from __future__ import annotations

import argparse
import sqlite3
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402
from matplotlib.colors import LinearSegmentedColormap  # noqa: E402
from matplotlib.ticker import FuncFormatter  # noqa: E402

REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_RAW = REPO_ROOT.parent / "_raw" / "online-retail-ii"
SQL_DIR = REPO_ROOT / "sql"
TABLE_DIR = REPO_ROOT / "outputs" / "tables"
CHART_DIR = REPO_ROOT / "outputs" / "charts"
SHEETS = ["Year 2009-2010", "Year 2010-2011"]

# Non-product stock codes: postage, carriage, fees, manual entries, discounts,
# samples, commissions, bad-debt and accounting adjustments, gift vouchers, tests.
NON_PRODUCT_CODES = [
    "POST", "DOT", "M", "BANK CHARGES", "AMAZONFEE", "CRUK", "S", "D",
    "ADJUST", "ADJUST2", "C2", "C3", "B", "TEST001", "TEST002", "GIFT",
]

NAVY = "#1f3b5c"
TEAL = "#2a9d8f"
RED = "#c0504d"
GREY = "#8c96a0"


# --------------------------------------------------------------------------- load
def load_raw(xlsx: Path, con: sqlite3.Connection) -> int:
    frames = []
    for sheet in SHEETS:
        df = pd.read_excel(xlsx, sheet_name=sheet, engine="openpyxl")
        df.columns = [str(c).strip() for c in df.columns]
        df = df.rename(columns={"Customer ID": "CustomerID"})
        df["source_sheet"] = sheet
        frames.append(df)
        print(f"  loaded sheet {sheet!r}: {len(df):,} rows")
    raw = pd.concat(frames, ignore_index=True)
    expected = ["Invoice", "StockCode", "Description", "Quantity", "InvoiceDate", "Price", "CustomerID", "Country"]
    missing = [c for c in expected if c not in raw.columns]
    if missing:
        raise ValueError(f"Unexpected workbook schema, missing columns: {missing}")
    for col in ["Invoice", "StockCode", "Description", "Country"]:
        raw[col] = raw[col].map(lambda v: None if pd.isna(v) else str(v).strip())
    raw["InvoiceDate"] = pd.to_datetime(raw["InvoiceDate"]).dt.strftime("%Y-%m-%d %H:%M:%S")
    raw["CustomerID"] = raw["CustomerID"].astype("Int64")
    raw.insert(0, "row_id", range(1, len(raw) + 1))
    raw = raw[["row_id", "source_sheet"] + expected]
    raw.to_sql("raw_transactions", con, if_exists="replace", index=False, chunksize=50_000)
    return len(raw)


def build_staging(con: sqlite3.Connection) -> None:
    codes = ", ".join(f"'{c}'" for c in NON_PRODUCT_CODES)
    con.executescript(
        f"""
        DROP TABLE IF EXISTS tx;
        CREATE TABLE tx AS
        WITH n AS (
            SELECT row_id, source_sheet,
                   TRIM(Invoice)                  AS invoice,
                   UPPER(TRIM(StockCode))         AS stock_code,
                   NULLIF(TRIM(Description), '')  AS description,
                   CAST(Quantity AS INTEGER)      AS quantity,
                   InvoiceDate                    AS invoice_date,
                   CAST(Price AS REAL)            AS price,
                   CAST(CustomerID AS INTEGER)    AS customer_id,
                   TRIM(Country)                  AS country
            FROM raw_transactions
        ),
        d AS (
            SELECT *, ROW_NUMBER() OVER (
                PARTITION BY invoice, stock_code, description, quantity, invoice_date,
                             price, customer_id, country
                ORDER BY row_id) AS dup_rank
            FROM n
        )
        SELECT row_id, source_sheet, invoice, stock_code, description, quantity,
               invoice_date, price, customer_id, country,
               ROUND(quantity * price, 4) AS line_revenue,
               CASE WHEN dup_rank > 1 THEN 1 ELSE 0 END AS is_duplicate,
               CASE WHEN invoice LIKE 'C%' THEN 1 ELSE 0 END AS is_cancellation,
               CASE WHEN stock_code IN ({codes}) OR stock_code LIKE 'GIFT_%'
                    THEN 1 ELSE 0 END AS is_non_product
        FROM d;
        CREATE INDEX idx_tx_invoice ON tx (invoice);
        CREATE INDEX idx_tx_customer ON tx (customer_id);
        """
    )
    con.commit()


def run_sql_files(con: sqlite3.Connection) -> None:
    for path in sorted(SQL_DIR.glob("*.sql")):
        con.executescript(path.read_text(encoding="utf-8"))
        con.commit()
        print(f"  ran {path.relative_to(REPO_ROOT)}")


EXPORTS = {
    "dq_revenue_bridge": "SELECT * FROM dq_revenue_bridge ORDER BY step_order",
    "dq_reference_totals": "SELECT * FROM dq_reference_totals",
    "dq_issue_profile": "SELECT * FROM dq_issue_profile ORDER BY check_order",
    "dq_non_product_codes": "SELECT * FROM dq_non_product_codes",
    "rfm_segment_summary": "SELECT * FROM rfm_segment_summary",
    "rfm_segment_rules": "SELECT * FROM rfm_segment_rules",
    "cohort_retention_matrix": "SELECT * FROM cohort_retention_matrix ORDER BY cohort_month",
    "cohort_retention_long": "SELECT * FROM cohort_retention_long ORDER BY cohort_month, month_index",
    "cohort_retention_summary": "SELECT * FROM cohort_retention_summary",
    "cohort_repeat_purchase": "SELECT * FROM cohort_repeat_purchase",
    "pareto_revenue_concentration": "SELECT * FROM pareto_revenue_concentration",
    "pareto_deciles": "SELECT * FROM pareto_deciles",
    "geo_market_kpis": "SELECT market, countries_in_group, identified_customers, sales_invoices, product_revenue_gbp, revenue_share_pct, avg_order_value_gbp, cancellation_invoices, cancellation_rate_invoices_pct, cancelled_value_gbp, cancellation_rate_value_pct, guest_revenue_gbp, guest_revenue_share_pct FROM geo_market_kpis ORDER BY sort_order, product_revenue_gbp DESC",
    "geo_country_detail": "SELECT * FROM geo_country_detail",
}


def export_tables(con: sqlite3.Connection) -> dict[str, pd.DataFrame]:
    TABLE_DIR.mkdir(parents=True, exist_ok=True)
    out = {}
    for name, query in EXPORTS.items():
        df = pd.read_sql_query(query, con)
        df.to_csv(TABLE_DIR / f"{name}.csv", index=False)
        out[name] = df
        print(f"  wrote outputs/tables/{name}.csv ({len(df)} rows)")
    return out


# -------------------------------------------------------------------------- charts
def gbp(x: float, _pos=None) -> str:
    if abs(x) >= 1e6:
        return f"£{x / 1e6:.1f}M"
    if abs(x) >= 1e3:
        return f"£{x / 1e3:.0f}K"
    return f"£{x:.0f}"


def style() -> None:
    plt.rcParams.update({
        "font.family": "DejaVu Sans",
        "font.size": 11,
        "axes.titlesize": 15,
        "axes.titleweight": "bold",
        "axes.labelsize": 11.5,
        "axes.edgecolor": "#b8c0c8",
        "axes.spines.top": False,
        "axes.spines.right": False,
        "axes.grid": True,
        "grid.color": "#e3e8ec",
        "grid.linewidth": 0.8,
        "figure.facecolor": "white",
        "axes.facecolor": "white",
    })


def save(fig, name: str) -> None:
    CHART_DIR.mkdir(parents=True, exist_ok=True)
    path = CHART_DIR / name
    fig.savefig(path, dpi=160, bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print(f"  wrote outputs/charts/{name} ({path.stat().st_size / 1024:.0f} KB)")


def chart_bridge(bridge: pd.DataFrame) -> None:
    b = bridge.set_index("step_order")
    loaded = float(b.loc[0, "revenue_gbp"])
    dup = float(b.loc[1, "revenue_gbp"])
    dedup = loaded - dup
    canc = float(b.loc[2, "revenue_gbp"])
    nonprod = float(b.loc[3, "revenue_gbp"])
    nonpos = float(b.loc[4, "revenue_gbp"])
    guest = float(b.loc[5, "revenue_gbp"])
    net = float(b.loc[6, "revenue_gbp"])

    labels = [
        "Loaded line\nvalue\n(both sheets)",
        "Exact\nduplicate\nrows",
        "Deduplicated\nrecorded\nvalue",
        "Cancellations\n& returns\n(added back)",
        "Non-product\ncodes\n(postage, fees)",
        "Non-positive\nqty / price",
        "Guest sales\n(no Customer ID)",
        "Net attributed\nproduct\nrevenue",
    ]
    steps = [
        ("total", loaded),
        ("down", dup),
        ("total", dedup),
        ("up", -canc),
        ("down", nonprod),
        ("down", nonpos),
        ("down", guest),
        ("total", net),
    ]
    fig, ax = plt.subplots(figsize=(13, 7.2))
    running = 0.0
    for i, (kind, val) in enumerate(steps):
        if kind == "total":
            bottom, height, color = 0, val, NAVY
            running = val
        elif kind == "down":
            bottom, height, color = running - val, val, RED
            running -= val
        else:
            bottom, height, color = running, val, TEAL
            running += val
        ax.bar(i, max(height, loaded * 0.004), bottom=bottom, color=color, width=0.62, zorder=3)
        top = bottom + height
        if kind == "total":
            txt = f"£{val / 1e6:.2f}M"
        elif kind == "up":
            txt = f"+£{val / 1e6:.2f}M"
        else:
            txt = f"−£{val / 1e6:.2f}M" if val else "£0.00M"
        ax.text(i, top + 350_000, txt, ha="center", va="bottom", fontsize=10.5,
                fontweight="bold", color="#222222")
        if i < len(steps) - 1:
            ax.plot([i + 0.31, i + 1 - 0.31], [running, running], color=GREY, lw=1, ls="--", zorder=2)
    ax.set_xticks(range(len(labels)))
    ax.set_xticklabels(labels, fontsize=10)
    ax.set_ylabel("Line value, Quantity × Price (GBP)")
    ax.yaxis.set_major_formatter(FuncFormatter(gbp))
    ax.set_ylim(0, loaded * 1.36)
    ax.set_xlim(-0.6, len(labels) - 0.4)
    ax.grid(axis="x", visible=False)
    ax.set_title("Gross-to-Net Revenue Reconciliation — UCI Online Retail II (Dec 2009 – Dec 2011)",
                 loc="left", pad=34)
    ax.text(0, 1.025,
            f"Net attributed product revenue is {net / loaded * 100:.1f}% of loaded line value; "
            f"guest checkouts hold £{guest / 1e6:.2f}M of valid product sales with no Customer ID.",
            transform=ax.transAxes, fontsize=10.5, color="#444444")
    handles = [plt.Rectangle((0, 0), 1, 1, color=c) for c in (NAVY, RED, TEAL)]
    ax.legend(handles, ["Subtotal / result", "Exclusion", "Cancellations removed (negative value added back)"],
              loc="upper center", bbox_to_anchor=(0.5, -0.13), ncol=3, frameon=False, fontsize=10)
    save(fig, "01_revenue_reconciliation_bridge.svg")


def chart_rfm(seg: pd.DataFrame) -> None:
    s = seg.sort_values("revenue_share_pct", ascending=True)
    fig, axes = plt.subplots(1, 2, figsize=(14, 7.4), sharey=True,
                             gridspec_kw={"wspace": 0.08})
    colors = []
    for name in s["segment"]:
        if name in ("At Risk", "Cannot Lose Them"):
            colors.append(RED)
        elif name in ("Champions", "Loyal Customers"):
            colors.append(NAVY)
        else:
            colors.append(TEAL)
    y = np.arange(len(s))
    ax = axes[0]
    ax.barh(y, s["customers"], color=colors, zorder=3)
    for i, (c, p) in enumerate(zip(s["customers"], s["pct_of_customers"])):
        ax.text(c + 15, i, f"{c:,}  ({p:.1f}%)", va="center", fontsize=10)
    ax.set_yticks(y)
    ax.set_yticklabels(s["segment"])
    ax.set_xlabel("Customers")
    ax.set_xlim(0, s["customers"].max() * 1.32)
    ax.set_title("Customers by segment", fontsize=12.5, loc="left")
    ax.grid(axis="y", visible=False)

    ax = axes[1]
    ax.barh(y, s["revenue_share_pct"], color=colors, zorder=3)
    for i, (p, r) in enumerate(zip(s["revenue_share_pct"], s["revenue_gbp"])):
        ax.text(p + 0.8, i, f"{p:.1f}%   (£{r / 1e6:.2f}M)", va="center", fontsize=10)
    ax.set_xlabel("Share of attributed product revenue (%)")
    ax.set_xlim(0, s["revenue_share_pct"].max() * 1.38)
    ax.set_title("Revenue share by segment", fontsize=12.5, loc="left")
    ax.grid(axis="y", visible=False)

    total_c = int(seg["customers"].sum())
    fig.suptitle("RFM Customer Segmentation — Snapshot 10 Dec 2011", x=0.01, ha="left",
                 fontsize=15, fontweight="bold")
    fig.text(0.01, 0.925,
             f"{total_c:,} identified customers scored with NTILE(5) on Recency, Frequency and Monetary. "
             "Navy = high-value active · Red = lapsed high-frequency (win-back priority) · Teal = other.",
             fontsize=10.5, color="#444444")
    fig.subplots_adjust(top=0.86)
    save(fig, "02_rfm_segment_overview.svg")


def chart_cohort(long: pd.DataFrame) -> None:
    piv = long.pivot(index="cohort_month", columns="month_index", values="retention_pct")
    partial = long.pivot(index="cohort_month", columns="month_index", values="is_partial_month")
    sizes = long.groupby("cohort_month")["cohort_size"].first()
    data = piv.to_numpy(dtype=float)
    cmap = LinearSegmentedColormap.from_list("ba", ["#f4f7f9", "#9ecae1", "#2b6ca3", "#0d2c4b"])
    cmap.set_bad("#ffffff")
    fig, ax = plt.subplots(figsize=(14, 9))
    im = ax.imshow(np.ma.masked_invalid(data), cmap=cmap, aspect="auto", vmin=0, vmax=40)
    for i in range(data.shape[0]):
        for j in range(data.shape[1]):
            v = data[i, j]
            if np.isnan(v):
                continue
            label = f"{v:.1f}" + ("*" if partial.iat[i, j] == 1 else "")
            ax.text(j, i, label, ha="center", va="center", fontsize=9,
                    color="white" if v >= 24 else "#1a1a1a")
    ax.set_xticks(range(data.shape[1]))
    ax.set_xticklabels([str(c) for c in piv.columns])
    ax.set_yticks(range(data.shape[0]))
    ax.set_yticklabels([f"{m}   (n={sizes[m]:,})" for m in piv.index])
    ax.set_xlabel("Months since first purchase (Month 0 = acquisition month)")
    ax.set_ylabel("Acquisition cohort (month of first purchase)")
    ax.grid(False)
    ax.tick_params(length=0)
    ax.set_xticks(np.arange(-0.5, data.shape[1], 1), minor=True)
    ax.set_yticks(np.arange(-0.5, data.shape[0], 1), minor=True)
    ax.grid(which="minor", color="white", linewidth=1.5)
    ax.tick_params(which="minor", length=0)
    cbar = fig.colorbar(im, ax=ax, fraction=0.03, pad=0.02)
    cbar.set_label("Retention (% of cohort active)")
    ax.set_title("Monthly Cohort Retention (%) — Acquisition Cohorts Jan 2010 – Dec 2011",
                 loc="left", pad=30, fontsize=15)
    ax.text(0, 1.015,
            "Colour scale capped at 40% so retention differences are visible (Month 0 = 100%).  "
            "* activity month is Dec 2011, partial (data ends 9 Dec 2011).  Blank = not yet observable.",
            transform=ax.transAxes, fontsize=10, color="#444444")
    save(fig, "03_cohort_retention_heatmap.svg")


def chart_pareto(curve: pd.DataFrame, tiers: pd.DataFrame) -> None:
    fig, ax = plt.subplots(figsize=(12, 7))
    x = curve["cumulative_customer_pct"].to_numpy()
    y = curve["cumulative_revenue_pct"].to_numpy()
    ax.plot(x, y, color=NAVY, lw=2.6, label="Cumulative share of attributed revenue", zorder=3)
    ax.fill_between(x, y, color=NAVY, alpha=0.08)
    ax.plot([0, 100], [0, 100], color=GREY, ls="--", lw=1.2, label="Equal distribution (reference)")
    offsets = {"Top 1%": (14, -18), "Top 5%": (16, -20), "Top 10%": (16, -22), "Top 20%": (16, -24)}
    for _, t in tiers.iterrows():
        if t["customer_tier"] not in offsets:
            continue
        px, py = t["pct_of_customers"], t["revenue_share_pct"]
        ax.scatter([px], [py], color=RED, s=55, zorder=4)
        ax.annotate(f"{t['customer_tier']} of customers\n→ {py:.2f}% of revenue",
                    xy=(px, py), xytext=offsets[t["customer_tier"]], textcoords="offset points",
                    fontsize=10.5, color="#222222",
                    arrowprops=dict(arrowstyle="-", color=GREY, lw=0.9))
    ax.set_xlim(0, 100)
    ax.set_ylim(0, 102)
    ax.set_xlabel("Cumulative share of customers, ranked by revenue (highest first) (%)")
    ax.set_ylabel("Cumulative share of attributed product revenue (%)")
    ax.set_title("Pareto Revenue Concentration by Customer", loc="left", pad=28)
    top20 = tiers.loc[tiers["customer_tier"] == "Top 20%", "revenue_share_pct"].iloc[0]
    ax.text(0, 1.015, f"The top 20% of identified customers generate {top20:.2f}% of attributed product revenue.",
            transform=ax.transAxes, fontsize=10.5, color="#444444")
    ax.legend(loc="lower right", frameon=False)
    save(fig, "04_pareto_revenue_concentration.svg")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--raw-dir", type=Path, default=DEFAULT_RAW)
    ap.add_argument("--db", type=Path, default=None, help="SQLite path (default: <raw-dir>/online_retail.db)")
    args = ap.parse_args()
    xlsx = args.raw_dir / "online_retail_II.xlsx"
    if not xlsx.exists():
        print(f"Raw workbook not found: {xlsx}\nRun: python scripts/download_data.py", file=sys.stderr)
        return 1
    db = args.db or (args.raw_dir / "online_retail.db")
    db.parent.mkdir(parents=True, exist_ok=True)
    if db.exists():
        db.unlink()

    print(f"Database: {db}")
    con = sqlite3.connect(db)
    try:
        print("Loading workbook...")
        n = load_raw(xlsx, con)
        print(f"  total raw rows: {n:,}")
        build_staging(con)
        print("Running SQL...")
        run_sql_files(con)
        print("Exporting tables...")
        t = export_tables(con)
        curve = pd.read_sql_query("SELECT * FROM pareto_customer_curve ORDER BY revenue_rank", con)
    finally:
        con.close()

    print("Rendering charts...")
    style()
    chart_bridge(t["dq_revenue_bridge"])
    chart_rfm(t["rfm_segment_summary"])
    chart_cohort(t["cohort_retention_long"])
    chart_pareto(curve, t["pareto_revenue_concentration"])
    print("Done.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
