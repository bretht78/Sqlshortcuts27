-- DAASI-3829 | Offer Proofing round 2 | Read-only Snowflake worksheet
-- Purpose: check the exact reported pairs today and reconstruct the earlier timeline.
-- Run in an authorized Snowflake worksheet; don't commit filled inputs or query outputs.
-- Round 1 was a point-in-time observation, not proof of original visibility or recovery.
-- For the timeline: find the exact reporter query in Check 3, then run Check 2 using
-- its START_TIME with the UTC offset. If it came from BigQuery, use its job history there.
-- Account Usage history may be delayed and requires appropriate privileges.

-- 1. Current object metadata. CREATED and LAST_DDL are leads, not evidence of
-- which operation occurred or whether either table was empty at the reported time.
SELECT TABLE_SCHEMA, TABLE_NAME, TABLE_TYPE, IS_DYNAMIC, CREATED, LAST_DDL,
       LAST_DDL_BY, RETENTION_TIME
FROM DAAS_PROD.INFORMATION_SCHEMA.TABLES
WHERE (TABLE_SCHEMA = 'DAAS_CORE'
       AND TABLE_NAME IN ('OFFER_PROOFING_LEDGER_DT', 'OFFER_PROOFING_PROPERTY_DT'))
   OR (TABLE_SCHEMA = 'DAAS_CORE_MARKETING_VW'
       AND TABLE_NAME IN ('OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW', 'OFFER_LEDGER_FACT_VW'))
ORDER BY TABLE_SCHEMA, TABLE_NAME;

-- 2. Per-refresh evidence for both dynamic tables around the report.
-- The last SUCCEEDED run before the query is a starting point; check the table ID,
-- action and dependency watermark, especially if the name was reused.
-- DATA_TIMESTAMP is the input snapshot watermark; REFRESH_END_TIME is completion.
-- Insert/delete counts are changes, not table size. NO_DATA is a skipped refresh.
-- REINITIALIZE has multiple possible causes. None of these fields proves pair visibility.
WITH config AS (
    -- Replace NULL::TIMESTAMP_TZ with the original query start, e.g.
    -- TO_TIMESTAMP_TZ('2000-01-01 09:00:00 +00:00', 'YYYY-MM-DD HH24:MI:SS TZH:TZM').
    SELECT NULL::TIMESTAMP_TZ AS report_ts
)
SELECT h.NAME AS table_name, h.ID AS table_id, h.QUERY_ID AS refresh_query_id,
       h.STATE, h.STATE_MESSAGE, h.REFRESH_ACTION, h.REFRESH_TRIGGER, h.REINIT_REASON,
       h.DATA_TIMESTAMP, h.REFRESH_START_TIME, h.REFRESH_END_TIME,
       h.LAST_COMPLETED_DEPENDENCY, h.TARGET_LAG_SEC,
       h.STATISTICS:numInsertedRows::NUMBER AS inserted_rows,
       h.STATISTICS:numDeletedRows::NUMBER AS deleted_rows,
       h.STATISTICS:numCopiedRows::NUMBER AS copied_rows,
       CASE
           WHEN h.REFRESH_END_TIME < c.report_ts THEN 'COMPLETED_BEFORE_QUERY'
           WHEN h.REFRESH_START_TIME > c.report_ts THEN 'STARTED_AFTER_QUERY'
           ELSE 'OVERLAPPED_QUERY_START_OR_TIMING_UNCLEAR'
       END AS timing_relative_to_query
FROM SNOWFLAKE.ACCOUNT_USAGE.DYNAMIC_TABLE_REFRESH_HISTORY h
CROSS JOIN config c
WHERE h.DATABASE_NAME = 'DAAS_PROD'
  AND h.SCHEMA_NAME = 'DAAS_CORE'
  AND h.NAME IN ('OFFER_PROOFING_LEDGER_DT', 'OFFER_PROOFING_PROPERTY_DT')
  AND h.REFRESH_START_TIME >= DATEADD(day, -7, c.report_ts)
  AND h.REFRESH_START_TIME < DATEADD(day, 2, c.report_ts)
ORDER BY h.NAME, h.REFRESH_START_TIME, h.QUERY_ID;
-- If no preceding successful run is visible, widen the lookback or check permissions.

-- 3. Original Snowflake query by ID. A missing history row is inconclusive.
-- Verify the executed object, role, and predicates; query history is not row-level
-- evidence. A SELECT COUNT(*) can return one result row even if its count is zero.
-- If no query ID is available, obtain the original SQL, offset-qualified time and
-- execution context before drawing conclusions from text searches.
SELECT QUERY_ID, START_TIME, END_TIME, DATABASE_NAME, SCHEMA_NAME, USER_NAME,
       ROLE_NAME, EXECUTION_STATUS, ROWS_WRITTEN_TO_RESULT, QUERY_TEXT
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE QUERY_ID = '<REPORTER_QUERY_ID>';

