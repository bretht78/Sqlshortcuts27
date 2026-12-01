-- =====================================================================================
-- DAASI-3829 · Offer Proofing · THE TICKET QUERIES, AND THREE LOOSE ENDS
-- Read-only. Runs against DAAS_PROD. All times are Pacific.
--
-- What the earlier runs established:
--   Oct 19  11:03 AM / 1:06 PM   source system writes the two offers
--   Oct 20  11:08 AM             the ticket's check returns 0 rows
--   Oct 20  12:25 PM             data cut-off of the midday Offer Proofing rebuild
--   Oct 20   2:47 PM             the offers land in our offer ledger, a day late
--   Oct 21   2:04 AM             data cut-off of the next rebuild, which has them
--   Oct 21   6:53 AM             the same check returns rows, and has ever since
--
-- PART 1 is four small queries for the ticket. Each makes one point.
-- PART 2 is three follow-ups that tie off loose ends. They are not for the ticket.
-- =====================================================================================


-- =====================================================================================
-- PART 1 · FOR THE TICKET
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- 1. WHAT USERS SAW. The ticket's exact check, every time it was run on Oct 20 and 21.
--    Read down ROWS_RETURNED: zero all day on Oct 20, then the full result on Oct 21.
-- -------------------------------------------------------------------------------------
SELECT START_TIME                                                         AS checked_at,
       USER_NAME                                                          AS checked_by,
       CASE WHEN QUERY_TEXT ILIKE '%1NQCG%' THEN '1NQCG' ELSE '1NNWL' END AS offer_id,
       ROWS_WRITTEN_TO_RESULT                                             AS rows_returned
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= '2026-10-20'
  AND START_TIME <  '2026-10-22'
  AND QUERY_TEXT ILIKE '%OFFER_PROOFING_INACTIVE_PROPERTY%'
  AND (   (QUERY_TEXT ILIKE '%1NQCG%' AND QUERY_TEXT ILIKE '%19501340822%')
       OR (QUERY_TEXT ILIKE '%1NNWL%' AND QUERY_TEXT ILIKE '%19909948505%'))
  AND LTRIM(REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' ')) ILIKE 'select * from%'
ORDER BY START_TIME;


-- -------------------------------------------------------------------------------------
-- 2. WHY. Each rebuild of Offer Proofing, and whether our ledger had the offers yet.
--    A rebuild can only show what the offer ledger held at its DATA_CUT_OFF.
--    The offers reached the ledger at 2:47 PM on Oct 20, so the last column reads NO
--    for every rebuild until the one on Oct 21.
-- -------------------------------------------------------------------------------------
WITH ledger AS (
    SELECT MIN(CREATED_DTTM) AS offers_reached_ledger
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW
    WHERE OFFER_ID IN ('1NQCG', '1NNWL')
      AND GUEST_UNIQUE_ID IN (
              19501340822, 16402272864, 16401084588, 15400716986,
              19909948505, 19909913144, 19909681376, 19909989947, 19909959912, 19909957629)
)
SELECT CONVERT_TIMEZONE('America/Los_Angeles', r.REFRESH_END_TIME)::TIMESTAMP_NTZ AS rebuild_finished,
       CONVERT_TIMEZONE('America/Los_Angeles', r.DATA_TIMESTAMP)::TIMESTAMP_NTZ   AS data_cut_off,
       r.STATE                                                                    AS result,
       l.offers_reached_ledger,
       IFF(l.offers_reached_ledger <= CONVERT_TIMEZONE('America/Los_Angeles', r.DATA_TIMESTAMP)::TIMESTAMP_NTZ,
           'YES', 'NO')                                                           AS ledger_had_offers_at_cut_off
FROM SNOWFLAKE.ACCOUNT_USAGE.DYNAMIC_TABLE_REFRESH_HISTORY r
CROSS JOIN ledger l
WHERE r.DATABASE_NAME = 'DAAS_PROD'
  AND r.SCHEMA_NAME = 'DAAS_CORE'
  AND r.NAME = 'OFFER_PROOFING_PROPERTY_DT'
  AND r.REFRESH_START_TIME >= '2026-10-19'
  AND r.REFRESH_START_TIME <  '2026-10-22'
ORDER BY r.REFRESH_START_TIME;


