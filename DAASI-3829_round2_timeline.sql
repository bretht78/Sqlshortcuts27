-- =====================================================================================
-- DAASI-3829 · Offer Proofing · ROUND 2: WHEN DID THESE GUESTS ARRIVE, AND WHAT KEPT
-- THEM OUT BEFORE THAT?
-- Read-only. Runs against DAAS_PROD. Cheapest checks first. Run top to bottom.
--
-- Round 1 result: all 10 guest/offer pairs from the ticket are in the view today
-- (data as of 2026-11-24 17:55 Pacific). So the ticket cannot be reproduced in
-- Snowflake right now, and the job is to build the timeline.
--
-- How the data gets to the view:
--   OFFER_LEDGER_FACT_VW  ->  OFFER_PROOFING_LEDGER_DT  ->  OFFER_PROOFING_PROPERTY_DT
--   ->  OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW  ->  the Google (BigQuery) copy
--
-- Checks 2 and 3 read Snowflake's account history. If either is refused for your role,
-- skip it and tell me. Check 5 reads the big ledger table, so run it last.
-- =====================================================================================


-- -------------------------------------------------------------------------------------
-- 1. WHEN WERE THESE OBJECTS LAST REBUILT OR CHANGED, AND BY WHOM?
--      CREATED     = when the object was last created or replaced.
--      LAST_DDL    = last time its definition or settings changed.
--      LAST_DDL_BY = who did that.
--    Why it matters: both dynamic tables are set to INITIALIZE = ON_SCHEDULE. After a
--    "create or replace", a table like that holds no data until its next scheduled
--    refresh. A CREATED or LAST_DDL date close to the day the ticket was written would
--    explain a lot. If one of them is recent, the file history in the daas-snowflake
--    repo (sql/core/dynamictables/) shows what changed.
-- -------------------------------------------------------------------------------------
SELECT TABLE_SCHEMA,
       TABLE_NAME,
       TABLE_TYPE,
       IS_DYNAMIC,
       CREATED,
       LAST_DDL,
       LAST_DDL_BY,
       RETENTION_TIME
FROM DAAS_PROD.INFORMATION_SCHEMA.TABLES
WHERE (TABLE_SCHEMA = 'DAAS_CORE'
       AND TABLE_NAME IN ('OFFER_PROOFING_LEDGER_DT', 'OFFER_PROOFING_PROPERTY_DT'))
   OR (TABLE_SCHEMA = 'DAAS_CORE_MARKETING_VW'
       AND TABLE_NAME IN ('OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW', 'OFFER_LEDGER_FACT_VW'))
ORDER BY TABLE_SCHEMA, TABLE_NAME;


-- -------------------------------------------------------------------------------------
-- 2. REFRESH CALENDAR. One row per day for the table behind the view, last 60 days.
--    A healthy day: at least one refresh, NOT_SUCCEEDED = 0, ROWS_WRITTEN in the billions.
--    Look for any of these around the day the ticket was written:
--      a day with no row at all            -> the table was not rebuilt that day
--      NOT_SUCCEEDED above 0               -> a rebuild failed (PROBLEM says why)
--      a sharp dip in ROWS_WRITTEN         -> a rebuild ran but came out short
--      CREATION or REINITIALIZE            -> the table was dropped and rebuilt
--    LONGEST_MIN is how long a rebuild takes. The view can trail the ledger by up to a
--    day plus that.
-- -------------------------------------------------------------------------------------
SELECT REFRESH_START_TIME::DATE                                        AS refresh_day,
       COUNT(*)                                                        AS refreshes,
       COUNT_IF(STATE = 'SUCCEEDED')                                   AS succeeded,
       COUNT_IF(STATE <> 'SUCCEEDED')                                  AS not_succeeded,
       LISTAGG(DISTINCT REFRESH_ACTION, ', ')                          AS actions,
       LISTAGG(DISTINCT REFRESH_TRIGGER, ', ')                         AS triggers,
       MAX(STATISTICS:numInsertedRows::NUMBER)                         AS rows_written,
       MAX(DATEDIFF(minute, REFRESH_START_TIME, REFRESH_END_TIME))     AS longest_min,
       MAX(IFF(STATE <> 'SUCCEEDED', LEFT(STATE_MESSAGE, 120), NULL))  AS problem
FROM SNOWFLAKE.ACCOUNT_USAGE.DYNAMIC_TABLE_REFRESH_HISTORY
WHERE DATABASE_NAME = 'DAAS_PROD'
  AND SCHEMA_NAME = 'DAAS_CORE'
  AND NAME = 'OFFER_PROOFING_PROPERTY_DT'
  AND REFRESH_START_TIME >= DATEADD(day, -60, CURRENT_TIMESTAMP())
GROUP BY refresh_day
ORDER BY refresh_day;

-- 2b. ONLY IF CHECK 2 IS REFUSED. Same idea, but it only reaches back about a week.
-- SELECT REFRESH_START_TIME, REFRESH_END_TIME, STATE, REFRESH_ACTION, REFRESH_TRIGGER,
--        STATISTICS:numInsertedRows::NUMBER AS rows_written, STATE_MESSAGE
-- FROM TABLE(DAAS_PROD.INFORMATION_SCHEMA.DYNAMIC_TABLE_REFRESH_HISTORY(
--          NAME => 'DAAS_PROD.DAAS_CORE.OFFER_PROOFING_PROPERTY_DT',
--          DATA_TIMESTAMP_START => DATEADD(day, -6, CURRENT_TIMESTAMP()),
--          RESULT_LIMIT => 200))
-- ORDER BY REFRESH_START_TIME;


