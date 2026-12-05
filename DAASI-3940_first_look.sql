/* ==========================================================================================
   DAASI-3940  RATINGS_FACT_VW variances - first look                          2026-12-04

   Six checks. Every one only reads. Nothing is created or changed.
   Run each one on its own in PROD and send back the result grids.
   If a check stops on a column name, send me the error text and go on to the next one.

   Scope: CAC, business dates in August 2026 (the example in both attached workbooks).
   The ticket text says "CEC" but the workbooks show CAC. If CEC is a real property and is
   the one meant, change 'CAC' wherever it appears.

   The complaint: "Actual" for months that closed long ago came out different on 12/2 than
   it did on 10/31.
     Actual = what the casino really won or lost on a guest's play.
     Theo   = what the game's math says the casino should win on that much play.
   A jackpot is a payout, so it moves Actual and leaves theo alone.

   On our side, a closed month can only move if rows were added, rows were changed, or the
   view reads them differently (its text changed, or a table it joins to changed).
   Check 1 covers the view's text, checks 2 to 4 cover the rows, check 5 covers the view's
   joins, and check 6 cross-checks the lot.
   ========================================================================================== */


-- ------------------------------------------------------------------------------------------
-- 1. THE VIEW: its text, and every version it has had.
--    Explorer shows nothing because the view is secure. This list is the route that worked
--    on DAASI-3914. It also keeps old versions: a view that was redeployed leaves the old
--    one behind as a row with a DELETED time. So:
--      one row                     = the view has not been replaced, cross it off
--      a row created after 10/30   = the view was redeployed between the two report runs
--      same TEXT_FINGERPRINT       = redeployed, but the logic did not change
--    FROM_ONWARD is the joins and filters, the part that decides which rows count. If the
--    full text is long to send, that column is the one I need most.
-- ------------------------------------------------------------------------------------------
SELECT CREATED,
       LAST_DDL,
       LAST_DDL_BY,
       DELETED,
       IS_SECURE,
       LENGTH(VIEW_DEFINITION)                                                              AS TEXT_LENGTH,
       MD5(REGEXP_REPLACE(VIEW_DEFINITION, '\\s+', ''))                                     AS TEXT_FINGERPRINT,
       SUBSTR(VIEW_DEFINITION, REGEXP_INSTR(VIEW_DEFINITION, '\\sFROM\\s', 1, 1, 0, 'i'))   AS FROM_ONWARD,
       VIEW_DEFINITION
FROM SNOWFLAKE.ACCOUNT_USAGE.VIEWS
WHERE TABLE_CATALOG = 'DAAS_PROD'
  AND TABLE_SCHEMA  = 'DAAS_CORE_GAMING_VW'
  AND TABLE_NAME    = 'RATINGS_FACT_VW'
ORDER BY CREATED DESC;


-- ------------------------------------------------------------------------------------------
-- 2. WHEN DID AUGUST'S ROWS ARRIVE?
--    CREATED_DTTM is when a row landed in our table, not when the play happened. August's
--    play should have landed in August and the first days of September.
--      A line for 2026-11 or 2026-12 = rows added to August after the 10/31 report ran.
--        That is the reporter's theory. If they are jackpots, ZERO_LENGTH_ROWS is close to
--        ROW_CNT (start time = end time: an event, not a stretch of play) and THEO_LIVE is
--        near 0. If THEO_LIVE is large, whole ratings were added, not just jackpots.
--      OLD_ROWS_CHANGED above 0 = rows that were already there were updated after 10/30.
--        Check 4 says who did it.
-- ------------------------------------------------------------------------------------------
SELECT TO_CHAR(DATE_TRUNC('MONTH', CREATED_DTTM), 'YYYY-MM')                      AS LOADED_IN,
       COUNT(*)                                                                   AS ROW_CNT,
       COUNT_IF(DELETE_IND = 'Y')                                                 AS DELETED_ROWS,
       COUNT_IF(START_TM = END_TM)                                                AS ZERO_LENGTH_ROWS,
       SUM(IFF(DELETE_IND = 'Y', 0, WIN_LOSS_AMT))                                AS ACTUAL_LIVE,
       SUM(IFF(DELETE_IND = 'Y', WIN_LOSS_AMT, 0))                                AS ACTUAL_DELETED,
       SUM(IFF(DELETE_IND = 'Y', 0, THEO_WIN_AMT))                                AS THEO_LIVE,
       SUM(IFF(DELETE_IND = 'Y', THEO_WIN_AMT, 0))                                AS THEO_DELETED,
       COUNT_IF(CREATED_DTTM < '2026-10-31' AND UPDATED_DTTM >= '2026-10-31')     AS OLD_ROWS_CHANGED
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
GROUP BY 1
ORDER BY 1;


