-- =====================================================================================================
-- DAASI-3914  WCL catch-up through DATA_REPLAY_PROC                                 worksheet file
-- DRAFT FOR REVIEW. Nothing in this file has been run.
--
-- The same catch-up as U1 of the catch-up file, made through the replay procedure, the way the pilot
-- and the main batch went. Use ONE route: this file, or U1, or the GitHub file. Never two of them.
--
-- Why a list table. The procedure runs under its owner, not under you. So the ratings to touch go in
-- a small table that its owner is allowed to read, as DAASI_3914_REPLAY did for the main batch.
-- This one is DAASI_3914_CATCHUP, in DAAS_TEMP_WORK.
--
-- When. After the deployment, and after the first trips run on the new code shows
-- TRIP_RATING_DOMAIN_PIPELINE = SUCCESS (Part 0 of the replay file). While trips is idle, and best not
-- in the hour after a Hexlite load (they land at about 4:04 and 10:04, AM and PM Central).
-- Run R0 to R5 in one sitting, in this order. R0 to R4 change no ratings.
-- (A void is a rating the property cancelled. Theo is the casino's expected win on a guest's play.)
-- =====================================================================================================

-- R0. Is the new code live in PROD? Reads only. Run it first, for this route and for the GitHub route.
--       Expected: HAS_THE_FIX = TRUE, and a DDL_LENGTH other than 30,023 (the length of the old code).
--       FALSE: stop. The catch-up must not run on the old code.
SELECT CONTAINS(D, 'void_self_only_sources')                       AS HAS_THE_FIX,
       LENGTH(D)                                                   AS DDL_LENGTH
FROM (SELECT GET_DDL('PROCEDURE',
                     'DAAS_PROD.DAAS_COMMON.TRIP_RATING_DOMAIN_PIPELINE_PROC(FLOAT, VARCHAR, VARCHAR, VARCHAR, VARCHAR)') AS D);

-- R1. The list: every WCL rating that is in the wrong place right now. The selection is U0's, word for
--     word. It writes one small table in DAAS_TEMP_WORK and can be run again: it starts over each time.
--       GROUP_NBR 1 = live, on no trip: goes on.     GROUP_NBR 2 = voided, still on a trip: comes off.
CREATE OR REPLACE TABLE DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_CATCHUP AS
SELECT R.RATINGS_FACT_SK,
       MAX(IFF(R.RATING_STATUS_CD = 'V', 2, 1))                    AS GROUP_NBR,
       MAX(R.GUEST_UNIQUE_ID)                                      AS GUEST_UNIQUE_ID,
       MAX(R.BUSINESS_DT)                                          AS BUSINESS_DT,
       MAX(R.THEO_WIN_AMT)                                         AS THEO_WIN_AMT,
       CURRENT_TIMESTAMP()                                         AS LISTED_AT
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
LEFT JOIN (
    SELECT DISTINCT TRANSACTION_TABLE_SK AS SK
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND DELETE_IND = 'N'
      AND CREATED_DTTM >= '2026-11-11'
) L
       ON L.SK = R.RATINGS_FACT_SK
WHERE R.PROPERTY_CD = 'WCL'
  AND R.CREATED_DTTM >= '2026-11-11'
  AND R.BUSINESS_DT >= '2026-02-25'
  AND (
        /* group 1: a live rating that trips should hold, on no trip */
        (     R.DELETE_IND = 'N'
          AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E')
          AND R.GUEST_UNIQUE_ID <> 0
          AND IFNULL(R.GAME_CD, '') <> '95'
          AND CONTAINS('S,O,P', R.GAME_TYPE_CD)
          AND L.SK IS NULL )
        OR
        /* group 2: a voided rating that is still on a trip */
        (     R.RATING_STATUS_CD = 'V'
          AND L.SK IS NOT NULL )
      )
GROUP BY R.RATINGS_FACT_SK;

-- R2. Lets the replay procedure's owner read the list (the same grant as step 2b of the replay file).
--     Run it after every R1: R1 makes a new table, and a new table has no grants.
GRANT SELECT ON TABLE DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_CATCHUP TO ROLE DEVOPS_SERVICE_PROD;

