-- =====================================================================================
-- DAASI-3829 · Offer Proofing · CLOSING EVIDENCE   (run this instead of the round 3 file)
-- Read-only. Runs against DAAS_PROD. Run top to bottom.
--
-- The story so far (all times Pacific):
--   Oct 19          both offers sent
--   Oct 20  11:08   the ticket's check returns 0 rows. Still 0 at 8:34 PM.
--   Oct 21  06:53   the same check returns rows, and has ever since
--   Nov 30          confirmed present in Snowflake and in BigQuery
--
-- What these queries add: WHY the offers were not there on Oct 20, and whether that
-- delay was unusual.
--   1, 4 and 5 are already in the form I would put on the ticket.
--   2 and 3 supply the "why". Once I see them I will fold them, with 1, into a single
--       timeline query for the ticket.
--   6 is only a clock check so I read the load times correctly.
-- =====================================================================================


-- -------------------------------------------------------------------------------------
-- 1. THE TICKET'S CHECK, EVERY TIME ANYONE RAN IT.
--    Same query, same guests. Read down ROWS_RETURNED: that column is the whole story
--    of what went wrong and when it cleared.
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
ORDER BY START_TIME;


-- -------------------------------------------------------------------------------------
-- 2. EVERY REBUILD OF THE OFFER PROOFING TABLE, OCT 18 TO OCT 21.
--    DATA_AS_OF is the moment a rebuild's data is "as of". A rebuild can only show what
--    was in the offer ledger at that moment.
--    What to read off: which Oct 19 rebuild failed, and the DATA_AS_OF of the rebuilds
--    that succeeded on Oct 20 and Oct 21.
-- -------------------------------------------------------------------------------------
SELECT REFRESH_START_TIME                 AS rebuild_started,
       REFRESH_END_TIME                   AS rebuild_finished,
       DATA_TIMESTAMP                     AS data_as_of,
       STATE                              AS result,
       STATISTICS:numInsertedRows::NUMBER AS rows_written,
       LEFT(STATE_MESSAGE, 60)            AS problem
FROM SNOWFLAKE.ACCOUNT_USAGE.DYNAMIC_TABLE_REFRESH_HISTORY
WHERE DATABASE_NAME = 'DAAS_PROD'
  AND SCHEMA_NAME = 'DAAS_CORE'
  AND NAME = 'OFFER_PROOFING_PROPERTY_DT'
  AND REFRESH_START_TIME >= '2026-10-18'
  AND REFRESH_START_TIME <  '2026-10-22'
ORDER BY REFRESH_START_TIME;


-- -------------------------------------------------------------------------------------
-- 3. WHEN THE TWO OFFERS REACHED OUR LEDGER (the ten guests from the ticket).
--      SENT_DATE           the date the source system says the offer was sent
--      SOURCE_WROTE_...    when the source system (PDB) wrote the rows
--      LOADED_...          when our platform loaded them into the offer ledger
--      UPDATED_...         when our platform last touched them
--      LOAD_JOB and LOAD_BATCH_STARTED name the load that brought them in. They come
--      back blank if the batch table has no match, which is fine.
--    Hold LOADED_FIRST against DATA_AS_OF in query 2:
--      loaded AFTER the Oct 20 rebuild's DATA_AS_OF
--          -> the offers reached our ledger too late for that rebuild. Offer Proofing
--             showed what it had. The delay is upstream of it.
--      loaded BEFORE a rebuild that succeeded
--          -> the rows were already here and that rebuild still left them out. Then a
--             lookup or a filter held them back, and I will chase that next.
--    Same cost as check 5 in round 2.
-- -------------------------------------------------------------------------------------
SELECT f.OFFER_ID,
       COUNT(DISTINCT f.GUEST_UNIQUE_ID)      AS guests,
       COUNT(DISTINCT f.OFFER_LEDGER_FACT_SK) AS ledger_rows,
       MIN(f.OFFER_SENT_DT)::DATE             AS sent_date,
       MIN(f.SOURCE_UPDATED_TIMESTAMP)        AS source_wrote_first,
       MAX(f.SOURCE_UPDATED_TIMESTAMP)        AS source_wrote_last,
       MIN(f.CREATED_DTTM)                    AS loaded_first,
       MAX(f.CREATED_DTTM)                    AS loaded_last,
       MIN(f.UPDATED_DTTM)                    AS updated_first,
       MAX(f.UPDATED_DTTM)                    AS updated_last,
       MIN(j.JOB_NAME)                        AS load_job,
       MIN(b.BATCH_START_DATE)                AS load_batch_started,
       LISTAGG(DISTINCT b.BATCH_STATUS, ', ') AS load_batch_status
FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW f
LEFT JOIN DAAS_PROD.DAAS_COMMON.BATCH_S02 b
       ON b.BATCH_ID = f.BATCH_ID
LEFT JOIN DAAS_PROD.DAAS_COMMON.JOB j
       ON j.JOB_ID = b.JOB_ID
WHERE f.OFFER_ID IN ('1NQCG', '1NNWL')
  AND f.GUEST_UNIQUE_ID IN (
          19501340822, 16402272864, 16401084588, 15400716986,
          19909948505, 19909913144, 19909681376, 19909989947, 19909959912, 19909957629)
GROUP BY f.OFFER_ID
ORDER BY f.OFFER_ID;


-- -------------------------------------------------------------------------------------
-- 4. WAS THAT DELAY UNUSUAL?  One row per send date, Oct 12 to Oct 26.
--    For every offer sent that day: the hours between the start of the send date and
--    the offer first landing in our ledger.
--    Read down the two HOURS columns and see whether Oct 19 stands out from the days
--    around it. If it does, Oct 19 was an incident. If it does not, this is simply how
--    long a send takes to reach Offer Proofing, and the lesson is about expectations.
--    (Two HOURS columns because I do not know yet whether the ledger inserts a new row
--     when an offer is mailed or updates an existing one. One of the two will be the
--     meaningful one, and query 3 tells me which.)
--    This reads the base ledger table for two weeks of sends. Give it a few minutes.
--    If the base table is refused for your role, skip it and tell me.
-- -------------------------------------------------------------------------------------
WITH per_offer AS (
    SELECT OFFER_ID,
           MIN(OFFER_SENT_DT)::DATE AS sent_date,
           MIN(CREATED_DTTM)        AS first_loaded,
           MIN(UPDATED_DTTM)        AS first_updated,
           COUNT(*)                 AS ledger_rows
    FROM DAAS_PROD.DAAS_CORE.OFFER_LEDGER_FACT
    WHERE OFFER_SENT_DT >= '2026-10-12'
      AND OFFER_SENT_DT <  '2026-10-27'
      AND CURRENT_STATUS_IND = 'Y'
      AND DELETE_IND = 'N'
      AND TRIM(OFFER_STATUS_CD) = 'M'
    GROUP BY OFFER_ID
)
SELECT sent_date,
       DAYNAME(sent_date)                               AS weekday,
       COUNT(*)                                         AS offers_sent,
       SUM(ledger_rows)                                 AS ledger_rows,
       MEDIAN(DATEDIFF(hour, sent_date, first_loaded))  AS hours_to_first_load,
       MEDIAN(DATEDIFF(hour, sent_date, first_updated)) AS hours_to_first_update,
       MIN(first_loaded)                                AS earliest_load,
       MAX(first_loaded)                                AS latest_load
FROM per_offer
GROUP BY sent_date
ORDER BY sent_date;


-- -------------------------------------------------------------------------------------
-- 5. TODAY: ALL TEN GUESTS ARE IN OFFER PROOFING.  (what went right)
--    One row per guest/offer pair from the ticket. ROWS_THIS_OFFER above 0 on every
--    line means the ticket's complaint no longer holds.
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


-- -------------------------------------------------------------------------------------
-- 6. CLOCK CHECK. Not for the ticket.
--    The load times in 3 and 4 may be stored in UTC or in Pacific time, and the two are
--    7 hours apart in October. This puts the newest load times next to the current
--    time on both clocks, so I can tell which clock those columns use.
-- -------------------------------------------------------------------------------------
SELECT (SELECT MAX(CREATED_DTTM)
        FROM DAAS_PROD.DAAS_CORE.OFFER_LEDGER_FACT
        WHERE CREATED_DTTM >= DATEADD(day, -3, CURRENT_DATE()))  AS newest_ledger_load,
       (SELECT MAX(BATCH_START_DATE)
        FROM DAAS_PROD.DAAS_COMMON.BATCH_S02)                    AS newest_batch_start,
       CURRENT_TIMESTAMP()                                       AS now_local,
       SYSDATE()                                                 AS now_utc;
