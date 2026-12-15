-- =====================================================================================================
-- DAASI-3914  After the PROD deployment of 12/14: did the new procedure work as expected?
-- Three checks. Every statement only reads. Run them in order, BEFORE the catch-up.
--
--   V1  the code     PROD holds the same procedure code that was tested in UAT
--   V2  the runs     every run of the rating step since the deployment ended in SUCCESS
--   V3  the result   on the Hexlite loads that came after the deployment, the live ratings are on trips
--                    and the voided ones are off them, while the loads before it still show the defect
--
-- All three read Snowflake's history view of procedures, which can run a couple of hours behind. If it
-- has not caught up with the deployment, V1 shows the old date for PROD, and V2 and V3 say so in their
-- second column. Run them again later. R0 of the replay-procedure file is the check that never lags.
--
-- (Theo is the casino's expected win on a guest's play. A void is a rating the property cancelled.
--  A link is the row that ties a rating to a trip. The rating step is the part of the hourly trips run
--  that this procedure carries out. Snowflake's clock here is Pacific: Central minus 2 hours.)
-- =====================================================================================================


-- V1. THE CODE. PROD and UAT side by side, from the history view of procedures.
--       Expect two lines, both with HAS_THE_FIX = TRUE:
--         DAAS_PROD   LAST_ALTERED = the time of the 12/14 deployment
--         DAAS_UAT    LAST_ALTERED 2026-12-03 08:02:01.588 -0800, unless UAT was deployed again since
--       and the same CODE_FINGERPRINT on both lines:  2574b07d543804fc1a3c04d80369637d
--       CODE_FINGERPRINT is taken from the end of the header comment down, so the name and date you
--       put in the header do not count. The value above is that of the file I sent on 12/2.
--       The same fingerprint on both lines = PROD runs, character for character, the code UAT tested.
--       If the two lines match each other but not the value above, send me the result: it still
--       says PROD and UAT hold the same code.
--       TEXT_LENGTH counts the header too: about 31,532, which is 31,524 for the file as I sent it
--       plus your header edit. It is the same on both lines if the same file went to both.
--       If PROD still shows 2024-01-10 and FALSE, the history view is behind: run it again later.
SELECT PROCEDURE_CATALOG                                                               AS ENVIRONMENT,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)                                                    AS TEXT_LENGTH,
       MD5(SUBSTR(PROCEDURE_DEFINITION, POSITION('*/' IN PROCEDURE_DEFINITION)))       AS CODE_FINGERPRINT,
       CONTAINS(PROCEDURE_DEFINITION, 'void_self_only_sources')                        AS HAS_THE_FIX
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG IN ('DAAS_PROD', 'DAAS_UAT')
  AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
  AND DELETED IS NULL
ORDER BY 1;


-- V2. THE RUN LOG. Each run of the rating step since midnight Pacific on 12/14, oldest first, with the
--     procedure's own counts: rows it read, links it added and changed, trips it added and changed.
--     RAN_ON says which code the run used. It compares the start of the run with the moment the fix
--     first appeared in PROD.
--       Expect one line per hourly run, every one SUCCESS, and the NEW code lines of the same order of
--       size as the old code lines.
--       Hexlite loads land at about 2:04 and 8:04, AM and PM Pacific, and the run that starts right
--       after one carries WCL's ratings. The first run that put the fix to work on WCL is the first
--       NEW code line that started after a load. It must read SUCCESS before V3 means anything.
--       No NEW code line that started after a load: check that the trips root task was started
--       again after the deployment, if it was suspended for it.
--     For the other steps of the trips run, Part 0 of the replay file is still the check.
WITH FIX AS (
    /* the moment the fix first appeared in PROD, on the Pacific clock */
    SELECT CONVERT_TIMEZONE('America/Los_Angeles', MIN(CREATED))::TIMESTAMP_NTZ         AS LIVE_SINCE
    FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
    WHERE PROCEDURE_CATALOG = 'DAAS_PROD'
      AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
      AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
      AND CONTAINS(PROCEDURE_DEFINITION, 'void_self_only_sources')
)
SELECT B.BATCH_START_DATE                                                              AS STARTED_PACIFIC,
       CASE WHEN F.LIVE_SINCE IS NULL            THEN 'history view is behind'
            WHEN B.BATCH_START_DATE >= F.LIVE_SINCE THEN 'NEW code'
            ELSE 'old code'
       END                                                                             AS RAN_ON,
       B.BATCH_STATUS,
       ROUND(DATEDIFF(second, B.BATCH_START_DATE, B.UPDATED_DTTM) / 60, 1)             AS MINUTES,
       MAX(IFF(M.BATCH_METRIC_CD = 'Source_Rec_Count',    M.BATCH_METRIC_VALUE, NULL)) AS ROWS_READ,
       MAX(IFF(M.BATCH_METRIC_CD = 'Detail_Insert_Count', M.BATCH_METRIC_VALUE, NULL)) AS LINKS_ADDED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Detail_Update_Count', M.BATCH_METRIC_VALUE, NULL)) AS LINKS_CHANGED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Master_Insert_Count', M.BATCH_METRIC_VALUE, NULL)) AS TRIPS_ADDED,
       MAX(IFF(M.BATCH_METRIC_CD = 'Master_Update_Count', M.BATCH_METRIC_VALUE, NULL)) AS TRIPS_CHANGED
