"""Screens Nifty index companies on growth, return on equity, debt and cash flow.

python screen.py                   Nifty 100
python screen.py --index nifty500  Nifty 500

Uses public data only. Yahoo Finance data is unofficial and has errors.
"""

import argparse
import csv
import datetime as dt
import io
import statistics
import time
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import yfinance as yf

LIST_URL = "https://niftyindices.com/IndexConstituent/ind_{index}list.csv"
OUTPUT_DIR = Path.home() / "Documents" / "arth-data" / "screens"

MIN_GROWTH_PCT = 10
MIN_ROE_PCT = 15
MAX_DEBT_TO_EQUITY = 1

FIELDS = [
    "symbol",
    "company",
    "industry",
    "result",
    "failed_checks",
    "missing_data",
    "data_warning",
    "price",
    "below_high_pct",
    "market_cap_cr",
    "pe",
    "pe_own_past_median",
    "industry_median_pe",
    "pb",
    "sales_growth_3y_pct",
    "profit_growth_3y_pct",
    "roe_avg_pct",
    "debt_to_equity",
    "positive_cashflow_years",
    "latest_year",
    "price_date",
    "error",
]


def constituents(index: str) -> list[dict]:
    request = urllib.request.Request(
        LIST_URL.format(index=index), headers={"User-Agent": "Mozilla/5.0"}
    )
    with urllib.request.urlopen(request, timeout=60) as response:
        text = response.read().decode("utf-8-sig")
    return list(csv.DictReader(io.StringIO(text)))


def series(frame, name: str) -> list[tuple]:
    """(year end, value) pairs, newest first, blanks dropped."""
    if frame is None or name not in frame.index:
        return []
    ordered = frame[sorted(frame.columns, reverse=True)]
    return [(date, float(v)) for date, v in ordered.loc[name].items() if v == v]


def growth(values: list[tuple]) -> float | None:
    """Yearly compound growth over three years."""
    if len(values) < 4 or values[0][1] <= 0 or values[3][1] <= 0:
        return None
    return ((values[0][1] / values[3][1]) ** (1 / 3) - 1) * 100


def past_pe(ticker, market_cap: float, price: float, profits) -> float | None:
    """Median P/E three months after each past year end, at today's share count."""
    closes = ticker.history(period="6y", auto_adjust=False)["Close"]
    ratios = []
    for year_end, profit in profits:
        seen = closes[closes.index.date <= (year_end + dt.timedelta(days=91)).date()]
        if profit > 0 and len(seen):
            ratios.append(float(seen.iloc[-1]) * market_cap / price / profit)
    return statistics.median(ratios) if len(ratios) >= 3 else None


def collect(company: dict) -> dict:
    """Raises if the data cannot be read."""
    ticker = yf.Ticker(company["Symbol"] + ".NS")
    info, income = ticker.info, ticker.income_stmt
    balance, cashflow = ticker.balance_sheet, ticker.cashflow
    if income is None or income.empty:
        raise ValueError("no statements")

    sales = series(income, "Total Revenue") or series(income, "Operating Revenue")
    profit = series(income, "Net Income Common Stockholders") or series(
        income, "Net Income"
    )
    equity = series(balance, "Stockholders Equity")
    debt = series(balance, "Total Debt")
    operating_cash = series(cashflow, "Operating Cash Flow")

    equity_by_year = dict(equity)
    returns = [
        value / equity_by_year[year] * 100
        for year, value in profit[:3]
        if equity_by_year.get(year, 0) > 0
    ]
    price, high = info.get("currentPrice"), info.get("fiftyTwoWeekHigh")
    cap, pb = info.get("marketCap"), info.get("priceToBook")
    # Equity implied by price/book should be close to the balance sheet figure
    conflict = bool(
        cap and pb and equity and not 0.75 <= equity[0][1] / (cap / pb) <= 1.33
    )
    quoted = info.get("regularMarketTime")

    return {
        "price": price,
        "below_high_pct": (1 - price / high) * 100 if price and high else None,
        "market_cap_cr": cap / 1e7 if cap else None,
        "pe": info.get("trailingPE"),
        "pe_own_past_median": past_pe(ticker, cap, price, profit)
        if cap and price
        else None,
        "pb": pb,
        "sales_growth_3y_pct": growth(sales),
        "profit_growth_3y_pct": growth(profit),
        "roe_avg_pct": statistics.mean(returns) if len(returns) == 3 else None,
        "debt_to_equity": debt[0][1] / equity[0][1]
        if debt and equity and equity[0][1] > 0
        else None,
        "positive_cashflow_years": sum(v > 0 for _, v in operating_cash[:3])
        if len(operating_cash) >= 3
        else None,
        "latest_year": sales[0][0].date().isoformat() if sales else None,
        "price_date": dt.date.fromtimestamp(quoted).isoformat() if quoted else None,
        "data_warning": "balance sheet disagrees with price/book" if conflict else "",
    }