-- -------------------------------------------------------------------------------------
-- 3. THE ORIGINAL CHECK, FROM SNOWFLAKE'S OWN QUERY LOG.
--    The ticket says the guests were also not visible in Snowflake. That check should be
--    in the query log: when it ran, who ran it, and how many rows came back.
--    START_TIME is the moment to hold against the calendar in check 2.
--      Rows found, ROWS_WRITTEN_TO_RESULT = 0 -> the guests really were absent then.
--      Nothing found                          -> nobody ran that check in Snowflake in
--                                                the last 60 days. Widen the 60 if the
--                                                ticket is older than that.
--    Your own queries are left out. It scans 60 days of query history, so give it a
--    minute or two. Once you know the ticket's Created date, narrowing START_TIME to
--    the days around it makes it quick.
-- -------------------------------------------------------------------------------------
SELECT START_TIME,
       USER_NAME,
       ROLE_NAME,
       EXECUTION_STATUS,
       ROWS_WRITTEN_TO_RESULT,
       ROWS_PRODUCED,
       ERROR_MESSAGE,
       LEFT(REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' '), 160) AS query_start
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= DATEADD(day, -60, CURRENT_TIMESTAMP())
  AND QUERY_TEXT ILIKE '%OFFER_PROOFING_INACTIVE_PROPERTY%'
  AND (QUERY_TEXT ILIKE '%1NQCG%' OR QUERY_TEXT ILIKE '%1NNWL%')
  AND USER_NAME <> CURRENT_USER()
ORDER BY START_TIME;


-- -------------------------------------------------------------------------------------
-- 4. WHAT THE TEN GUESTS' ROWS LOOK LIKE TODAY. One row per guest.
--    Which properties each guest holds the offer at, the status of those rows, the
--    recipient group they sit in (the segment of guests an offer version went to), and
--    when the coupons are valid.
--    Useful for the reply to Maryellen, and it shows whether these guests share a
--    recipient group or are missing one particular property.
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
       COUNT(*)                                                            AS row_cnt,
       LISTAGG(DISTINCT v.PROP_CD, ', ') WITHIN GROUP (ORDER BY v.PROP_CD) AS properties,
       LISTAGG(DISTINCT TRIM(v.OFFER_STATUS_CD), ', ')                     AS statuses,
       LISTAGG(DISTINCT v.RECIPIENT_GROUP_ID::VARCHAR, ', ')               AS recipient_groups,
       LISTAGG(DISTINCT v.RECP_GRP_DESC, ' | ')                            AS group_descriptions,
       MIN(v.START_DT)                                                     AS first_coupon_start,
       MAX(v.EXPIRE_DT)                                                    AS last_coupon_expire
FROM expected e
JOIN DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW v
  ON v.GUEST_UNIQUE_ID = e.guest_id
 AND v.OFFER_ID = e.offer_id
GROUP BY e.offer_id, e.guest_id
ORDER BY e.offer_id, e.guest_id;


-- -------------------------------------------------------------------------------------
-- 5. THE SAME TEN GUESTS IN THE OFFER LEDGER, the table offer proofing is built from.
--    One row per guest per status, with the dates the source system recorded.
--    Offer proofing only keeps ledger rows that are current (IS_CURRENT = Y), not
--    deleted, in status M, P or S, and whose latest date falls in the last 180 days.
--    Look for either of these:
--      rows in some other status                 -> the guest sat in a status offer
--                                                   proofing does not show
--      a STATUS_DT or SENT_DT after the ticket   -> the guest was added or mailed after
--                                                   Maryellen looked
--    This reads the big ledger table. Run it last. If it is still going after about
--    10 minutes, cancel it and send me the rest.
-- -------------------------------------------------------------------------------------
SELECT OFFER_ID,
       GUEST_UNIQUE_ID,
       TRIM(SOURCE_SYSTEM_NM)            AS source_system,
       TRIM(OFFER_STATUS_CD)             AS status,
       CURRENT_STATUS_IND                AS is_current,
       DELETE_IND                        AS is_deleted,
       OFFER_STATUS_DT::DATE             AS status_dt,
       OFFER_SENT_DT::DATE               AS sent_dt,
       PURGE_DT                          AS purge_dt,
       MAX(REDEMPTION_DT)::DATE          AS last_redemption_dt,
       COUNT(DISTINCT VALID_PROPERTY_CD) AS properties,
       COUNT(*)                          AS ledger_rows
FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW
WHERE OFFER_ID IN ('1NQCG', '1NNWL')
  AND GUEST_UNIQUE_ID IN (
          19501340822, 16402272864, 16401084588, 15400716986,
          19909948505, 19909913144, 19909681376, 19909989947, 19909959912, 19909957629)
GROUP BY ALL
ORDER BY OFFER_ID, GUEST_UNIQUE_ID, status_dt, is_current;


-- -------------------------------------------------------------------------------------
-- 6. HOW THE LEDGER VIEW IS BUILT. Paste the result back as text.
--    It shows where GUEST_UNIQUE_ID comes from and whether the view carries load
--    timestamps. Those are what separate "the source sent it late" from "we loaded it
--    late".
-- -------------------------------------------------------------------------------------
SELECT GET_DDL('VIEW', 'DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW');
