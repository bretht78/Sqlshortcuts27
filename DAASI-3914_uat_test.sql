-- =====================================================================================================
-- DAASI-3914  Missing WCL theo in DAILY_ACTIVITY_SUMMARY_VW            UAT test of the procedure change
-- DRAFT FOR REVIEW. Writes to UAT only. Nothing in this file reads or writes PROD.
--
-- What it tests: TRIP_RATING_DOMAIN_PIPELINE_PROC v1.6 as deployed in UAT, on real rows, through the
-- real procedure. No simulation. UAT has a task that runs just this one step of trips,
-- TRIP_RATING_DOMAIN_PIPELINE_ONDEMAND_TASK, and the DAAS_UAT_DEVELOPER role may run it (EXECUTE TASK)
-- and may update UAT's ratings table. Those two rights are all the test needs. The task is suspended and
-- stays suspended: EXECUTE TASK runs it once. Do not resume it. Its schedule is every minute.
--
-- The test rows, 24 ratings in three groups:
--   1  the ticket's guest on 9/25, from Hexlite: 3 ratings and their 6 voids
--   2  the ticket's guest on 9/26, from Hexlite: 3 ratings and their 8 voids
--   3  the control: one guest-day at a HETCMS property on 9/15 whose 4 ratings are already on trips.
--      The file picks it. No other source system should behave any differently, and this shows it.
-- (A void is a rating the property cancelled. Theo is the casino's expected win on a guest's play.)
--
-- Three runs. Each is one UPDATE, one EXECUTE TASK, a short wait, and the check queries of Part P.
--   Run 1  Send all 24 rows through together, voids included. In PROD the old code was given the same
--          9/26 rows on 11/20 and put none of them on a trip.
--          Proves: the six Hexlite ratings go on the guest's trips ($162.36 and $109.09), no void does,
--          and the control keeps exactly the links it had. This is the change at line 251 of the
--          procedure file.
--   Run 2  Void one linked Hexlite rating by hand, with the status and deleted mark the Hexlite load
--          gives a cancelled rating. Send the 9/26 voids through again on their own. Mark one control
--          rating deleted.
--          Proves: the voided rating comes off its trips (the change at line 385). The 9/26 ratings
--          stay exactly where they are (the change at line 335). The deleted control rating comes off
--          as it always has (the old rule, untouched).
--   Run 3  Put the two changed ratings back as they were.
--          Proves: both go back on their trips, and UAT is left tidy.
-- The run log (P3) is the proof that nothing else moved: it holds the procedure's own totals for each
-- run, and they should equal exactly what the 24 rows account for.
--
-- Run everything under DAAS_UAT_DEVELOPER, one statement at a time, in order. A run takes about two to
-- three minutes in UAT, so the whole test is roughly half an hour. If a statement is refused or a
-- result is not the one written beside it, stop there and send me what came back. Rows that have been
-- sent to trips and not yet run do no harm waiting.
--
-- What it leaves in UAT: the guest's six ratings on his trips, as PROD will have them after the replay;
-- six link rows marked VOIDED from run 2; UPDATED_BY = 'DAASI-3914 UAT TEST' on the 24 ratings; and the
-- small list table, which Part 5 drops. The daily summary view in UAT will not move: this test runs the
-- rating step only, and the view is filled by a later step of trips.
--
--   Part 0  checks before anything is written          Part 3  run 2
--   Part 1  the list of test rows                      Part 4  run 3
--   Part P  the four queries used again and again      Part 5  cleanup
--   Part 2  run 1
-- =====================================================================================================


-- =====================================================================================================
-- PART 0. Before anything is written (read-only)
-- =====================================================================================================

-- 0a. The role for the whole test.
USE ROLE DAAS_UAT_DEVELOPER;

-- 0b. Is the changed procedure the one in UAT? Two lines: what UAT holds now, and what the account's
--     history view holds, which can run two hours behind.
--       HAS_THE_3914_CHANGE must be true on the first line. If the first line shows no text, go by the
--       second, and if that one is still false, wait and run it again.
--       TEXT_LENGTH 31533 -> the file as I sent it. 40017 -> the same change on top of UAT's own copy,
--       with the DAASI-3356 block kept. Either is fine for this test. Send me the two lines.
SELECT 'UAT now'                                           AS WHERE_FROM,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)                        AS TEXT_LENGTH,
       MD5(PROCEDURE_DEFINITION)                           AS TEXT_MD5,
       CONTAINS(PROCEDURE_DEFINITION, 'void_self_only_sources')    AS HAS_THE_3914_CHANGE,
       CONTAINS(PROCEDURE_DEFINITION, 'my_sql_command_16_1')       AS HAS_THE_3356_BLOCK
