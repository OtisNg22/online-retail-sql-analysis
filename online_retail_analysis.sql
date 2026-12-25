-- Online Retail II analysis
-- Source : retail table (UCI Online Retail II), 1,067,371 rows, 1 Dec 2009 - 9 Dec 2011, GBP.
-- Note   : 1-9 Dec 2010 is loaded twice (the source workbook has two sheets covering those days);
--          retail_clean below keeps one copy, leaving 1,044,848 rows.

-- Remove the double-loaded 1-9 Dec 2010 rows. Every line in that window appears an even
-- number of times, so we keep half. Genuine repeat lines in other months are left untouched.
CREATE OR ALTER VIEW retail_clean AS
SELECT Invoice, StockCode, Description, Quantity, InvoiceDate, Price, Customer_ID, Country
FROM (
    SELECT *,
        ROW_NUMBER() OVER (PARTITION BY Invoice, StockCode, Description, Quantity,
                           InvoiceDate, Price, Customer_ID, Country ORDER BY Invoice) AS copy_no,
        COUNT(*)     OVER (PARTITION BY Invoice, StockCode, Description, Quantity,
                           InvoiceDate, Price, Customer_ID, Country)                  AS copies
    FROM retail
) AS r
WHERE NOT (InvoiceDate >= '2010-12-01' AND InvoiceDate < '2010-12-10' AND copy_no > copies / 2);
GO

-- One "clean sales" view that every query reads from.
-- Removes postage/fees/test codes, keeps cancellations as negative lines, so SUM(line_value) = NET sales.
CREATE OR ALTER VIEW vw_sales AS
SELECT
    Invoice, StockCode, LTRIM(RTRIM(Description)) AS Description, Quantity, Price,
    Quantity * Price AS line_value,
    DATEFROMPARTS(YEAR(InvoiceDate), MONTH(InvoiceDate), 1) AS month_start,
    Customer_ID, Country
FROM retail_clean
WHERE Price > 0
  AND StockCode NOT IN ('POST','DOT','M','C2','D','S','B','CRUK','PADS',
                        'BANK CHARGES','AMAZONFEE','ADJUST','ADJUST2','TEST001','TEST002')
  AND StockCode NOT LIKE 'gift[_]%';
GO

-- Totals: gross, cancellations and net sales
SELECT
    CAST(SUM(CASE WHEN Quantity > 0 THEN line_value ELSE 0 END) AS decimal(14,2)) AS gross_sales,
    CAST(SUM(CASE WHEN Quantity < 0 THEN line_value ELSE 0 END) AS decimal(14,2)) AS cancellations,
    CAST(SUM(line_value) AS decimal(14,2))                                        AS net_sales
FROM vw_sales;

--Q1 Net sales by month
SELECT month_start, CAST(SUM(line_value) AS decimal(12,2)) AS net_sales
FROM vw_sales GROUP BY month_start ORDER BY month_start;

--Q2 Running total of net sales
WITH monthly AS (SELECT month_start, SUM(line_value) AS net_sales FROM vw_sales GROUP BY month_start)
SELECT month_start,
    CAST(net_sales AS decimal(12,2))                                  AS net_sales,
    CAST(SUM(net_sales) OVER (ORDER BY month_start) AS decimal(14,2)) AS running_total
FROM monthly ORDER BY month_start;

--Q3 Month-over-month change (amount and %)
WITH monthly AS (SELECT month_start, SUM(line_value) AS net_sales FROM vw_sales GROUP BY month_start)
SELECT month_start,
    CAST(net_sales AS decimal(12,2)) AS net_sales,
    CAST(net_sales - LAG(net_sales) OVER (ORDER BY month_start) AS decimal(12,2)) AS change_amount,
    CAST(100.0 * (net_sales - LAG(net_sales) OVER (ORDER BY month_start))
         / NULLIF(LAG(net_sales) OVER (ORDER BY month_start), 0) AS decimal(6,1)) AS change_pct
FROM monthly ORDER BY month_start;

--Q4 Top 10 products by net sales (grouped by StockCode so spelling variants add up)
WITH product_sales AS (
    SELECT StockCode, MAX(Description) AS Description, SUM(line_value) AS net_sales
    FROM vw_sales GROUP BY StockCode
)
SELECT TOP (10) StockCode, Description,
    CAST(net_sales AS decimal(12,2))      AS net_sales,
    RANK() OVER (ORDER BY net_sales DESC) AS net_rank
FROM product_sales ORDER BY net_rank;

--Q5 The #1 product in each country (with the country's total size)
WITH country_product AS (
    SELECT Country, StockCode, MAX(Description) AS Description, SUM(line_value) AS net_sales
    FROM vw_sales GROUP BY Country, StockCode
),
ranked AS (
    SELECT *, RANK() OVER (PARTITION BY Country ORDER BY net_sales DESC) AS rank_in_country,
           SUM(net_sales) OVER (PARTITION BY Country) AS country_total
    FROM country_product
)
SELECT Country, Description,
    CAST(net_sales AS decimal(12,2))     AS net_sales,
    CAST(country_total AS decimal(14,2)) AS country_total,
    rank_in_country
