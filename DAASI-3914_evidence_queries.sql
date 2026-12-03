-- =====================================================================================================
-- DAASI-3914  Evidence queries for the validation document
-- Every statement in this file only reads. Part A reads UAT, Part C reads PROD.
-- Part B, the side-by-side check, is its own file: DAASI-3914_uat_side_by_side.sql.
--
-- For each query: run it, compare the result with the lines written above it, take the screenshot and
-- paste it into the Word document under the same label. If a result is not what is written here, send
-- it to me before it goes into the document.
--
-- THREE OF THESE READ THE PAST, AND THE PAST DOES NOT KEEP:
--   C4a, C4b   PROD as it was two minutes before the 11/26 replay. If PROD keeps seven days of history,
--              as UAT's batch tables do, they stop working at about 8 PM Central TONIGHT (12/3).
--              Run these two first. They are optional: C1 to C3 stand without them.
--   A3         UAT at four moments of this morning's test. If UAT's ratings and trips tables keep seven
--              days it is good until 12/10. If they keep one day it ends tomorrow at 10 AM Central.
--              Run it today.
--   If one of them answers "Time travel data is not available", that history is gone or was never
--   kept that long. Nothing is wrong. Use the fallback named beside the query.
--
-- (Theo is the casino's expected win on a guest's play. A void is a rating the property cancelled.
--  A link is the row that ties a rating to a trip. Snowflake's clock here is Pacific: Central minus 2.)
-- =====================================================================================================


-- =====================================================================================================
-- PART A. The fix, tested in UAT on 12/2 and 12/3 (reads UAT only). Role: DAAS_UAT_DEVELOPER.
-- =====================================================================================================

-- A1. THE CODE THAT WAS TESTED, and the code it replaces.
--     Expect two lines:
--       DAAS_PROD   LAST_ALTERED 2024-01-10 07:19:51.154 -0800   IS_THE_CORRECTED_V1_6 FALSE
--       DAAS_UAT    LAST_ALTERED 2026-12-03 08:02:01.588 -0800   IS_THE_CORRECTED_V1_6 TRUE
--     TEXT_LENGTH should read about 29,327 for PROD and 31,532 for UAT.
--     If the UAT line still shows 2026-12-02 and FALSE, this history view is running behind: run it
--     again in an hour. If the PROD line shows any date later than January 2024, tell me before
--     anything is deployed: PROD's procedure has changed since the fix was written against it.
SELECT PROCEDURE_CATALOG                                           AS ENVIRONMENT,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)                                AS TEXT_LENGTH,
       POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN PROCEDURE_DEFINITION) > 0
       AND POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN PROCEDURE_DEFINITION)
           < POSITION('NVL(RF_TEMP.START_TM' IN PROCEDURE_DEFINITION)      AS IS_THE_CORRECTED_V1_6
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG IN ('DAAS_PROD', 'DAAS_UAT')
  AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
  AND DELETED IS NULL
ORDER BY 1;

-- A2. THE RUN LOG. The rating step's own totals for each of the four times it ran in the test.
--     Expect exactly these four lines (the same numbers as your 10:30 photo):
--       first try   5730342  FAILURE  2026-12-02 17:31:56                   no counts
--       run 1       5730386  SUCCESS  2026-12-03 08:14:53  rows read 24, links added 18, changed 12
--       run 2       5730387  SUCCESS  2026-12-03 08:24:45  rows read 10, links added  0, changed  6
--       run 3       5730388  SUCCESS  2026-12-03 08:28:44  rows read  2, links added  6, changed  0
--     TRIPS_ADDED and TRIPS_CHANGED are 0 on all three runs.
SELECT CASE B.BATCH_ID WHEN 5730342 THEN 'first try, before the correction'
                       WHEN 5730386 THEN 'run 1: all 24 ratings, voids included'
                       WHEN 5730387 THEN 'run 2: one void, one delete, the 9/26 voids again'
                       WHEN 5730388 THEN 'run 3: the two ratings put back'
       END                                                                                 AS TEST_RUN,
       B.BATCH_ID,
       B.BATCH_STATUS,
       B.BATCH_START_DATE,
       B.UPDATED_DTTM                                                                      AS FINISHED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Source_Rec_Count', M.BATCH_METRIC_VALUE, NULL))        AS ROWS_READ,
       MAX(IFF(M.BATCH_METRIC_CD = 'Detail_Insert_Count', M.BATCH_METRIC_VALUE, NULL))     AS LINKS_ADDED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Detail_Update_Count', M.BATCH_METRIC_VALUE, NULL))     AS LINKS_CHANGED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Master_Insert_Count', M.BATCH_METRIC_VALUE, NULL))     AS TRIPS_ADDED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Master_Update_Count', M.BATCH_METRIC_VALUE, NULL))     AS TRIPS_CHANGED