FROM DAAS_UAT.INFORMATION_SCHEMA.PROCEDURES
WHERE PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
UNION ALL
SELECT 'history view, can lag',
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION),
       MD5(PROCEDURE_DEFINITION),
       CONTAINS(PROCEDURE_DEFINITION, 'void_self_only_sources'),
       CONTAINS(PROCEDURE_DEFINITION, 'my_sql_command_16_1')
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG = 'DAAS_UAT'
  AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
  AND DELETED IS NULL
ORDER BY 1;

-- 0c. Is anything already waiting for the rating step in UAT? Reading a stream with a SELECT does not
--     use it up. Expect no rows. Rows here would go through with ours and the counts in the run log
--     would not match, so if there are any, stop and send them to me.
--     If it is refused, run it under the role you used for this on Sunday, then switch back.
SELECT PROPERTY_CD,
       COUNT(*)                        AS ROWS_WAITING,
       MIN(UPDATED_DTTM)               AS OLDEST_CHANGE,
       MAX(UPDATED_DTTM)               AS NEWEST_CHANGE
FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT_STREAM
WHERE METADATA$ACTION = 'INSERT'
GROUP BY 1
ORDER BY 2 DESC
LIMIT 20;


-- =====================================================================================================
-- PART 1. The list of test rows (WRITES one small table in DAAS_UAT.DAAS_TEMP_WORK)
-- =====================================================================================================

