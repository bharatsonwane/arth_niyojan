# Stock screen

Screens the Nifty 100 or Nifty 500 and writes a CSV to
`~/Documents/arth-data/screens/`. It sends only public share symbols.

```bash
cd infra/stock_screen
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python screen.py                   # or --index nifty500
```

## Rules

| Check                             | Needed to pass | Applies to  |
| --------------------------------- | -------------- | ----------- |
| Sales and profit growth, 3 years  | 10% a year     | All         |
| Return on equity, 3 year average  | 15%            | All         |
| Debt to equity                    | At most 1      | Non-lenders |
| Positive operating cash flow      | All 3 years    | Non-lenders |

## Limits

- Yahoo Finance data is unofficial and has errors. Confirm any figure in company
  filings before investing.
- It does not check bad loans, promoter pledging or news.
- Companies with a lending arm or heavy equipment spending can fail the debt rule
  although that is normal for them.
- `pe_own_past_median` uses at most four years and today's share count.
- A pass is a reason to look closer, not to buy.