-- -------------------------------------------------------------------------------------
-- 3. WAS IT UNUSUAL. One row per send date, Oct 12 to Oct 26.
--    TYPICAL_HOURS_TO_REACH_LEDGER is how long that day's offers took to land in our
--    offer ledger, counted from the start of the send date. Normal is 12 to 18.
--    OFFERS_OVER_24_HOURS counts the offers that took more than a day.
--    Oct 19 is the row that stands out.
-- -------------------------------------------------------------------------------------
WITH per_offer AS (
    SELECT OFFER_ID,
           MIN(OFFER_SENT_DT)::DATE AS sent_date,
           MIN(CREATED_DTTM)        AS first_loaded
    FROM DAAS_PROD.DAAS_CORE.OFFER_LEDGER_FACT
    WHERE OFFER_SENT_DT >= '2026-10-12'
      AND OFFER_SENT_DT <  '2026-10-27'
      AND CURRENT_STATUS_IND = 'Y'
      AND DELETE_IND = 'N'
      AND TRIM(OFFER_STATUS_CD) = 'M'
    GROUP BY OFFER_ID
)
SELECT sent_date,
       DAYNAME(sent_date)                                     AS weekday,
       COUNT(*)                                               AS offers_sent,
       MEDIAN(DATEDIFF(hour, sent_date, first_loaded))        AS typical_hours_to_reach_ledger,
       COUNT_IF(DATEDIFF(hour, sent_date, first_loaded) > 24) AS offers_over_24_hours
FROM per_offer
GROUP BY sent_date
ORDER BY sent_date;


-- -------------------------------------------------------------------------------------
-- 4. RESOLVED. All ten guests from the ticket are in Offer Proofing today.
--    One row per guest/offer pair. ROWS_THIS_OFFER above 0 on every line.
-- -------------------------------------------------------------------------------------
WITH expected AS (
    SELECT column1 AS offer_id, column2 AS guest_id
    FROM VALUES
        ('1NQCG', 19501340822),
        ('1NQCG', 16402272864),
        ('1NQCG', 16401084588),
        ('1NQCG', 15400716986),
        ('1NNWL', 19909948505),
        ('1NNWL', 19909913144),
        ('1NNWL', 19909681376),
        ('1NNWL', 19909989947),
        ('1NNWL', 19909959912),
        ('1NNWL', 19909957629)
)
SELECT e.offer_id,
       e.guest_id,
       COUNT_IF(v.OFFER_ID = e.offer_id) AS rows_this_offer
FROM expected e
LEFT JOIN DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW v
       ON v.GUEST_UNIQUE_ID = e.guest_id
GROUP BY e.offer_id, e.guest_id
ORDER BY e.offer_id, e.guest_id;


-- =====================================================================================
-- PART 2 · LOOSE ENDS (not for the ticket)
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- 5. WHY WERE THE OFFERS A DAY LATE? Every run of the offer-ledger load, Oct 18 to 21.
--    The load normally runs every 6 hours and its rows land within the hour. The Oct 19
--    sends should have come in with the noon or 6 PM run that day. They came in at
--    2:47 PM on Oct 20.
--    What to read off: did the runs from noon Oct 19 to noon Oct 20 fail, run long, or
--    finish normally? If they finished normally with nothing wrong, the load was fine
--    and the data reached it late, which puts the delay in the feed from the source.
-- -------------------------------------------------------------------------------------
SELECT b.BATCH_START_DATE                                   AS load_started,
       b.UPDATED_DTTM                                       AS load_last_update,
       DATEDIFF(minute, b.BATCH_START_DATE, b.UPDATED_DTTM) AS minutes,
       b.BATCH_STATUS
FROM DAAS_PROD.DAAS_COMMON.BATCH_S02 b
JOIN DAAS_PROD.DAAS_COMMON.JOB j
  ON j.JOB_ID = b.JOB_ID
WHERE j.JOB_NAME = 'PDB_OFFER_LEDGER_FACT'
  AND b.BATCH_START_DATE >= '2026-10-18'
  AND b.BATCH_START_DATE <  '2026-10-22'
ORDER BY b.BATCH_START_DATE;

-- 5b. The same runs with the load's own counts (rows read, rows written and so on).
--     I am less sure of this table's column names. If it errors, skip it.
SELECT b.BATCH_START_DATE AS load_started,
       m.METRIC_CD,
       m.METRIC_VALUE
FROM DAAS_PROD.DAAS_COMMON.BATCH_S02 b
JOIN DAAS_PROD.DAAS_COMMON.JOB j
  ON j.JOB_ID = b.JOB_ID
JOIN DAAS_PROD.DAAS_COMMON.BATCH_METRICS_S02 m
  ON m.BATCH_ID = b.BATCH_ID
WHERE j.JOB_NAME = 'PDB_OFFER_LEDGER_FACT'
  AND b.BATCH_START_DATE >= '2026-10-19'
  AND b.BATCH_START_DATE <  '2026-10-21'