-- 1a. Build the list ONCE, and not again after Part 2 has started. It holds the 24 ratings as they are
--     now, so run 3 can put back exactly what run 2 changes. The control is picked by rule: the first
--     guest, by account number, with exactly 4 ratings at one property on 9/15, all four from HETCMS,
--     live, each on three trips, at least one of them table play. RUN_2 marks what run 2 does: VOID IT
--     (the $32.39 rating of 9/25), REPLAY IT (the eight 9/26 voids) and DELETE IT (one control table
--     rating).
--     If CREATE TABLE is refused under this role, create it under DAAS_TEAM and add:
--     GRANT SELECT ON TABLE DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST TO ROLE DAAS_UAT_DEVELOPER;
CREATE OR REPLACE TABLE DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST AS
WITH LINKS AS (
    SELECT TRANSACTION_TABLE_SK                AS SK,
           COUNT_IF(DELETE_IND = 'N')          AS LIVE_LINKS,
           COUNT_IF(DELETE_IND <> 'N')         AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND BUSINESS_START_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
    GROUP BY 1
),
CONTROL_DAY AS (
    SELECT R.GUEST_UNIQUE_ID,
           R.PROPERTY_CD
    FROM DAAS_UAT.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
    LEFT JOIN LINKS L ON L.SK = R.RATINGS_FACT_SK
    WHERE R.BUSINESS_DT = '2026-09-15'
      AND R.GUEST_UNIQUE_ID <> 0
    GROUP BY 1, 2
    HAVING COUNT(DISTINCT R.RATINGS_FACT_SK) = 4
       AND COUNT(DISTINCT IFF(R.SOURCE_SYSTEM_NM = 'HETCMS'
                              AND R.DELETE_IND = 'N'
                              AND R.RATING_STATUS_CD = 'A'
                              AND IFNULL(L.LIVE_LINKS, 0) = 3
                              AND IFNULL(L.REMOVED_LINKS, 0) = 0, R.RATINGS_FACT_SK, NULL)) = 4
       AND COUNT_IF(R.GAME_TYPE_CD = 'P') >= 1
    QUALIFY ROW_NUMBER() OVER (ORDER BY R.GUEST_UNIQUE_ID, R.PROPERTY_CD) = 1
),
PICKED AS (
    SELECT DISTINCT
           IFF(R.BUSINESS_DT = '2026-09-25', '1 ticket guest 9/25 (Hexlite)',
                                             '2 ticket guest 9/26 (Hexlite)')      AS TEST_GROUP,
           R.RATINGS_FACT_SK,
           R.GUEST_UNIQUE_ID,
           R.PROPERTY_CD,
           R.BUSINESS_DT,
           R.SOURCE_SYSTEM_NM,
           R.GAME_TYPE_CD,
           R.START_TM,
           R.END_TM,
           R.THEO_WIN_AMT,
           R.RATING_STATUS_CD,
           R.DELETE_IND
    FROM DAAS_UAT.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
    WHERE R.PROPERTY_CD = 'WCL'
      AND R.GUEST_UNIQUE_ID = 14400356783
      AND R.BUSINESS_DT IN ('2026-09-25', '2026-09-26')
    UNION ALL
    SELECT DISTINCT
           '3 control guest-day (HETCMS)',
           R.RATINGS_FACT_SK,
           R.GUEST_UNIQUE_ID,
           R.PROPERTY_CD,
           R.BUSINESS_DT,
           R.SOURCE_SYSTEM_NM,
           R.GAME_TYPE_CD,
           R.START_TM,
           R.END_TM,
           R.THEO_WIN_AMT,
           R.RATING_STATUS_CD,
           R.DELETE_IND
    FROM DAAS_UAT.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
    JOIN CONTROL_DAY C
      ON C.GUEST_UNIQUE_ID = R.GUEST_UNIQUE_ID
     AND C.PROPERTY_CD = R.PROPERTY_CD
    WHERE R.BUSINESS_DT = '2026-09-15'
)
SELECT P.TEST_GROUP,
       P.RATINGS_FACT_SK                           AS SK,
       P.GUEST_UNIQUE_ID                           AS GUEST,
       P.PROPERTY_CD                               AS PROP,
       P.BUSINESS_DT                               AS PLAY_DAY,
       P.SOURCE_SYSTEM_NM                          AS SOURCE_SYSTEM,
       P.GAME_TYPE_CD                              AS GAME_TYPE,
       P.START_TM                                  AS START_AT,
       P.END_TM                                    AS END_AT,
       P.THEO_WIN_AMT                              AS THEO,
       P.RATING_STATUS_CD                          AS STATUS_AT_START,
       P.DELETE_IND                                AS DELETED_AT_START,
       IFNULL(L.LIVE_LINKS, 0)                     AS LINKS_AT_START,
       IFNULL(L.REMOVED_LINKS, 0)                  AS REMOVED_AT_START,
       CASE WHEN P.RATINGS_FACT_SK = 9029760811 THEN 'VOID IT'
            WHEN P.TEST_GROUP LIKE '2%' AND P.RATING_STATUS_CD = 'V' THEN 'REPLAY IT'
            WHEN P.TEST_GROUP LIKE '3%'
                 AND P.RATINGS_FACT_SK = MIN(IFF(P.TEST_GROUP LIKE '3%' AND P.GAME_TYPE_CD = 'P',
                                                 P.RATINGS_FACT_SK, NULL)) OVER () THEN 'DELETE IT'
       END                                         AS RUN_2,
       CURRENT_TIMESTAMP()::TIMESTAMP_NTZ          AS BUILT_AT
FROM PICKED P
LEFT JOIN LINKS L ON L.SK = P.RATINGS_FACT_SK;


-- =====================================================================================================
-- PART P. Four queries used again and again (read-only)
-- =====================================================================================================

-- P1. THE PICTURE. One line per group. Run it now, before any run, and send me the result.
--       Now:  group 1   9 ratings, 3 live, 0 on a trip, 0 links
--             group 2  11 ratings, 3 live, 0 on a trip, 0 links
--             group 3   4 ratings, 4 live, 4 on a trip, 12 links, THEO_ON_TRIPS = the day's theo
--     A group with other counts, or no group 3 -> stop and send it to me.
--     THEO_ON_TRIPS adds up the ratings that are on all three of the guest's trips: property, market
--     and enterprise.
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