def fetch(company: dict) -> dict:
    row = {
        "symbol": company["Symbol"],
        "company": company["Company Name"],
        "industry": company["Industry"],
    }
    for attempt in range(1, 4):
        try:
            return row | collect(company)
        except Exception as error:  # one bad company must not stop the run
            row["error"] = str(error)[:80]
            time.sleep(3 * attempt)
    return row


def judge(row: dict) -> None:
    checks = {
        "sales growth": (row.get("sales_growth_3y_pct"), lambda v: v >= MIN_GROWTH_PCT),
        "profit growth": (
            row.get("profit_growth_3y_pct"),
            lambda v: v >= MIN_GROWTH_PCT,
        ),
        "return on equity": (row.get("roe_avg_pct"), lambda v: v >= MIN_ROE_PCT),
    }
    # Borrowing is a lender's raw material, so debt and cash flow say little
    if row["industry"] != "Financial Services":
        checks["debt"] = (
            row.get("debt_to_equity"),
            lambda v: v <= MAX_DEBT_TO_EQUITY,
        )
        checks["cash flow"] = (row.get("positive_cashflow_years"), lambda v: v == 3)

    failed = [name for name, (v, ok) in checks.items() if v is not None and not ok(v)]
    missing = [name for name, (v, _) in checks.items() if v is None]
    if failed:
        row["result"] = "FAIL"
    elif missing or row.get("data_warning"):
        row["result"] = "INCOMPLETE"
    else:
        row["result"] = "PASS"
    row["failed_checks"] = "; ".join(failed)
    row["missing_data"] = "; ".join(missing)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--index", default="nifty100", choices=["nifty100", "nifty500"])
    index = parser.parse_args().index

    with ThreadPoolExecutor(4) as pool:
        rows = list(pool.map(fetch, constituents(index)))

    ratios: dict[str, list[float]] = {}
    for row in rows:
        if (row.get("pe") or 0) > 0:
            ratios.setdefault(row["industry"], []).append(row["pe"])
    for row in rows:
        peers = ratios.get(row["industry"], [])
        row["industry_median_pe"] = (
            statistics.median(peers) if len(peers) >= 3 else None
        )
        judge(row)

    rows.sort(
        key=lambda r: (
            r["result"] != "PASS",
            r["result"],
            -(r.get("market_cap_cr") or 0),
        )
    )
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    path = OUTPUT_DIR / f"{index}-{dt.date.today().isoformat()}.csv"
    with path.open("w", newline="") as output:
        writer = csv.DictWriter(output, fieldnames=FIELDS)
        writer.writeheader()
        for row in rows:
            writer.writerow(
                {k: round(v, 2) if isinstance(v, float) else v for k, v in row.items()}
            )

    print(path)
    print(dict(Counter(row["result"] for row in rows)))


if __name__ == "__main__":
    main()