ORDER BY b.BATCH_START_DATE, m.METRIC_CD;


-- -------------------------------------------------------------------------------------
-- 6. THE ODD CHECK AT 11:55 AM ON OCT 20.
--    The last run showed one check that returned 6 rows while every other check that
--    day returned 0. It was run by FJOHNSON1, which looks like your own login. This
--    prints what that query was. My guess is a per-guest check, not the ticket's query.
-- -------------------------------------------------------------------------------------
SELECT START_TIME,
       USER_NAME,
       ROWS_WRITTEN_TO_RESULT AS rows_returned,
       QUERY_TEXT
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= '2026-10-20 11:50:00'
  AND START_TIME <  '2026-10-20 12:00:00'
  AND USER_NAME = 'FJOHNSON1'
  AND QUERY_TEXT ILIKE '%OFFER_PROOFING_INACTIVE_PROPERTY%';


-- -------------------------------------------------------------------------------------
-- 7. THE ELEVEN OFFERS THAT ARE SHORT OF ROWS.
--    The sweep found no offer missing outright, but eleven offers sent Nov 17 to 25 hold
--    fewer rows in Offer Proofing than the ledger says were sent (1.9 million rows in
--    all). This puts every ledger row for those offers through Offer Proofing's own
--    rules, in order, and says which rule each row stops at.
--      1  changed since the last rebuild    still on its way. Not a problem.
--      2 to 5  no live record               the offer, recipient group, collateral or
--                                           coupon lookup has no undeleted row with the
--                                           same purge date
--      6  pairing marked deleted in PDB     dropped on purpose by the rule added to the
--                                           ledger table
--      7  guest not in the guest dimension  the guest cannot be matched to a guest record
--      8  passes every rule                 should be in Offer Proofing
--    How to read it: for each offer, the count on line 8 should equal
--    ROWS_IN_OFFER_PROOFING. If it does, lines 1 to 7 explain the whole shortfall and
--    tell us whether it is intended. If line 8 is larger, rows are going missing for a
--    reason not written in the rules, and that needs its own ticket.
--    Expect a few minutes.
-- -------------------------------------------------------------------------------------
WITH offers AS (
    SELECT column1 AS offer_id
    FROM VALUES ('1NPPR'), ('1NRS9'), ('1NPZB'), ('1NQRL'), ('1NQQ1'), ('1NQJR'),
                ('1NRFD'), ('1NQQB'), ('1NQYP'), ('1NRPM'), ('1NRFG')
),
cut AS (
    SELECT CONVERT_TIMEZONE('America/Los_Angeles', MAX(DATA_TIMESTAMP))::TIMESTAMP_NTZ AS data_cut_off
    FROM TABLE(DAAS_PROD.INFORMATION_SCHEMA.DYNAMIC_TABLE_REFRESH_HISTORY(
             NAME => 'DAAS_PROD.DAAS_CORE.OFFER_PROOFING_PROPERTY_DT',
             RESULT_LIMIT => 50))
    WHERE STATE = 'SUCCEEDED'
),
led AS (
    SELECT l.OFFER_ID,
           l.GUEST_UNIQUE_ID,
           l.RECIPIENT_GROUP_ID,
           l.COLLATERAL_ID,
           l.COUPON_ID,
           l.COUPON_TYPE,
           l.VALID_PROPERTY_CD,
           COALESCE(l.PURGE_DT, DATE '1899-12-31')  AS purge_key,
           TRIM(l.SOURCE_SYSTEM_NM)                 AS source_system,
           GREATEST_IGNORE_NULLS(l.CREATED_DTTM, l.UPDATED_DTTM) AS last_touched
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW l
    WHERE l.OFFER_ID IN (SELECT offer_id FROM offers)
      AND TRIM(l.OFFER_STATUS_CD) IN ('M', 'P', 'S')
      AND GREATEST_IGNORE_NULLS(l.OFFER_STATUS_DT, l.OFFER_SENT_DT, l.REDEMPTION_DT) >= CURRENT_DATE() - 180
),
od AS (
    SELECT DISTINCT OFFER_ID, COALESCE(PURGE_DT, DATE '1899-12-31') AS purge_key
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_DIM_VW
    WHERE DELETE_IND = 'N' AND OFFER_ID IN (SELECT offer_id FROM offers)
),
rg AS (
    SELECT DISTINCT OFFER_ID, RECIPIENT_GROUP_ID, COALESCE(PURGE_DT, DATE '1899-12-31') AS purge_key
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.RECIPIENT_GROUP_DIM_VW
    WHERE DELETE_IND = 'N' AND OFFER_ID IN (SELECT offer_id FROM offers)
),
co AS (
    SELECT DISTINCT OFFER_ID, COLLATERAL_ID, COALESCE(PURGE_DT, DATE '1899-12-31') AS purge_key
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.COLLATERAL_DIM_VW
    WHERE DELETE_IND = 'N' AND OFFER_ID IN (SELECT offer_id FROM offers)
),
cp AS (
    SELECT DISTINCT OFFER_ID, COLLATERAL_ID, COUPON_ID, COUPON_TYPE, VALID_PROPERTY_CD,
           COALESCE(PURGE_DT, DATE '1899-12-31') AS purge_key
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.COUPON_DIM_VW
    WHERE DELETE_IND = 'N' AND OFFER_ID IN (SELECT offer_id FROM offers)
),
del AS (
    SELECT DISTINCT TRIM(C_OFFER_ID)      AS offer_id,
                    TRIM(C_RECP_GRP_ID)   AS recipient_group_id,
                    TRIM(C_COLLATERAL_ID) AS collateral_id
    FROM DAAS_PROD.DAAS_RAW_PDB_VW.RECP_GRP_COLL_COMBINED_RAW_VW
    WHERE TRIM(DELETE_IND) = 'Y'
      AND TRIM(C_OFFER_ID) IN (SELECT offer_id FROM offers)
),
gd AS (
    SELECT DISTINCT GUEST_UNIQUE_ID
    FROM DAAS_PROD.DAAS_CORE_CUSTOMER_VW.GUEST_DIM_VW
),
judged AS (
    SELECT led.OFFER_ID,
           CASE
               WHEN led.last_touched > cut.data_cut_off THEN '1 changed since the last rebuild'
               WHEN od.OFFER_ID IS NULL                 THEN '2 no live offer record'
               WHEN rg.OFFER_ID IS NULL                 THEN '3 no live recipient group record'
               WHEN co.OFFER_ID IS NULL                 THEN '4 no live collateral record'
               WHEN cp.OFFER_ID IS NULL                 THEN '5 no live coupon record'
               WHEN del.offer_id IS NOT NULL            THEN '6 pairing marked deleted in PDB'
               WHEN gd.GUEST_UNIQUE_ID IS NULL          THEN '7 guest not in the guest dimension'
               ELSE                                          '8 passes every rule'
           END AS outcome
    FROM led
    CROSS JOIN cut
    LEFT JOIN od
           ON od.OFFER_ID = led.OFFER_ID
          AND od.purge_key = led.purge_key
    LEFT JOIN rg
           ON rg.OFFER_ID = led.OFFER_ID
          AND rg.RECIPIENT_GROUP_ID = led.RECIPIENT_GROUP_ID
          AND rg.purge_key = led.purge_key
    LEFT JOIN co
           ON co.OFFER_ID = led.OFFER_ID
          AND co.COLLATERAL_ID = led.COLLATERAL_ID
          AND co.purge_key = led.purge_key
    LEFT JOIN cp
           ON cp.OFFER_ID = led.OFFER_ID
          AND cp.COLLATERAL_ID = led.COLLATERAL_ID
          AND cp.COUPON_ID = led.COUPON_ID
          AND cp.COUPON_TYPE = led.COUPON_TYPE
          AND cp.VALID_PROPERTY_CD = led.VALID_PROPERTY_CD
          AND cp.purge_key = led.purge_key
    LEFT JOIN del
           ON led.source_system = 'PDB'
          AND del.offer_id = TRIM(led.OFFER_ID)
          AND del.recipient_group_id = TRIM(led.RECIPIENT_GROUP_ID)
          AND del.collateral_id = TRIM(led.COLLATERAL_ID)
    LEFT JOIN gd
           ON gd.GUEST_UNIQUE_ID = led.GUEST_UNIQUE_ID
),
shown AS (
    SELECT OFFER_ID, COUNT(*) AS rows_in_offer_proofing
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW
    WHERE OFFER_ID IN (SELECT offer_id FROM offers)
    GROUP BY OFFER_ID
)
SELECT j.OFFER_ID,
       j.outcome,
       COUNT(*)                      AS ledger_rows,
       MAX(s.rows_in_offer_proofing) AS rows_in_offer_proofing
FROM judged j
LEFT JOIN shown s
       ON s.OFFER_ID = j.OFFER_ID
GROUP BY j.OFFER_ID, j.outcome
ORDER BY j.OFFER_ID, j.outcome;