-- P2. THE DETAIL. One line per rating, in time order: what it is now, what run 2 does with it, its
--     links, and which trips hold it. Run it now and after each run. It is the evidence behind P1.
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
       '[' || T.GAME_TYPE || ']'                                           AS GAME_TYPE,
       T.THEO,
       '[' || T.STATUS_AT_START || '] ' || T.DELETED_AT_START              AS AT_START,
       '[' || IFNULL(R.RATING_STATUS_CD, 'null') || '] ' || R.DELETE_IND   AS NOW,
       T.RUN_2,
       IFNULL(L.LIVE_LINKS, 0)                                             AS LIVE_LINKS,
       IFNULL(L.REMOVED_LINKS, 0)                                          AS REMOVED_LINKS,
       L.REMOVED_AS,
       L.ON_TRIPS,
       R.REPLAY_COUNTER,
       R.UPDATED_BY
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT R
  ON R.RATINGS_FACT_SK = T.SK
 AND R.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
LEFT JOIN LINKS L ON L.SK = T.SK
ORDER BY T.TEST_GROUP, T.START_AT, T.END_AT, T.SK;

-- P3. THE RUN LOG. The last four times the rating step ran in UAT, newest first, with what each run
--     did in total: rows it read, links it added, links it changed, trips it added and changed. These
--     are the procedure's own counts, for everything in the run and not only our rows. When they equal
--     what our 24 rows account for, nothing else was touched. Run it now and note the top BATCH_ID.
SELECT B.BATCH_ID,
       B.BATCH_STATUS,
       B.BATCH_START_DATE,
       B.UPDATED_DTTM,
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
GROUP BY 1, 2, 3, 4
ORDER BY B.BATCH_ID DESC
LIMIT 4;

-- P4. THE TASK. The on-demand task's own record of its last runs: SCHEDULED or EXECUTING while a run is
--     under way, SUCCEEDED when it is over, FAILED with a message if it broke. If this returns nothing,
--     the role cannot see the task's history: go by P3 alone.
SELECT NAME,
       STATE,
       SCHEDULED_TIME,
       COMPLETED_TIME,
       ERROR_MESSAGE
FROM TABLE(DAAS_UAT.INFORMATION_SCHEMA.TASK_HISTORY(
         TASK_NAME => 'TRIP_RATING_DOMAIN_PIPELINE_ONDEMAND_TASK',
         SCHEDULED_TIME_RANGE_START => DATEADD(hour, -6, CURRENT_TIMESTAMP())))
ORDER BY SCHEDULED_TIME DESC
LIMIT 5;


-- =====================================================================================================
-- PART 2. Run 1: all 24 rows together, voids included (WRITES TO UAT)
-- =====================================================================================================

-- 2a. Put the 24 rows in front of the rating step. This is a replay: it adds 1 to each row's replay
--     counter and changes nothing else about the rating. Expect 24 rows updated.
UPDATE DAAS_UAT.DAAS_CORE.RATINGS_FACT
SET REPLAY_COUNTER = COALESCE(REPLAY_COUNTER, 0) + 1,
    UPDATED_DTTM   = CURRENT_TIMESTAMP(),
    UPDATED_BY     = 'DAASI-3914 UAT TEST'
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
WHERE RATINGS_FACT_SK = T.SK
  AND BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26');

-- 2b. Run the rating step once. It answers at once and the run carries on in the background.
EXECUTE TASK DAAS_UAT.DAAS_COMMON.TRIP_RATING_DOMAIN_PIPELINE_ONDEMAND_TASK;

-- 2c. Wait two to three minutes. Run P4 until the top line says SUCCEEDED, then run P3.
--       Expect a new batch on P3's top line with SUCCESS and:
--       ROWS_READ 24, LINKS_ADDED 18, LINKS_CHANGED 12, TRIPS_ADDED 0, TRIPS_CHANGED 0.
--       18 = the six Hexlite ratings on three trips each. 12 = the control's twelve links, which the
--       step stamps with the run and leaves in place.

