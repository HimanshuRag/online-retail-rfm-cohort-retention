#!/usr/bin/env python3
"""Download and extract the UCI Online Retail II dataset (dataset id 502).

Usage:
    python scripts/download_data.py [--dest DIR]

Default destination: ../_raw/online-retail-ii relative to the repository root,
i.e. /workspace/ba-portfolio/_raw/online-retail-ii on the original build machine.
Raw files are intentionally kept outside the git repository.
"""
from __future__ import annotations

import argparse
import sys
import urllib.request
import zipfile
from pathlib import Path

URL = "https://archive.ics.uci.edu/static/public/502/online+retail+ii.zip"
REPO_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_DEST = REPO_ROOT.parent / "_raw" / "online-retail-ii"
XLSX_NAME = "online_retail_II.xlsx"


def download(dest: Path) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    zip_path = dest / "online+retail+ii.zip"
    xlsx_path = dest / XLSX_NAME
    if xlsx_path.exists() and xlsx_path.stat().st_size > 0:
        print(f"Already present: {xlsx_path}")
        return xlsx_path
    if not zip_path.exists() or zip_path.stat().st_size == 0:
        print(f"Downloading {URL}")
        req = urllib.request.Request(URL, headers={"User-Agent": "Mozilla/5.0"})
        with urllib.request.urlopen(req, timeout=300) as resp, open(zip_path, "wb") as fh:
            while chunk := resp.read(1 << 20):
                fh.write(chunk)
    print(f"Extracting {zip_path}")
    with zipfile.ZipFile(zip_path) as zf:
        zf.extractall(dest)
    if not xlsx_path.exists():
        candidates = list(dest.glob("*.xlsx"))
        if not candidates:
            raise FileNotFoundError("No .xlsx found after extraction")
        candidates[0].rename(xlsx_path)
    print(f"Ready: {xlsx_path} ({xlsx_path.stat().st_size:,} bytes)")
    return xlsx_path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dest", type=Path, default=DEFAULT_DEST)
    args = parser.parse_args()
    download(args.dest)
    return 0


if __name__ == "__main__":
    sys.exit(main())