-- R3. The list by group. LIST_TOTAL is the number R4 and R5 must return.
--       On the morning of 12/14, U0 showed 12,677 and 3,738 (16,415). Expect figures near those, not the
--       same: the loads since then add a few to each group.
SELECT IFF(GROUP_NBR = 2,
           '2 voided, still on a trip: comes off',
           '1 live, on no trip: goes on')                          AS WHAT,
       COUNT(*)                                                    AS RATINGS,
       COUNT(DISTINCT GUEST_UNIQUE_ID)                             AS GUESTS,
       ROUND(SUM(THEO_WIN_AMT))                                    AS THEO,
       MIN(BUSINESS_DT)                                            AS FIRST_PLAY_DAY,
       MAX(BUSINESS_DT)                                            AS LAST_PLAY_DAY,
       SUM(COUNT(*)) OVER ()                                       AS LIST_TOTAL
FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_CATCHUP
GROUP BY 1
ORDER BY 1;

-- R4. Dry run. With -1 the limit can never be met, so the procedure counts the rows its condition
--     matches and stops before its UPDATE.
--       Expected answer: Updated Records: <n> Exceeds Threshold: -1      with <n> = LIST_TOTAL of R3.
--       If <n> is only the group 1 figure: stop and send it to me. The voided rows were not counted.
--       An answer that starts with ERROR and names the list table: run R2, then repeat R4.
--     The condition has no DELETE_IND test, unlike the main batch. Group 2 is voided ratings, and a
--     voided rating is marked deleted, so that test would leave group 2 out.
CALL DAAS_PROD.DAAS_COMMON.DATA_REPLAY_PROC(
    'DAAS_CORE',
    'RATINGS_FACT',
    'RATINGS_FACT_SK IN (SELECT C.RATINGS_FACT_SK FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_CATCHUP C)',
    'DAASI-3914',
    -1
);

-- R5. The catch-up. WRITES TO PROD. The limit of 60,000 is a guard: if the condition matched more,
--     nothing would be updated. Both groups go in this one call, so they reach the same trips run.
--       Expected answer: Records Updated: <n>, the same <n> as R4.
--       An answer that starts with ERROR means nothing was updated.
CALL DAAS_PROD.DAAS_COMMON.DATA_REPLAY_PROC(
    'DAAS_CORE',
    'RATINGS_FACT',
    'RATINGS_FACT_SK IN (SELECT C.RATINGS_FACT_SK FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_CATCHUP C)',
    'DAASI-3914',
    60000
);


-- =====================================================================================================
-- AFTER, whichever route was used (this file, U1, or the GitHub file). Reads only.
-- =====================================================================================================

-- A1. The WCL ratings stamped for this ticket since 12/14, by route and group. Run it right after the
--     catch-up. For the GitHub route: right after the workflow run ends.
--       Expected: the two figures of R3, or of U0 run just before the catch-up.
--       GitHub route and no line here: the statement wrote nothing. Use this file instead.
SELECT IFF(R.UPDATED_BY = 'GITHUB_DAASI-3914', 'GitHub file', 'replay procedure or U1')  AS ROUTE,
       IFF(R.RATING_STATUS_CD = 'V',
           '2 voided: comes off',
           '1 live: goes on')                                      AS WHAT,
       COUNT(DISTINCT R.RATINGS_FACT_SK)                           AS RATINGS_STAMPED,
       MIN(R.UPDATED_DTTM)                                         AS FIRST_STAMP,
       MAX(R.UPDATED_DTTM)                                         AS LAST_STAMP
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
WHERE R.PROPERTY_CD = 'WCL'
  AND RIGHT(R.UPDATED_BY, 10) = 'DAASI-3914'
  AND R.UPDATED_DTTM >= '2026-12-14'
GROUP BY 1, 2
ORDER BY 1, 2;

-- Then, once Part 0 of the replay file shows the next trips run has finished:
--   - U0 from the catch-up file: both lines gone, or down to a handful of ratings loaded or voided in
--     between. A group 1 line whose NEWEST_LOADED is later than the catch-up is a new load waiting for
--     its first trips run, not a leftover.
--   - 1a from the replay file: TABLE_THEO_MISSING near 0 for every month, apart from about 20,000 in
--     February (batch 9, the test play from before go-live) and what the current day has not caught
--     up with yet.
-- Keep DAASI_3914_CATCHUP with the other DAASI_3914 tables until the ticket is closed.