-- 4. Current final-view scorecard: exactly one row per supplied pair.
-- If fewer than ten valid distinct pairs are provided, the input guard returns
-- no rows. That is NOT a clean result. With valid inputs, zero means no view match.
WITH pair_input AS (
    -- Replace all ten pairs here, in your PRIVATE worksheet only.
    SELECT column1::VARCHAR AS offer_id, column2::NUMBER(38,0) AS guest_id
    FROM VALUES
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL)
),
valid_pairs AS (
    SELECT DISTINCT offer_id, guest_id
    FROM pair_input
    WHERE offer_id IS NOT NULL AND offer_id NOT IN ('', '<OFFER_ID>')
      AND guest_id IS NOT NULL
),
expected AS (
    SELECT offer_id, guest_id
    FROM valid_pairs
    WHERE (SELECT COUNT(*) FROM valid_pairs) = 10
)
SELECT e.offer_id, e.guest_id,
       COUNT(v.GUEST_UNIQUE_ID) AS view_row_count,
       COUNT(DISTINCT v.PROP_CD) AS property_count,
       LISTAGG(DISTINCT v.PROP_CD, ', ') WITHIN GROUP (ORDER BY v.PROP_CD) AS properties,
       LISTAGG(DISTINCT TRIM(v.OFFER_STATUS_CD), ', ') AS statuses,
       LISTAGG(DISTINCT v.RECIPIENT_GROUP_ID::VARCHAR, ', ') AS recipient_groups,
       MIN(v.START_DT) AS first_coupon_start,
       MAX(v.EXPIRE_DT) AS last_coupon_expiration
FROM expected e
LEFT JOIN DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW v
  ON v.OFFER_ID = e.offer_id
 AND v.GUEST_UNIQUE_ID = e.guest_id
GROUP BY e.offer_id, e.guest_id
ORDER BY e.offer_id, e.guest_id;

-- 5. Current ledger evidence. Copy the SAME exact pair list from Check 4.
-- Multiple rows per pair can be legitimate (source, status, flags and dates).
-- Check 5 deliberately doesn't impose downstream status/window rules; verify them
-- in the definitions in Check 6. Status and sent dates are business timestamps,
-- not ingestion times. A zero count means no matching row in this ledger view now.
WITH pair_input AS (
    -- Replace all ten pairs here, in your PRIVATE worksheet only.
    SELECT column1::VARCHAR AS offer_id, column2::NUMBER(38,0) AS guest_id
    FROM VALUES
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL),
        ('<OFFER_ID>', NULL)
),
valid_pairs AS (
    SELECT DISTINCT offer_id, guest_id
    FROM pair_input
    WHERE offer_id IS NOT NULL AND offer_id NOT IN ('', '<OFFER_ID>')
      AND guest_id IS NOT NULL
),
expected AS (
    SELECT offer_id, guest_id
    FROM valid_pairs
    WHERE (SELECT COUNT(*) FROM valid_pairs) = 10
)
SELECT e.offer_id, e.guest_id, TRIM(l.SOURCE_SYSTEM_NM) AS source_system,
       TRIM(l.OFFER_STATUS_CD) AS status, l.CURRENT_STATUS_IND AS is_current,
       l.DELETE_IND AS is_deleted, l.OFFER_STATUS_DT AS status_ts,
       l.OFFER_SENT_DT AS sent_ts, l.PURGE_DT,
       MAX(l.REDEMPTION_DT) AS last_redemption_ts,
       COUNT(DISTINCT l.VALID_PROPERTY_CD) AS property_count,
       COUNT(l.GUEST_UNIQUE_ID) AS ledger_row_count
FROM expected e
LEFT JOIN DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW l
  ON l.OFFER_ID = e.offer_id
 AND l.GUEST_UNIQUE_ID = e.guest_id
GROUP BY e.offer_id, e.guest_id, TRIM(l.SOURCE_SYSTEM_NM), TRIM(l.OFFER_STATUS_CD),
         l.CURRENT_STATUS_IND, l.DELETE_IND, l.OFFER_STATUS_DT, l.OFFER_SENT_DT, l.PURGE_DT
ORDER BY e.offer_id, e.guest_id, status_ts, is_current;

-- 6. Check actual filters and look for ingestion/audit timestamps. Current DDL
-- isn't necessarily the DDL in use when the report ran. Use retained historical
-- evidence or audited loads to prove when the exact pairs first became visible.
SELECT GET_DDL('DYNAMIC_TABLE', 'DAAS_PROD.DAAS_CORE.OFFER_PROOFING_LEDGER_DT');
SELECT GET_DDL('DYNAMIC_TABLE', 'DAAS_PROD.DAAS_CORE.OFFER_PROOFING_PROPERTY_DT');
SELECT GET_DDL('VIEW', 'DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW');

-- BigQuery is a separate check: run it in the BigQuery editor in the reporter's
-- project/location, with the same exact pairs and consumer predicates. Neither a
-- current Snowflake match nor Snowflake refresh history proves BigQuery parity.