FROM ranked WHERE rank_in_country = 1 ORDER BY country_total DESC;

--Q6 Top 3 products per country
WITH country_product AS (
    SELECT Country, StockCode, MAX(Description) AS Description, SUM(line_value) AS net_sales
    FROM vw_sales GROUP BY Country, StockCode
),
ranked AS (
    SELECT *, RANK() OVER (PARTITION BY Country ORDER BY net_sales DESC) AS rank_in_country
    FROM country_product
)
SELECT Country, Description,
    CAST(net_sales AS decimal(12,2)) AS net_sales, rank_in_country
FROM ranked WHERE rank_in_country <= 3 ORDER BY Country, rank_in_country;

--Q7 One-time vs repeat customers, with share of customers and net sales
WITH customer_orders AS (
    SELECT Customer_ID,
        COUNT(DISTINCT CASE WHEN Quantity > 0 THEN Invoice END) AS order_count,   -- orders only, not cancellations
        SUM(line_value)                                         AS net_sales      -- net, includes cancellations
    FROM vw_sales
    WHERE Customer_ID IS NOT NULL
    GROUP BY Customer_ID
)
SELECT
    CASE WHEN order_count = 1 THEN 'One-time' ELSE 'Repeat' END                    AS customer_type,
    COUNT(*)                                                                        AS num_customers,
    CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS decimal(5,1))                 AS pct_customers,
    CAST(SUM(net_sales) AS decimal(14,2))                                          AS net_sales,
    CAST(100.0 * SUM(net_sales) / SUM(SUM(net_sales)) OVER () AS decimal(5,1))     AS pct_net_sales,
    CAST(AVG(net_sales) AS decimal(10,2))                                          AS avg_net_sales
FROM customer_orders
WHERE order_count > 0           -- leaves out a few customers who only have cancellations
GROUP BY CASE WHEN order_count = 1 THEN 'One-time' ELSE 'Repeat' END;

-- ===== Extra queries behind the report's headline figures =====

--Q8 Like-for-like, January to November (the "no growth outside the peak" story)
SELECT
    YEAR(month_start) AS yr,
    CAST(SUM(line_value) AS decimal(12,2)) AS net_sales,
    CAST(SUM(CASE WHEN MONTH(month_start) <= 8 THEN line_value END) AS decimal(12,2)) AS jan_aug,
    CAST(SUM(CASE WHEN MONTH(month_start) >= 9 THEN line_value END) AS decimal(12,2)) AS sep_nov,
    COUNT(DISTINCT CASE WHEN Quantity > 0 THEN Invoice END) AS orders,
    CAST(SUM(line_value) / COUNT(DISTINCT CASE WHEN Quantity > 0 THEN Invoice END) AS decimal(10,2)) AS net_per_order
FROM vw_sales
WHERE MONTH(month_start) <= 11
GROUP BY YEAR(month_start)
ORDER BY yr;

--Q9 Lapsed customers: no purchase in the 6 months before the last day of data (9 Dec 2011)
WITH last_orders AS (
    SELECT Customer_ID, MAX(InvoiceDate) AS last_order
    FROM retail_clean
    WHERE Quantity > 0 AND Price > 0 AND Customer_ID IS NOT NULL
    GROUP BY Customer_ID
)
SELECT COUNT(*) AS customers,
       SUM(CASE WHEN last_order < '2011-06-09' THEN 1 ELSE 0 END) AS lapsed_6m
FROM last_orders;

--Q10 How many 2010 customers bought again in 2011?
WITH years_active AS (
    SELECT Customer_ID,
           MAX(CASE WHEN YEAR(month_start) = 2010 THEN 1 ELSE 0 END) AS bought_2010,
           MAX(CASE WHEN YEAR(month_start) = 2011 THEN 1 ELSE 0 END) AS bought_2011
    FROM vw_sales
    WHERE Quantity > 0 AND Customer_ID IS NOT NULL
    GROUP BY Customer_ID
)
SELECT SUM(bought_2010) AS customers_2010,
       SUM(bought_2010 * bought_2011) AS returned_2011
FROM years_active;

--Q11 Share of net sales by customer fifth (bucket 1 = top 20% of customers)
WITH customer_sales AS (
    SELECT Customer_ID, SUM(line_value) AS net_sales
    FROM vw_sales WHERE Customer_ID IS NOT NULL GROUP BY Customer_ID
),
bucketed AS (SELECT net_sales, NTILE(5) OVER (ORDER BY net_sales DESC) AS bucket FROM customer_sales)
SELECT bucket, CAST(100.0 * SUM(net_sales) / SUM(SUM(net_sales)) OVER () AS decimal(5,1)) AS pct_net_sales
FROM bucketed GROUP BY bucket ORDER BY bucket;