-- ------------------------------------------------------------------------------------------
-- 3. THE ROWS ADDED AFTER 10/30: who loaded them, and did we already have them?
--    Each late row is compared with the August rows that were in the table before 10/31,
--    two ways: by its rating number, and by guest + date + start time + end time.
--      no / no      = nothing like it existed before. New to us: a late arrival or a backfill.
--      still live   = the same rating is in the table twice and both copies count.
--                     That is a double count.
--      deleted      = a newer version of a rating whose old version was retired.
--                     That is a correction.
--    LOADED_BY is the signature of the load that wrote the rows. One-time loads and replays
--    have signed their work before (the 11/11 load and the 11/20 replay on DAASI-3914 did).
--    FIRST_LOADED = LAST_LOADED means one single statement wrote the whole group.
-- ------------------------------------------------------------------------------------------
WITH AUG AS (
    SELECT GUEST_UNIQUE_ID, BUSINESS_DT, TRANSACTION_NBR, START_TM, END_TM,
           GAME_TYPE_CD, RATING_STATUS_CD, DELETE_IND, SOURCE_SYSTEM_NM,
           CREATED_BY, CREATED_DTTM, WIN_LOSS_AMT, THEO_WIN_AMT
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE PROPERTY_CD = 'CAC'
      AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
),
BEFORE_BY_NUMBER AS (
    SELECT TRANSACTION_NBR,
           MAX(IFF(DELETE_IND = 'Y', 0, 1))   AS HAS_LIVE
    FROM AUG
    WHERE CREATED_DTTM < '2026-10-31'
      AND TRANSACTION_NBR IS NOT NULL
    GROUP BY 1
),
BEFORE_BY_GUEST_TIME AS (
    SELECT GUEST_UNIQUE_ID, BUSINESS_DT, START_TM, END_TM,
           MAX(IFF(DELETE_IND = 'Y', 0, 1))   AS HAS_LIVE
    FROM AUG
    WHERE CREATED_DTTM < '2026-10-31'
    GROUP BY 1, 2, 3, 4
)
SELECT L.CREATED_BY                                                               AS LOADED_BY,
       L.SOURCE_SYSTEM_NM,
       L.GAME_TYPE_CD,
       L.RATING_STATUS_CD,
       L.DELETE_IND,
       CASE WHEN N.HAS_LIVE = 1 THEN 'still live'
            WHEN N.HAS_LIVE = 0 THEN 'deleted'
            ELSE 'no' END                                                         AS SAME_NUMBER_BEFORE,
       CASE WHEN T.HAS_LIVE = 1 THEN 'still live'
            WHEN T.HAS_LIVE = 0 THEN 'deleted'
            ELSE 'no' END                                                         AS SAME_GUEST_AND_TIME_BEFORE,
       COUNT(*)                                                                   AS ROW_CNT,
       COUNT_IF(L.START_TM = L.END_TM)                                            AS ZERO_LENGTH_ROWS,
       SUM(L.WIN_LOSS_AMT)                                                        AS ACTUAL,
       SUM(L.THEO_WIN_AMT)                                                        AS THEO,
       MIN(L.CREATED_DTTM)                                                        AS FIRST_LOADED,
       MAX(L.CREATED_DTTM)                                                        AS LAST_LOADED
FROM AUG L
LEFT JOIN BEFORE_BY_NUMBER N
       ON N.TRANSACTION_NBR = L.TRANSACTION_NBR
LEFT JOIN BEFORE_BY_GUEST_TIME T
       ON T.GUEST_UNIQUE_ID = L.GUEST_UNIQUE_ID
      AND T.BUSINESS_DT     = L.BUSINESS_DT
      AND T.START_TM        = L.START_TM
      AND T.END_TM          = L.END_TM
WHERE L.CREATED_DTTM >= '2026-10-31'
GROUP BY 1, 2, 3, 4, 5, 6, 7
ORDER BY ROW_CNT DESC
LIMIT 50;