FROM DAAS_UAT.DAAS_COMMON.BATCH_S02 B
JOIN DAAS_UAT.DAAS_COMMON.JOB J
  ON J.JOB_ID = B.JOB_ID
LEFT JOIN DAAS_UAT.DAAS_COMMON.BATCH_METRICS_S02 M
       ON M.BATCH_ID = B.BATCH_ID
WHERE J.JOB_NAME = 'TRIP_RATING_DOMAIN_PIPELINE'
  AND B.BATCH_ID IN (5730342, 5730386, 5730387, 5730388)
GROUP BY 1, 2, 3, 4, 5
ORDER BY B.BATCH_ID;

-- A3. THE WHOLE TEST IN ONE GRID: the three groups of test ratings at four moments. It asks Snowflake
--     for the tables as they were at each moment (Time Travel). The moments sit between the runs in
--     A2: 08:00 is before run 1 and before the corrected procedure went in (08:02), 08:20 is after
--     run 1, 08:26:30 is after run 2, and the last is now.
--     Expect twelve lines:
--       MOMENT           GROUP           RATINGS LIVE ON_A_TRIP LINKS REMOVED THEO_ON_TRIPS
--       1 before run 1   1 guest 9/25       9     3      0       0      0         0.00
--                        2 guest 9/26      11     3      0       0      0         0.00
--                        3 control          4     4      4      12      0       395.00
--       2 after run 1    1 guest 9/25       9     3      3       9      0       162.36
--                        2 guest 9/26      11     3      3       9      0       109.09
--                        3 control          4     4      4      12      0       395.00
--       3 after run 2    1 guest 9/25       9     2      2       6      3       129.97
--                        2 guest 9/26      11     3      3       9      0       109.09
--                        3 control          4     3      3       9      3        26.00
--       4 after run 3    1 guest 9/25       9     3      3       9      3       162.36
--                        2 guest 9/26      11     3      3       9      0       109.09
--                        3 control          4     4      4      12      3       395.00
--     Fallback if Time Travel is refused: run A3b. It gives the last three lines, and the three earlier
--     moments are the P1 results you already sent me (last night's text and this morning's photos).
WITH MOMENT_1 AS (
    SELECT '1 before run 1'                          AS MOMENT,
           '2026-12-03 08:00:00'                     AS SNOWFLAKE_TIME,
           T.TEST_GROUP,
           T.THEO,
           R.RATING_STATUS_CD,
           R.DELETE_IND,
           IFNULL(L.LIVE_LINKS, 0)                             AS LIVE_LINKS,
           IFNULL(L.REMOVED_LINKS, 0)                          AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
    JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT AT(TIMESTAMP => '2026-12-03 08:00:00 -0800'::TIMESTAMP_LTZ) R
      ON R.RATINGS_FACT_SK = T.SK
     AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
    LEFT JOIN (
        SELECT D.TRANSACTION_TABLE_SK                          AS SK,
               COUNT_IF(D.DELETE_IND = 'N')                    AS LIVE_LINKS,
               COUNT_IF(D.DELETE_IND <> 'N')                   AS REMOVED_LINKS
        FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL AT(TIMESTAMP => '2026-12-03 08:00:00 -0800'::TIMESTAMP_LTZ) D
        WHERE D.TRANSACTION_TYPE = 'RATINGS'
          AND D.BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
          AND D.TRANSACTION_TABLE_SK IN (SELECT SK FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
        GROUP BY 1
    ) L
      ON L.SK = T.SK
),
MOMENT_2 AS (
    SELECT '2 after run 1'                           AS MOMENT,
           '2026-12-03 08:20:00'                     AS SNOWFLAKE_TIME,
           T.TEST_GROUP,
           T.THEO,
           R.RATING_STATUS_CD,
           R.DELETE_IND,
           IFNULL(L.LIVE_LINKS, 0)                             AS LIVE_LINKS,
           IFNULL(L.REMOVED_LINKS, 0)                          AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
    JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT AT(TIMESTAMP => '2026-12-03 08:20:00 -0800'::TIMESTAMP_LTZ) R
      ON R.RATINGS_FACT_SK = T.SK
     AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
    LEFT JOIN (
        SELECT D.TRANSACTION_TABLE_SK                          AS SK,
               COUNT_IF(D.DELETE_IND = 'N')                    AS LIVE_LINKS,
               COUNT_IF(D.DELETE_IND <> 'N')                   AS REMOVED_LINKS
        FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL AT(TIMESTAMP => '2026-12-03 08:20:00 -0800'::TIMESTAMP_LTZ) D
        WHERE D.TRANSACTION_TYPE = 'RATINGS'
          AND D.BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
          AND D.TRANSACTION_TABLE_SK IN (SELECT SK FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
        GROUP BY 1
    ) L
      ON L.SK = T.SK
),
MOMENT_3 AS (
    SELECT '3 after run 2'                           AS MOMENT,
           '2026-12-03 08:26:30'                     AS SNOWFLAKE_TIME,
           T.TEST_GROUP,
           T.THEO,
           R.RATING_STATUS_CD,
           R.DELETE_IND,
           IFNULL(L.LIVE_LINKS, 0)                             AS LIVE_LINKS,
           IFNULL(L.REMOVED_LINKS, 0)                          AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
    JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT AT(TIMESTAMP => '2026-12-03 08:26:30 -0800'::TIMESTAMP_LTZ) R
      ON R.RATINGS_FACT_SK = T.SK
     AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
    LEFT JOIN (
        SELECT D.TRANSACTION_TABLE_SK                          AS SK,
               COUNT_IF(D.DELETE_IND = 'N')                    AS LIVE_LINKS,
               COUNT_IF(D.DELETE_IND <> 'N')                   AS REMOVED_LINKS
        FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL AT(TIMESTAMP => '2026-12-03 08:26:30 -0800'::TIMESTAMP_LTZ) D
        WHERE D.TRANSACTION_TYPE = 'RATINGS'
          AND D.BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
          AND D.TRANSACTION_TABLE_SK IN (SELECT SK FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
        GROUP BY 1
    ) L
      ON L.SK = T.SK
),
MOMENT_4 AS (
    SELECT '4 after run 3'                           AS MOMENT,
           'now'                                     AS SNOWFLAKE_TIME,
           T.TEST_GROUP,
           T.THEO,
           R.RATING_STATUS_CD,
           R.DELETE_IND,
           IFNULL(L.LIVE_LINKS, 0)                             AS LIVE_LINKS,
           IFNULL(L.REMOVED_LINKS, 0)                          AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
    JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT R
      ON R.RATINGS_FACT_SK = T.SK
     AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
    LEFT JOIN (
        SELECT D.TRANSACTION_TABLE_SK                          AS SK,
               COUNT_IF(D.DELETE_IND = 'N')                    AS LIVE_LINKS,
               COUNT_IF(D.DELETE_IND <> 'N')                   AS REMOVED_LINKS
        FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL D
        WHERE D.TRANSACTION_TYPE = 'RATINGS'
          AND D.BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
          AND D.TRANSACTION_TABLE_SK IN (SELECT SK FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
        GROUP BY 1
    ) L
      ON L.SK = T.SK
)
SELECT P.MOMENT,
       P.SNOWFLAKE_TIME,
       P.TEST_GROUP,
       COUNT(*)                                                                            AS RATINGS,
       COUNT_IF(P.DELETE_IND = 'N' AND IFNULL(P.RATING_STATUS_CD, '') NOT IN ('V', 'E'))   AS LIVE_RATINGS,
       COUNT_IF(P.LIVE_LINKS > 0)                                                          AS ON_A_TRIP,
       SUM(P.LIVE_LINKS)                                                                   AS LINKS,
       SUM(P.REMOVED_LINKS)                                                                AS LINKS_REMOVED,
       SUM(IFF(P.LIVE_LINKS = 3, P.THEO, 0))                                               AS THEO_ON_TRIPS
FROM (
    SELECT * FROM MOMENT_1
    UNION ALL
    SELECT * FROM MOMENT_2
    UNION ALL
    SELECT * FROM MOMENT_3
    UNION ALL
    SELECT * FROM MOMENT_4
) P
GROUP BY 1, 2, 3
ORDER BY 1, 3;

-- A3b. ONLY IF A3 IS REFUSED: the same three groups as they stand now. This is P1 of the test file.
--      Expect: group 1   9 ratings, 3 live, 3 on a trip, 9 links, 3 removed, 162.36
--              group 2  11 ratings, 3 live, 3 on a trip, 9 links, 0 removed, 109.09
--              group 3   4 ratings, 4 live, 4 on a trip, 12 links, 3 removed, 395.00
WITH LINKS AS (
    SELECT D.TRANSACTION_TABLE_SK              AS SK,
           COUNT_IF(D.DELETE_IND = 'N')        AS LIVE_LINKS,
           COUNT_IF(D.DELETE_IND <> 'N')       AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
      AND D.TRANSACTION_TABLE_SK IN (SELECT SK FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
    GROUP BY 1
)
SELECT T.TEST_GROUP,
       COUNT(*)                                                            AS RATINGS,
       COUNT_IF(R.DELETE_IND = 'N' AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E'))   AS LIVE_NOW,
       COUNT_IF(T.LINKS_AT_START > 0)                                      AS ON_A_TRIP_AT_START,
       COUNT_IF(IFNULL(L.LIVE_LINKS, 0) > 0)                               AS ON_A_TRIP_NOW,
       SUM(T.LINKS_AT_START)                                               AS LINKS_AT_START,
       SUM(IFNULL(L.LIVE_LINKS, 0))                                        AS LINKS_NOW,
       SUM(IFNULL(L.REMOVED_LINKS, 0))                                     AS LINKS_REMOVED,
       SUM(IFF(IFNULL(L.LIVE_LINKS, 0) = 3, T.THEO, 0))                    AS THEO_ON_TRIPS
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT R
  ON R.RATINGS_FACT_SK = T.SK
 AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
LEFT JOIN LINKS L ON L.SK = T.SK
GROUP BY 1
ORDER BY 1;

-- A4. EVERY TEST RATING, as it stands now: its status, its links, and the trips that hold it. This is
--     P2 of the test file with three columns left out so it fits a page.
--     Expect 24 lines, the same as the text you sent me at 10:36:
--       every [A] N line     LIVE_LINKS 3, and ON_TRIPS names the guest's three trips
--                            (2912709338, 2912709271, 2912710013 for the ticket's guest)
--       every [V] Y line     LIVE_LINKS 0, no trips
--       the VOID IT line and the DELETE IT line    LIVE_LINKS 3, REMOVED_LINKS 3, REPLAY_COUNTER 3
--       the eight REPLAY IT lines                  REPLAY_COUNTER 2
WITH TRIPS AS (
    SELECT TRIP_MASTER_ID,
           TRIP_TYPE
    FROM DAAS_UAT.DAAS_CORE.TRIP_MASTER
    WHERE GUEST_UNIQUE_ID IN (SELECT GUEST FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
),
LINKS AS (
    SELECT D.TRANSACTION_TABLE_SK              AS SK,
           COUNT_IF(D.DELETE_IND = 'N')        AS LIVE_LINKS,
           COUNT_IF(D.DELETE_IND <> 'N')       AS REMOVED_LINKS,
           LISTAGG(DISTINCT IFF(D.DELETE_IND = 'N', M.TRIP_TYPE || ' ' || M.TRIP_MASTER_ID, NULL), ', ')
               WITHIN GROUP (ORDER BY IFF(D.DELETE_IND = 'N', M.TRIP_TYPE || ' ' || M.TRIP_MASTER_ID, NULL))
                                               AS ON_TRIPS,
           LISTAGG(DISTINCT IFF(D.DELETE_IND <> 'N', D.TRANSACTION_SUB_TYPE, NULL), ', ')
               WITHIN GROUP (ORDER BY IFF(D.DELETE_IND <> 'N', D.TRANSACTION_SUB_TYPE, NULL))
                                               AS REMOVED_AS
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL D
    LEFT JOIN TRIPS M ON M.TRIP_MASTER_ID = D.TRIP_MASTER_ID
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
      AND D.TRANSACTION_TABLE_SK IN (SELECT SK FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
    GROUP BY 1
)
SELECT T.TEST_GROUP,
       T.PROP,
       T.PLAY_DAY,
       T.START_AT,
       T.END_AT,
       T.SK,
       T.THEO,
       '[' || IFNULL(R.RATING_STATUS_CD, 'null') || '] ' || R.DELETE_IND   AS STATUS_AND_DELETED,
       T.RUN_2,
       IFNULL(L.LIVE_LINKS, 0)                                             AS LIVE_LINKS,
       IFNULL(L.REMOVED_LINKS, 0)                                          AS REMOVED_LINKS,
       L.REMOVED_AS,
       L.ON_TRIPS,
       R.REPLAY_COUNTER
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT R
  ON R.RATINGS_FACT_SK = T.SK
 AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
LEFT JOIN LINKS L ON L.SK = T.SK
ORDER BY T.TEST_GROUP, T.START_AT, T.END_AT, T.SK;


-- =====================================================================================================
-- PART C. The pilot replay in PROD on 11/26: six ratings of guest 14400356783 (reads PROD only).
--         Role: DAAS_TEAM, as on the night.
-- =====================================================================================================

-- C1. THE REPLAY ITSELF, from the replay procedure's own log.
--     Expect two lines:
--       2026-11-20 09:44:30   DAASS-10921   11 rows   the guest's whole 9/26: 3 ratings and 8 voids
--       2026-11-26 18:07:31   DAASI-3914     6 rows   the six live ratings by key, no voids
--     The first is the earlier replay that changed nothing. The second is ours.
SELECT CREATED_DTTM                                                AS REPLAYED_AT,
       TICKET_ID,
       TABLE_NAME,
       ROWS_UPDATED,
       LEFT(REGEXP_REPLACE(CONDITIONS, '\\s+', ' '), 300)        AS CONDITIONS_START
FROM DAAS_PROD.DAAS_COMMON.DATA_REPLAY_LOG
WHERE CREATED_DTTM >= '2026-11-01'
  AND CREATED_DTTM < '2026-11-28'
  AND TABLE_NAME ILIKE 'RATINGS_FACT'
  AND (TICKET_ID ILIKE '%10921%' OR TICKET_ID ILIKE '%3914%')
ORDER BY CREATED_DTTM;

-- C2. THE SIX RATINGS AND THEIR TRIPS, from the trips tables (TRIP_DETAIL and TRIP_MASTER).
--     Expect six lines, three for each day:
--       REPLAY_TICKET DAASI-3914 and REPLAYED_AT 2026-11-26 18:07 on all six
--       LIVE_LINKS 3, REMOVED_LINKS 0, LINKED_AT 2026-11-26 18:19:23 on all six
--       ON_TRIPS  ENTERPRISE 2912709338, MARKET 2912709271, PROPERTY 2912710013 on all six
--       DAY_THEO  162.36 on the 9/25 lines (9.48 + 120.49 + 32.39)
--                 109.09 on the 9/26 lines (6.25 + 45.96 + 56.88), the figure in the ticket
--     REPLAY_TICKET shows the last ten characters of UPDATED_BY, so no user name is on the screen.
WITH TRIPS AS (
    SELECT TRIP_MASTER_ID,
           TRIP_TYPE
    FROM DAAS_PROD.DAAS_CORE.TRIP_MASTER
    WHERE GUEST_UNIQUE_ID = 14400356783
),
LINKS AS (
    SELECT D.TRANSACTION_TABLE_SK                                  AS SK,
           COUNT_IF(D.DELETE_IND = 'N')                            AS LIVE_LINKS,
           COUNT_IF(D.DELETE_IND <> 'N')                           AS REMOVED_LINKS,
           MIN(IFF(D.DELETE_IND = 'N', D.CREATED_DTTM, NULL))      AS LINKED_AT,
           LISTAGG(DISTINCT IFF(D.DELETE_IND = 'N', M.TRIP_TYPE || ' ' || M.TRIP_MASTER_ID, NULL), ', ')
               WITHIN GROUP (ORDER BY IFF(D.DELETE_IND = 'N', M.TRIP_TYPE || ' ' || M.TRIP_MASTER_ID, NULL))
                                                                   AS ON_TRIPS
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    LEFT JOIN TRIPS M ON M.TRIP_MASTER_ID = D.TRIP_MASTER_ID
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.BUSINESS_START_DT BETWEEN '2026-09-25' AND '2026-09-26'
      AND D.TRANSACTION_TABLE_SK IN (9026303479, 9025804234, 9029760811, 9029497547, 9031274669, 9028051857)
    GROUP BY 1
)
SELECT R.BUSINESS_DT                                               AS PLAY_DAY,
       R.START_TM,
       R.END_TM,
       R.RATINGS_FACT_SK,
       R.THEO_WIN_AMT                                              AS THEO,
       SUM(R.THEO_WIN_AMT) OVER (PARTITION BY R.BUSINESS_DT)       AS DAY_THEO,
       R.REPLAY_COUNTER,
       RIGHT(R.UPDATED_BY, 10)                                     AS REPLAY_TICKET,
       R.UPDATED_DTTM                                              AS REPLAYED_AT,
       IFNULL(L.LIVE_LINKS, 0)                                     AS LIVE_LINKS,
       IFNULL(L.REMOVED_LINKS, 0)                                  AS REMOVED_LINKS,
       L.LINKED_AT,
       L.ON_TRIPS
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT R
LEFT JOIN LINKS L ON L.SK = R.RATINGS_FACT_SK
WHERE R.RATINGS_FACT_SK IN (9026303479, 9025804234, 9029760811, 9029497547, 9031274669, 9028051857)
  AND R.PROPERTY_CD = 'WCL'
  AND R.BUSINESS_DT BETWEEN '2026-09-25' AND '2026-09-26'
ORDER BY 1, 2, 4;

-- C3. THE VIEW THE TICKET IS ABOUT, for the guest's three days. This is 1b of the pilot file.
--     Expect nine lines, three for each day (enterprise, market and property trip):
--       2026-09-24   TABLE_THEO_WIN_AMT   0.00   GAMING_FLG N   the control day, unchanged
--       2026-09-25   TABLE_THEO_WIN_AMT 162.36   GAMING_FLG Y
--       2026-09-26   TABLE_THEO_WIN_AMT 109.09   GAMING_FLG Y   the ticket's check: $109 on 9/26
--     UPDATED_DTTM read 2026-11-26 20:10:25 when you sent it on 11/27. A later time is fine.
SELECT GUEST_ACTIVITY_DATE,
       TRIP_TYPE,
       PROPERTY_CD,
       MARKET_CD,
       TRIP_MASTER_ID,
       TABLE_THEO_WIN_AMT,
       TOTAL_THEO_WIN_AMT,
       GAMING_FLG,
       UPDATED_DTTM
FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DAILY_ACTIVITY_SUMMARY_VW
WHERE GUEST_UNIQUE_ID = 14400356783
  AND GUEST_ACTIVITY_DATE BETWEEN '2026-09-24' AND '2026-09-26'
ORDER BY GUEST_ACTIVITY_DATE, TRIP_TYPE;

-- C4a. OPTIONAL, AND ONLY UNTIL ABOUT 8 PM CENTRAL TONIGHT: the six ratings' links two minutes before
--      the replay call (11/26 18:05 Pacific), beside their links now. Time Travel.
--      Expect six lines: LINKS_BEFORE_THE_REPLAY 0 and LINKS_NOW 3 on every one.
--      Fallback if it is refused: the "1a results" in the text file you sent me at 8:00 PM on 11/26.
--      It shows the same six ratings with the trip columns empty.
WITH BEFORE_REPLAY AS (
    SELECT D.TRANSACTION_TABLE_SK                                  AS SK,
           COUNT_IF(D.DELETE_IND = 'N')                            AS LIVE_LINKS
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL AT(TIMESTAMP => '2026-11-26 18:05:00 -0800'::TIMESTAMP_LTZ) D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.BUSINESS_START_DT BETWEEN '2026-09-25' AND '2026-09-26'
      AND D.TRANSACTION_TABLE_SK IN (9026303479, 9025804234, 9029760811, 9029497547, 9031274669, 9028051857)
    GROUP BY 1
),
RIGHT_NOW AS (
    SELECT D.TRANSACTION_TABLE_SK                                  AS SK,
           COUNT_IF(D.DELETE_IND = 'N')                            AS LIVE_LINKS
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.BUSINESS_START_DT BETWEEN '2026-09-25' AND '2026-09-26'
      AND D.TRANSACTION_TABLE_SK IN (9026303479, 9025804234, 9029760811, 9029497547, 9031274669, 9028051857)
    GROUP BY 1
)
SELECT R.BUSINESS_DT                                               AS PLAY_DAY,
       R.RATINGS_FACT_SK,
       R.THEO_WIN_AMT                                              AS THEO,
       IFNULL(B.LIVE_LINKS, 0)                                     AS LINKS_BEFORE_THE_REPLAY,
       IFNULL(N.LIVE_LINKS, 0)                                     AS LINKS_NOW
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT R
LEFT JOIN BEFORE_REPLAY B ON B.SK = R.RATINGS_FACT_SK
LEFT JOIN RIGHT_NOW N ON N.SK = R.RATINGS_FACT_SK
WHERE R.RATINGS_FACT_SK IN (9026303479, 9025804234, 9029760811, 9029497547, 9031274669, 9028051857)
  AND R.PROPERTY_CD = 'WCL'
  AND R.BUSINESS_DT BETWEEN '2026-09-25' AND '2026-09-26'
ORDER BY 1, 2;

-- C4b. OPTIONAL, SAME CLOCK: the guest's WCL trip in the table behind the daily view, at the same
--      moment before the replay and now. Time Travel reads tables, so this asks the table the view is
--      built on. If the role may not read that table, skip it: C3 and the 11/26 text are enough.
--      Expect three lines:
--        2026-09-24   before   0.00   now   0.00
--        2026-09-25   before   0.00   now 162.36
--        2026-09-26   before   0.00   now 109.09
--      Fallback if it is refused: the "1b results" in the same 11/26 text file, which show 0.00 on
--      all three days.
WITH DAILY_BEFORE AS (
    SELECT S.GUEST_ACTIVITY_DATE,
           S.TABLE_THEO_WIN_AMT,
           S.GAMING_FLG
    FROM DAAS_PROD.DAAS_CORE.DAILY_ACTIVITY_SUMMARY AT(TIMESTAMP => '2026-11-26 18:05:00 -0800'::TIMESTAMP_LTZ) S
    WHERE S.GUEST_UNIQUE_ID = 14400356783
      AND S.TRIP_MASTER_ID = 2912710013
      AND S.GUEST_ACTIVITY_DATE BETWEEN '2026-09-24' AND '2026-09-26'
      AND S.DELETE_IND = 'N'
),
DAILY_NOW AS (
    SELECT S.GUEST_ACTIVITY_DATE,
           S.TABLE_THEO_WIN_AMT,
           S.GAMING_FLG
    FROM DAAS_PROD.DAAS_CORE.DAILY_ACTIVITY_SUMMARY S
    WHERE S.GUEST_UNIQUE_ID = 14400356783
      AND S.TRIP_MASTER_ID = 2912710013
      AND S.GUEST_ACTIVITY_DATE BETWEEN '2026-09-24' AND '2026-09-26'
      AND S.DELETE_IND = 'N'
)
SELECT N.GUEST_ACTIVITY_DATE,
       B.TABLE_THEO_WIN_AMT                                        AS TABLE_THEO_BEFORE_THE_REPLAY,
       N.TABLE_THEO_WIN_AMT                                        AS TABLE_THEO_NOW,
       B.GAMING_FLG                                                AS GAMING_FLG_BEFORE,
       N.GAMING_FLG                                                AS GAMING_FLG_NOW
FROM DAILY_NOW N
LEFT JOIN DAILY_BEFORE B
       ON B.GUEST_ACTIVITY_DATE = N.GUEST_ACTIVITY_DATE
ORDER BY 1;