-- 2d. Run P1 and P2 again and send me both.
--       P1:  group 1   3 on a trip, 9 links, 0 removed, THEO_ON_TRIPS 162.36
--            group 2   3 on a trip, 9 links, 0 removed, THEO_ON_TRIPS 109.09
--            group 3   exactly as before the run: 4 on a trip, 12 links, 0 removed
--       P2:  every [A] rating has 3 live links and ON_TRIPS names his three trips (2912710013 property,
--            2912709271 market, 2912709338 enterprise for the ticket's guest). Every [V] row has none.


-- =====================================================================================================
-- PART 3. Run 2: a void, the 9/26 voids on their own, and a deleted control rating (WRITES TO UAT)
-- =====================================================================================================

-- 3a. Three things in one statement, as RUN_2 marks them in the list. Expect 10 rows updated.
--       VOID IT    the $32.39 rating of 9/25 becomes status V and deleted, as when the property cancels
--                  a rating that is already on a trip and sends nothing in its place
--       REPLAY IT  the eight voids of 9/26 are sent through again, without the three ratings
--       DELETE IT  one control rating is marked deleted the HETCMS way: status stays A
UPDATE DAAS_UAT.DAAS_CORE.RATINGS_FACT
SET RATING_STATUS_CD = IFF(T.RUN_2 = 'VOID IT', 'V', RATING_STATUS_CD),
    DELETE_IND       = IFF(T.RUN_2 IN ('VOID IT', 'DELETE IT'), 'Y', DELETE_IND),
    REPLAY_COUNTER   = COALESCE(REPLAY_COUNTER, 0) + 1,
    UPDATED_DTTM     = CURRENT_TIMESTAMP(),
    UPDATED_BY       = 'DAASI-3914 UAT TEST'
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
WHERE RATINGS_FACT_SK = T.SK
  AND BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
  AND T.RUN_2 IS NOT NULL;

-- 3b. Run the rating step once.
EXECUTE TASK DAAS_UAT.DAAS_COMMON.TRIP_RATING_DOMAIN_PIPELINE_ONDEMAND_TASK;

-- 3c. Wait, run P4 until it says SUCCEEDED, then P3.
--       Expect: ROWS_READ 10, LINKS_ADDED 0, LINKS_CHANGED 6, TRIPS_ADDED 0, TRIPS_CHANGED 0.
--       6 = the three links of the voided rating and the three of the deleted one, marked removed.

-- 3d. Run P1 and P2 again and send me both.
--       P1:  group 1   2 live, 2 on a trip, 6 links, 3 removed, THEO_ON_TRIPS 129.97
--            group 2   exactly as after run 1: 3 on a trip, 9 links, 0 removed, 109.09
--            group 3   3 live, 3 on a trip, 9 links, 3 removed
--       P2:  the two changed ratings show 0 live links, 3 removed, REMOVED_AS VOIDED. No other line
--            differs from run 1 except the replay counter.
--     Why group 2 matters: the old code took a linked rating off its trip whenever a void with the same
--     times arrived in a later run, then put it back. LINKS_REMOVED would be 9 there. It should be 0.


-- =====================================================================================================
-- PART 4. Run 3: put the two ratings back (WRITES TO UAT)
-- =====================================================================================================

-- 4a. Give the voided rating and the deleted rating the status and deleted mark they had when the list
--     was built. Expect 2 rows updated.
UPDATE DAAS_UAT.DAAS_CORE.RATINGS_FACT
SET RATING_STATUS_CD = T.STATUS_AT_START,
    DELETE_IND       = T.DELETED_AT_START,
    REPLAY_COUNTER   = COALESCE(REPLAY_COUNTER, 0) + 1,
    UPDATED_DTTM     = CURRENT_TIMESTAMP(),
    UPDATED_BY       = 'DAASI-3914 UAT TEST'
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
WHERE RATINGS_FACT_SK = T.SK
  AND BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')
  AND T.RUN_2 IN ('VOID IT', 'DELETE IT');

-- 4b. Run the rating step once.
EXECUTE TASK DAAS_UAT.DAAS_COMMON.TRIP_RATING_DOMAIN_PIPELINE_ONDEMAND_TASK;

-- 4c. Wait, run P4 until it says SUCCEEDED, then P3.
--       Expect: ROWS_READ 2, LINKS_ADDED 6, LINKS_CHANGED 0, TRIPS_ADDED 0, TRIPS_CHANGED 0.

-- 4d. Run P1 and P2 a last time and send me both, with P3.
--       P1:  group 1   3 live, 3 on a trip, 9 links, 3 removed, THEO_ON_TRIPS 162.36
--            group 2   3 on a trip, 9 links, 0 removed, 109.09
--            group 3   4 live, 4 on a trip, 12 links, 3 removed, THEO_ON_TRIPS as at the start


-- =====================================================================================================
-- PART 5. Cleanup, once the results are sent and nobody needs the list
-- =====================================================================================================
-- DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST;