FROM DAAS_PROD.DAAS_COMMON.BATCH_S02 B
JOIN DAAS_PROD.DAAS_COMMON.JOB J
  ON J.JOB_ID = B.JOB_ID
LEFT JOIN DAAS_PROD.DAAS_COMMON.BATCH_METRICS_S02 M
       ON M.BATCH_ID = B.BATCH_ID
CROSS JOIN FIX F
WHERE J.JOB_NAME = 'TRIP_RATING_DOMAIN_PIPELINE'
  AND B.BATCH_START_DATE >= '2026-12-14'
GROUP BY B.BATCH_ID, 1, 2, 3, 4
ORDER BY B.BATCH_ID;


-- V3. THE FIX AT WORK. WCL's ratings by the hour they arrived, from 12/13 on, as they stand now.
--     A live rating is counted in the hour it was loaded, a voided rating in the hour it was voided.
--     HANDLED_BY compares that hour with the moment the fix first appeared in PROD.
--       LIVE_RATINGS             live ratings that trips should hold
--       LIVE_ON_A_TRIP           of those, the ones with a live link
--       LIVE_ON_NO_TRIP          of those, the ones with none. Under the old code: the ratings it set aside
--       THEO_ON_NO_TRIP          the theo of the ratings in LIVE_ON_NO_TRIP
--       VOIDED_STILL_ON_A_TRIP   voided ratings that still have a live link. The old code left them on
--       VOIDED_TAKEN_OFF         voided ratings with no live link, whose links the rating step removed
--                                and marked VOIDED
--     Expect:
--       old code lines   LIVE_ON_NO_TRIP, THEO_ON_NO_TRIP and VOIDED_STILL_ON_A_TRIP above 0. That is
--                        the defect, and those ratings are what the catch-up is for.
--                        VOIDED_TAKEN_OFF should be 0 or small. These lines are not judged on it.
--       NEW code lines   LIVE_ON_A_TRIP equal to LIVE_RATINGS, LIVE_ON_NO_TRIP 0, THEO_ON_NO_TRIP 0,
--                        VOIDED_STILL_ON_A_TRIP 0, and VOIDED_TAKEN_OFF above 0 (it is 0 only if that
--                        load voided nothing that was on a trip).
--     A NEW code line where LIVE_ON_NO_TRIP equals LIVE_RATINGS: the trips run has not handled that
--     load yet. Look at V2 and run this again once that run reads SUCCESS.
--     A NEW code line with a handful left in LIVE_ON_NO_TRIP or VOIDED_STILL_ON_A_TRIP: send it to me.
--     Take this screenshot before the catch-up. The catch-up stamps the voided ratings it sends through,
--     which moves them out of the hour they were voided in.
WITH FIX AS (
    /* the moment the fix first appeared in PROD, on the Pacific clock */
    SELECT CONVERT_TIMEZONE('America/Los_Angeles', MIN(CREATED))::TIMESTAMP_NTZ         AS LIVE_SINCE
    FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
    WHERE PROCEDURE_CATALOG = 'DAAS_PROD'
      AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
      AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
      AND CONTAINS(PROCEDURE_DEFINITION, 'void_self_only_sources')
),
LINKS AS (
    /* each rating's links: the live ones, and the ones the rating step removed for a void */
    SELECT TRANSACTION_TABLE_SK                                                        AS SK,
           COUNT_IF(DELETE_IND = 'N')                                                  AS LIVE_LINKS,
           COUNT_IF(DELETE_IND <> 'N' AND TRANSACTION_SUB_TYPE = 'VOIDED')             AS LINKS_REMOVED_AS_VOIDED
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND CREATED_DTTM >= '2026-11-11'
    GROUP BY 1
),
RATED AS (
    /* one line per WCL rating: live or voided, when it arrived, its theo, its links */
    SELECT R.RATINGS_FACT_SK,
           MAX(IFF(R.RATING_STATUS_CD = 'V', 'voided', 'live'))                        AS STATE,
           MAX(IFF(R.RATING_STATUS_CD = 'V', R.UPDATED_DTTM, R.CREATED_DTTM))          AS ARRIVED_AT,
           MAX(R.THEO_WIN_AMT)                                                         AS THEO,
           MAX(IFNULL(L.LIVE_LINKS, 0))                                                AS LIVE_LINKS,
           MAX(IFNULL(L.LINKS_REMOVED_AS_VOIDED, 0))                                   AS LINKS_REMOVED_AS_VOIDED
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
    LEFT JOIN LINKS L
           ON L.SK = R.RATINGS_FACT_SK
    WHERE R.PROPERTY_CD = 'WCL'
      AND R.CREATED_DTTM >= '2026-11-11'
      AND R.BUSINESS_DT >= '2026-02-25'
      AND IFF(R.RATING_STATUS_CD = 'V', R.UPDATED_DTTM, R.CREATED_DTTM) >= '2026-12-13'
      AND (
            /* a live rating that trips should hold: the same test as group 1 of U0 */
            (     R.DELETE_IND = 'N'
              AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E')
              AND R.GUEST_UNIQUE_ID <> 0
              AND IFNULL(R.GAME_CD, '') <> '95'
              AND CONTAINS('S,O,P', R.GAME_TYPE_CD) )
            OR
            /* a voided rating */
            R.RATING_STATUS_CD = 'V'
          )
    GROUP BY 1
)
SELECT DATE_TRUNC('HOUR', A.ARRIVED_AT)                                                AS ARRIVED_HOUR_PACIFIC,
       CASE WHEN F.LIVE_SINCE IS NULL          THEN 'history view is behind'
            WHEN A.ARRIVED_AT >= F.LIVE_SINCE  THEN 'NEW code'
            ELSE 'old code'
       END                                                                             AS HANDLED_BY,
       COUNT_IF(A.STATE = 'live')                                                      AS LIVE_RATINGS,
       COUNT_IF(A.STATE = 'live' AND A.LIVE_LINKS > 0)                                 AS LIVE_ON_A_TRIP,
       COUNT_IF(A.STATE = 'live' AND A.LIVE_LINKS = 0)                                 AS LIVE_ON_NO_TRIP,
       ROUND(SUM(IFF(A.STATE = 'live' AND A.LIVE_LINKS = 0, A.THEO, 0)))               AS THEO_ON_NO_TRIP,
       COUNT_IF(A.STATE = 'voided' AND A.LIVE_LINKS > 0)                               AS VOIDED_STILL_ON_A_TRIP,
       COUNT_IF(A.STATE = 'voided' AND A.LIVE_LINKS = 0
                AND A.LINKS_REMOVED_AS_VOIDED > 0)                                     AS VOIDED_TAKEN_OFF
FROM RATED A
CROSS JOIN FIX F
GROUP BY 1, 2
ORDER BY 1, 2;