-- ------------------------------------------------------------------------------------------
-- 4. THE ROWS THAT WERE ALREADY THERE AND WERE CHANGED AFTER 10/30: who changed them?
--      DELETE_IND = Y  = rows that may have been live on 10/31 and retired since. Their
--                        Actual has left the total.
--      A replay only stamps the row (who and when) and leaves the amounts alone, so a line
--      signed by a replay is harmless on its own.
-- ------------------------------------------------------------------------------------------
SELECT UPDATED_BY                                AS CHANGED_BY,
       DELETE_IND,
       COUNT(*)                                  AS ROW_CNT,
       COUNT_IF(REPLAY_COUNTER IS NOT NULL)      AS HAVE_REPLAY_COUNTER,
       SUM(WIN_LOSS_AMT)                         AS ACTUAL,
       SUM(THEO_WIN_AMT)                         AS THEO,
       MIN(UPDATED_DTTM)                         AS FIRST_CHANGED,
       MAX(UPDATED_DTTM)                         AS LAST_CHANGED
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
  AND CREATED_DTTM <  '2026-10-31'
  AND UPDATED_DTTM >= '2026-10-31'
GROUP BY 1, 2
ORDER BY ROW_CNT DESC
LIMIT 50;


-- ------------------------------------------------------------------------------------------
-- 5. DOES THE VIEW AGREE WITH THE TABLE UNDER IT?
--      Line 1 ROW_CNT above DISTINCT_RATINGS = the view repeats some ratings (a join inside
--        it matches more than once), which inflates every total. The table would be innocent.
--      Line 1 equal to line 2 or to line 3   = the view passes the table straight through
--        (every row, or live rows only).
-- ------------------------------------------------------------------------------------------
SELECT '1 VIEW (what the report reads)'          AS READ_FROM,
       COUNT(*)                                  AS ROW_CNT,
       COUNT(DISTINCT RATINGS_FACT_SK)           AS DISTINCT_RATINGS,
       SUM(THEO_WIN_AMT)                         AS THEO
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
UNION ALL
SELECT '2 TABLE, every row',
       COUNT(*),
       COUNT(DISTINCT RATINGS_FACT_SK),
       SUM(THEO_WIN_AMT)
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
UNION ALL
SELECT '3 TABLE, live rows only',
       COUNT(*),
       COUNT(DISTINCT RATINGS_FACT_SK),
       SUM(THEO_WIN_AMT)
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
  AND COALESCE(DELETE_IND, 'N') <> 'Y'
ORDER BY 1;


-- ------------------------------------------------------------------------------------------
-- 6. THE TIME MACHINE (it may not be available, and that is fine).
--    Snowflake can read a table as it stood at an earlier moment, for as many days back as
--    the table is set to keep. This reads August as it stood when October ended, next to
--    August as it stands now: the two report runs side by side, from one query.
--    If it fails with "Time travel data is not available", the table does not keep five
--    weeks of history. Skip it. Checks 2 to 4 rebuild the same picture from the load dates.
-- ------------------------------------------------------------------------------------------
SELECT '1 AS OCTOBER ENDED'                              AS TABLE_READ,
       COUNT(*)                                          AS ROW_CNT,
       COUNT_IF(DELETE_IND = 'Y')                        AS DELETED_ROWS,
       SUM(IFF(DELETE_IND = 'Y', 0, WIN_LOSS_AMT))       AS ACTUAL_LIVE,
       SUM(IFF(DELETE_IND = 'Y', WIN_LOSS_AMT, 0))       AS ACTUAL_DELETED,
       SUM(IFF(DELETE_IND = 'Y', 0, THEO_WIN_AMT))       AS THEO_LIVE
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT AT (TIMESTAMP => '2026-11-01 00:00:00'::TIMESTAMP_LTZ)
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
UNION ALL
SELECT '2 NOW',
       COUNT(*),
       COUNT_IF(DELETE_IND = 'Y'),
       SUM(IFF(DELETE_IND = 'Y', 0, WIN_LOSS_AMT)),
       SUM(IFF(DELETE_IND = 'Y', WIN_LOSS_AMT, 0)),
       SUM(IFF(DELETE_IND = 'Y', 0, THEO_WIN_AMT))
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
ORDER BY 1;
