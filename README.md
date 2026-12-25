# Online Retail II — UK Gift Wholesaler (SQL Server)

A T-SQL analysis of the UCI Online Retail II dataset — 1,067,371 transaction rows,
Dec 2009 to Dec 2011 — asking whether this business is growing and who is carrying it.

> **Headline finding:** it isn't really growing. £18.98M net over two years, but
> January to August is flat year on year (**£9.17M vs £9.03M**). All the growth sits
> in the **September–November** peak. The top fifth of customers bring **76.8%** of
> net sales and the UK alone is **85.5%** — concentration on both sides.

![Monthly net sales](charts/monthly-net-sales.png)

---

## The data-quality problem I found first

While reconciling monthly totals against the source, December 2010 came out roughly
double what the surrounding months suggested. **1–9 December 2010 is loaded twice** —
the source workbook has two sheets whose date ranges overlap, and the standard load
imports both.

Every line in that window appears an even number of times, so the fix keeps half:

```sql
CREATE OR ALTER VIEW retail_clean AS
SELECT Invoice, StockCode, Description, Quantity, InvoiceDate, Price, Customer_ID, Country
FROM (
    SELECT *,
        ROW_NUMBER() OVER (PARTITION BY <all columns> ORDER BY Invoice) AS copy_no,
        COUNT(*)     OVER (PARTITION BY <all columns>)                  AS copies
    FROM retail
) AS r
WHERE NOT (InvoiceDate >= '2010-12-01' AND InvoiceDate < '2010-12-10'
           AND copy_no > copies / 2);
```

That takes 1,067,371 rows down to **1,044,848**. Genuine repeat lines in other months
are left alone — the window is deliberately narrow. Every figure in this repo and in
the report was recalculated after the fix.

## One view, one definition

Rather than repeat the filtering in every query, a single view defines what counts
as a sale:

- Postage, fees and test stock codes are excluded (`POST`, `DOT`, `M`, `BANK CHARGES`,
  `TEST001`…), matched on `UPPER(StockCode)` so lowercase variants don't slip through.
- Cancellations are **kept** as negative lines, so `SUM(line_value)` is net sales,
  not gross.
- Month is normalised to the first of the month for clean grouping.

Every later query reads from that view, so they agree by construction. If the
definition of a sale changes, it changes in one place.

## SQL techniques used

**Views** (`CREATE OR ALTER`), **window functions** (`ROW_NUMBER` for de-duplication,
`NTILE(5)` for customer quintiles, `RANK` for product ranking), **CTEs**, `HAVING`,
`DATEFROMPARTS`, and `COUNT(DISTINCT …)` where invoice-level joins fan rows out.

## Key findings

| # | Question | Finding |
|---|---|---|
| 1 | How big? | **£18.98M** net sales, Dec 2009 – Dec 2011 |
| 2 | Is it growing? | Not underneath. Jan–Aug: **£9.17M** vs **£9.03M** year on year |
| 3 | Where is the growth then? | Entirely in Sep–Nov. Nov 2010 £1,400,610; Nov 2011 £1,432,735 |
| 4 | Who buys? | Top quintile of customers = **76.8%** of net sales |
| 5 | Where? | UK = **85.5%** of net sales |
| 6 | What about returns? | Cancellations tracked as negative lines, not dropped |

The seasonality point is the one that changes a decision. A business that looks like
it grew 4% year on year is really a business with a flat base and one very large
quarter — which is a different cash-flow problem, a different staffing problem and a
different stock problem.

## Recommendations

- **Plan cash and stock around the September–November peak**, not around an annual
  average that doesn't describe any actual month.
- **Treat the top quintile as a retention risk.** 76.8% of net sales resting on a
  fifth of customers means churn there is existential, not annoying.
- **Test whether the flat Jan–Aug base can be grown**, since that is where there is
  headroom and where the business currently does nothing different.
- **Re-check the loader.** The duplicate window is a loading defect, not a one-off —
  it will recur on the next import unless the source sheets are reconciled.

## Files

| File | What it is |
|---|---|
| `online_retail_analysis.sql` | 11 queries, commented, with the two views at the top |
| `Online_Retail_SQL_Analysis_Report.pdf` | Full write-up |
| `charts/monthly-net-sales.png` | The 25-month series above |

Figures were recomputed from the source file after de-duplication before publishing.
