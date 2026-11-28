-- =====================================================================================================
-- DAASI-3914  Missing WCL theo in DAILY_ACTIVITY_SUMMARY_VW          inputs for the permanent fix, part 3
--
-- Read-only. What v1.6 of the rating step still needs before it goes anywhere, and what the UAT test will
-- stand on. Run them one at a time. None depends on another, except where two statements are marked to
-- run together. Each reads best as text. If one is refused or fails, skip it and send me the error text.
--
--   Part A  PROD: four questions about the change itself
--   Part B  UAT: is the test bed ready?
-- (Theo is the casino's expected win on a guest's play. A guest-day is one guest on one day of play.)
-- =====================================================================================================


-- =====================================================================================================
-- PART A. PROD
-- =====================================================================================================

-- A1. Does anything besides the rating step use its two work tables? v1.6 adds one column
--     (SOURCE_SYSTEM_NM) to DAAS_TEMP.RATINGS_FACT_TMP and DAAS_TEMP.RATINGS_FACT_FINAL_TMP, which the step
--     rebuilds on every run. Anything else that reads them by position would feel that.
--       Only TRIP_RATING_DOMAIN_PIPELINE_PROC (and its 2022 CATCHUP copy in PROD) -> nothing else to check.
--       Any other name -> send it over before v1.6 is deployed anywhere.
SELECT PROCEDURE_CATALOG,
       PROCEDURE_SCHEMA,
       PROCEDURE_NAME,
       PROCEDURE_OWNER,
       LAST_ALTERED,
       REGEXP_COUNT(UPPER(PROCEDURE_DEFINITION), 'RATINGS_FACT_TMP')             AS TIMES_IT_NAMES_TMP,
       REGEXP_COUNT(UPPER(PROCEDURE_DEFINITION), 'RATINGS_FACT_FINAL_TMP')       AS TIMES_IT_NAMES_FINAL_TMP
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG IN ('DAAS_PROD', 'DAAS_UAT')
  AND DELETED IS NULL
  AND (CONTAINS(UPPER(PROCEDURE_DEFINITION), 'RATINGS_FACT_TMP')
       OR CONTAINS(UPPER(PROCEDURE_DEFINITION), 'RATINGS_FACT_FINAL_TMP'))
ORDER BY 1, 2, 3;

-- A1b. The same question for views, streams and anything else built on those two tables. Expect no rows.
SELECT REFERENCING_DATABASE,
       REFERENCING_SCHEMA,
       REFERENCING_OBJECT_NAME,
       REFERENCING_OBJECT_DOMAIN,
       REFERENCED_OBJECT_NAME
FROM SNOWFLAKE.ACCOUNT_USAGE.OBJECT_DEPENDENCIES
WHERE REFERENCED_DATABASE IN ('DAAS_PROD', 'DAAS_UAT')
  AND REFERENCED_SCHEMA = 'DAAS_TEMP'
  AND REFERENCED_OBJECT_NAME IN ('RATINGS_FACT_TMP', 'RATINGS_FACT_FINAL_TMP')
ORDER BY 1, 2, 3;

-- A2. What do the voided ratings that are still on trips carry? Saturday's B2 showed their theo is 0 and
--     the daily view is not overstated by them. Theo is one figure of several. If a voided row keeps its
--     minutes played, buy-in or win/loss, the daily view counts those twice once the new rating is on the
--     trip as well. This decides how much the third change in v1.6 matters (taking a voided rating off
--     its trip).
--       Every WITH_ column 0 -> a voided rating on a trip adds nothing. The third change is housekeeping.
--       WITH_MINUTES, WITH_WIN_LOSS or WITH_BUY_IN well above 0 -> the third change is needed, and the
--           catch-up replay has to send these voided rows through as well.
WITH LINKS AS (
    SELECT DISTINCT TRANSACTION_TABLE_SK AS SK
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND DELETE_IND = 'N'
      AND CREATED_DTTM >= '2026-11-11'
)
SELECT '[' || COALESCE(R.GAME_TYPE_CD::VARCHAR, 'null') || ']'         AS GAME_TYPE,
       COUNT(*)                                                        AS VOIDS_ON_A_TRIP,
       COUNT_IF(R.THEO_WIN_AMT <> 0)                                   AS WITH_THEO,
       ROUND(SUM(R.THEO_WIN_AMT))                                      AS THEO,
       COUNT_IF(R.TIME_PLAYED_IN_MIN <> 0)                             AS WITH_MINUTES,
       SUM(R.TIME_PLAYED_IN_MIN)                                       AS MINUTES,
       COUNT_IF(R.WIN_LOSS_AMT <> 0)                                   AS WITH_WIN_LOSS,
       ROUND(SUM(R.WIN_LOSS_AMT))                                      AS WIN_LOSS,
       COUNT_IF(R.TABLE_BUY_IN_AMT <> 0 OR R.CASH_IN_AMT <> 0)         AS WITH_BUY_IN,
       ROUND(SUM(R.TABLE_BUY_IN_AMT))                                  AS BUY_IN,
       COUNT_IF(R.POINTS_EARNED_AMT <> 0)                              AS WITH_POINTS,
       ROUND(SUM(R.POINTS_EARNED_AMT))                                 AS POINTS,
       COUNT_IF(R.AVERAGE_BET_AMT <> 0)                                AS WITH_AVERAGE_BET
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
JOIN LINKS L ON L.SK = R.RATINGS_FACT_SK
WHERE R.PROPERTY_CD = 'WCL'
  AND R.RATING_STATUS_CD = 'V'
  AND R.CREATED_DTTM >= '2026-11-11'
GROUP BY 1
ORDER BY 1;

-- A3. Who played on Hexlite before 2/25? Saturday's C2 found 27 live table ratings (19,999 of theo) and 37
--     live slot ratings dated 2/9 to 2/24, almost none on a day the guest also had HETCMS play. That fits a
--     few tables and machines running on Hexlite early. It also fits test play before go-live. One line
--     per guest: their early Hexlite rows, their HETCMS play at WCL from December to 2/24, and their
--     Hexlite play since 2/25.
--       Guests with plenty of play on both sides -> real guests, real play. Batch 9 joins the catch-up.
--       A handful of guests with nothing else -> test accounts. Batch 9 stays out, and the early rows
--           that are already on trips are worth a note to Tracy.
WITH EARLY AS (
    SELECT GUEST_UNIQUE_ID,
           COUNT_IF(DELETE_IND = 'N' AND GAME_TYPE_CD = 'P')           AS LIVE_TABLE_RATINGS,
           COUNT_IF(DELETE_IND = 'N' AND GAME_TYPE_CD <> 'P')          AS LIVE_OTHER_RATINGS,
           COUNT_IF(RATING_STATUS_CD = 'V')                            AS VOIDS,
           ROUND(SUM(IFF(DELETE_IND = 'N', THEO_WIN_AMT, 0)))          AS THEO,
           COUNT(DISTINCT BUSINESS_DT)                                 AS PLAY_DAYS,
           MIN(BUSINESS_DT)                                            AS FIRST_DAY,
           MAX(BUSINESS_DT)                                            AS LAST_DAY
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
    WHERE PROPERTY_CD = 'WCL'
      AND SOURCE_SYSTEM_NM = 'HEXLITE-CMP'
      AND BUSINESS_DT < '2026-02-25'
    GROUP BY 1
),
OTHER_PLAY AS (
    SELECT R.GUEST_UNIQUE_ID,
           COUNT_IF(R.SOURCE_SYSTEM_NM = 'HETCMS' AND R.BUSINESS_DT BETWEEN '2025-12-01' AND '2026-02-24')     AS HETCMS_RATINGS_DEC_TO_FEB_24,
           COUNT_IF(R.SOURCE_SYSTEM_NM = 'HEXLITE-CMP' AND R.BUSINESS_DT >= '2026-02-25')                      AS HEXLITE_RATINGS_SINCE_FEB_25
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
    JOIN EARLY E ON E.GUEST_UNIQUE_ID = R.GUEST_UNIQUE_ID
    WHERE R.PROPERTY_CD = 'WCL'
      AND R.DELETE_IND = 'N'
      AND R.BUSINESS_DT >= '2025-12-01'
    GROUP BY 1
)
SELECT E.GUEST_UNIQUE_ID,
       E.LIVE_TABLE_RATINGS,
       E.LIVE_OTHER_RATINGS,
       E.VOIDS,
       E.THEO,
       E.PLAY_DAYS,
       E.FIRST_DAY,
       E.LAST_DAY,
       COALESCE(O.HETCMS_RATINGS_DEC_TO_FEB_24, 0)                     AS HETCMS_RATINGS_DEC_TO_FEB_24,
       COALESCE(O.HEXLITE_RATINGS_SINCE_FEB_25, 0)                     AS HEXLITE_RATINGS_SINCE_FEB_25
FROM EARLY E
LEFT JOIN OTHER_PLAY O ON O.GUEST_UNIQUE_ID = E.GUEST_UNIQUE_ID
ORDER BY E.THEO DESC, E.GUEST_UNIQUE_ID;

-- A4. How do voids look at the other properties, where the same rules have worked for years? v1.6 leaves
--     every source system but Hexlite on the old rules. This shows what those rules do there today, and it
--     gives me the kind of case to use as the "nothing changed for anyone else" test. Last 30 days of
--     play, every property but WCL: each void row, and whether a rating that is not a void sits beside it.
--       WITH_A_SAME_NUMBER_RATING   a rating of the same guest and day carries the void's transaction number
--       WITH_A_SAME_TIME_RATING     none by number, but one has the void's start and end time
--       ..._STILL_LIVE              of those, how many of the ratings are not marked deleted
--       ..._ON_A_TRIP               of those, how many are on a trip today
WITH V AS (
    SELECT RATINGS_FACT_SK,
           PROPERTY_CD,
           SOURCE_SYSTEM_NM,
           GUEST_UNIQUE_ID,
           BUSINESS_DT,
           NVL(TRANSACTION_NBR::VARCHAR, '')   AS TRANSACTION_NBR,
           NVL(START_TM, '00:00:00'::TIME)     AS START_TM,
           NVL(END_TM, '00:00:00'::TIME)       AS END_TM
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
    WHERE BUSINESS_DT >= DATEADD(day, -30, CURRENT_DATE())
      AND RATING_STATUS_CD = 'V'
      AND PROPERTY_CD <> 'WCL'
      AND GUEST_UNIQUE_ID <> 0
),
A AS (
    SELECT RATINGS_FACT_SK,
           PROPERTY_CD,
           GUEST_UNIQUE_ID,
           BUSINESS_DT,
           NVL(TRANSACTION_NBR::VARCHAR, '')   AS TRANSACTION_NBR,
           NVL(START_TM, '00:00:00'::TIME)     AS START_TM,
           NVL(END_TM, '00:00:00'::TIME)       AS END_TM,
           DELETE_IND
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
    WHERE BUSINESS_DT >= DATEADD(day, -30, CURRENT_DATE())
      AND IFNULL(RATING_STATUS_CD, '') <> 'V'
      AND PROPERTY_CD <> 'WCL'
      AND GUEST_UNIQUE_ID <> 0
),
PAIRS AS (
    SELECT V.RATINGS_FACT_SK                                               AS VOID_SK,
           V.PROPERTY_CD,
           V.SOURCE_SYSTEM_NM,
           A.RATINGS_FACT_SK                                               AS RATING_SK,
           A.DELETE_IND                                                    AS RATING_DELETE_IND,
           IFF(A.TRANSACTION_NBR = V.TRANSACTION_NBR, 1, 0)                AS BY_NUMBER,
           IFF(A.START_TM = V.START_TM AND A.END_TM = V.END_TM, 1, 0)      AS BY_TIME
    FROM V
    LEFT JOIN A
           ON A.GUEST_UNIQUE_ID = V.GUEST_UNIQUE_ID
          AND A.PROPERTY_CD = V.PROPERTY_CD
          AND A.BUSINESS_DT = V.BUSINESS_DT
          AND (A.TRANSACTION_NBR = V.TRANSACTION_NBR
               OR (A.START_TM = V.START_TM AND A.END_TM = V.END_TM))
),
LINKS AS (
    SELECT DISTINCT D.TRANSACTION_TABLE_SK AS SK
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.DELETE_IND = 'N'
      AND D.CREATED_DTTM >= DATEADD(day, -45, CURRENT_DATE())
      AND D.TRANSACTION_TABLE_SK IN (SELECT RATING_SK FROM PAIRS)
),
PER_VOID AS (
    SELECT P.VOID_SK,
           P.PROPERTY_CD,
           P.SOURCE_SYSTEM_NM,
           MAX(P.BY_NUMBER)                                                            AS BY_NUMBER,
           MAX(IFF(P.BY_NUMBER = 1 AND P.RATING_DELETE_IND = 'N', 1, 0))               AS BY_NUMBER_LIVE,
           MAX(IFF(P.BY_NUMBER = 1 AND L.SK IS NOT NULL, 1, 0))                        AS BY_NUMBER_ON_A_TRIP,
           MAX(P.BY_TIME)                                                              AS BY_TIME,
           MAX(IFF(P.BY_TIME = 1 AND P.RATING_DELETE_IND = 'N', 1, 0))                 AS BY_TIME_LIVE,
           MAX(IFF(P.BY_TIME = 1 AND L.SK IS NOT NULL, 1, 0))                          AS BY_TIME_ON_A_TRIP
    FROM PAIRS P
    LEFT JOIN LINKS L ON L.SK = P.RATING_SK
    GROUP BY 1, 2, 3
)
SELECT PROPERTY_CD,
       '[' || COALESCE(SOURCE_SYSTEM_NM::VARCHAR, 'null') || ']'                   AS SOURCE_SYSTEM,
       COUNT(*)                                                                    AS VOID_ROWS,
       COUNT_IF(BY_NUMBER = 1)                                                     AS WITH_A_SAME_NUMBER_RATING,
       COUNT_IF(BY_NUMBER_LIVE = 1)                                                AS SAME_NUMBER_STILL_LIVE,
       COUNT_IF(BY_NUMBER_ON_A_TRIP = 1)                                           AS SAME_NUMBER_ON_A_TRIP,
       COUNT_IF(BY_NUMBER = 0 AND BY_TIME = 1)                                     AS WITH_A_SAME_TIME_RATING,
       COUNT_IF(BY_NUMBER = 0 AND BY_TIME_LIVE = 1)                                AS SAME_TIME_STILL_LIVE,
       COUNT_IF(BY_NUMBER = 0 AND BY_TIME_ON_A_TRIP = 1)                           AS SAME_TIME_ON_A_TRIP,
       COUNT_IF(BY_NUMBER = 0 AND BY_TIME = 0)                                     AS WITH_NEITHER
FROM PER_VOID
GROUP BY 1, 2
ORDER BY 3 DESC, 1
LIMIT 40;


-- =====================================================================================================
-- PART B. UAT: is the test bed ready? Use the UAT role if DAAS_TEAM is refused.
-- =====================================================================================================
-- The test I have in mind: replay a few real WCL guest-days in UAT, voids included, and run the rating
-- step once before v1.6 is deployed there and once after. Before, the live ratings stay off trips, as on
-- 11/20 in PROD. After, they go on, and the voided ones come off.

-- B1. The test guests' ratings as UAT holds them, with their links: the ticket's guest on 9/25 and 9/26,
--     and two of Saturday's three guests on 11/16 (the third played on 11/26, after UAT's last load).
--     Same columns as Saturday's B1, so I can lay UAT beside PROD row by row.
WITH LINKS AS (
    SELECT TRANSACTION_TABLE_SK                AS SK,
           COUNT_IF(DELETE_IND = 'N')          AS LIVE_LINKS,
           COUNT_IF(DELETE_IND <> 'N')         AS REMOVED_LINKS,
           MIN(CREATED_DTTM)                   AS FIRST_LINKED_ON
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND BUSINESS_START_DT IN ('2026-09-25', '2026-09-26', '2026-11-16')
    GROUP BY 1
)
SELECT R.GUEST_UNIQUE_ID,
       R.BUSINESS_DT,
       R.RATINGS_FACT_SK,
       R.TRANSACTION_NBR,
       '[' || COALESCE(R.RATING_STATUS_CD::VARCHAR, 'null') || ']'     AS RATING_STATUS,
       R.DELETE_IND,
       '[' || COALESCE(R.GAME_TYPE_CD::VARCHAR, 'null') || ']'         AS GAME_TYPE,
       R.START_TM,
       R.END_TM,
       R.THEO_WIN_AMT,
       '[' || COALESCE(R.SOURCE_SYSTEM_NM::VARCHAR, 'null') || ']'     AS SOURCE_SYSTEM,
       R.CREATED_BY,
       R.CREATED_DTTM,
       R.UPDATED_DTTM,
       R.REPLAY_COUNTER,
       COALESCE(L.LIVE_LINKS, 0)                                       AS LIVE_LINKS,
       COALESCE(L.REMOVED_LINKS, 0)                                    AS REMOVED_LINKS,
       L.FIRST_LINKED_ON
FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT R
LEFT JOIN LINKS L ON L.SK = R.RATINGS_FACT_SK
WHERE R.PROPERTY_CD = 'WCL'
  AND ((R.GUEST_UNIQUE_ID = 14400356783 AND R.BUSINESS_DT IN ('2026-09-25', '2026-09-26'))
       OR (R.GUEST_UNIQUE_ID IN (14400023361, 14400035157) AND R.BUSINESS_DT = '2026-11-16'))
ORDER BY R.GUEST_UNIQUE_ID, R.BUSINESS_DT, R.START_TM, R.CREATED_DTTM, R.RATINGS_FACT_SK;

-- B2. Those three guests' trips in UAT around those days. The test days need a live trip of each kind
--     (property, market, enterprise), or the step will build new ones, which is fine but worth knowing.
SELECT GUEST_UNIQUE_ID,
       TRIP_TYPE,
       PROPERTY_CD,
       MARKET_CD,
       TRIP_MASTER_ID,
       TRIP_START_DT,
       TRIP_END_DT,
       DELETE_IND,
       CREATED_DTTM,
       UPDATED_DTTM
FROM DAAS_UAT.DAAS_CORE.TRIP_MASTER
WHERE ((GUEST_UNIQUE_ID = 14400356783 AND TRIP_START_DT <= '2026-09-29' AND TRIP_END_DT >= '2026-09-22')
       OR (GUEST_UNIQUE_ID IN (14400023361, 14400035157) AND TRIP_START_DT <= '2026-11-19' AND TRIP_END_DT >= '2026-11-13'))
ORDER BY GUEST_UNIQUE_ID, TRIP_TYPE, TRIP_START_DT, TRIP_MASTER_ID;

-- B3. What is waiting in UAT's ratings stream right now. Reading a stream with a SELECT does not use it
--     up. The test wants it empty, so that a run holds the test's rows and nothing else. Expect no rows.
--     If it is refused, switch to STREAM_OWNERS_UAT and run it again.
SELECT PROPERTY_CD,
       COUNT(*)                        AS ROWS_WAITING,
       MIN(UPDATED_DTTM)               AS OLDEST_CHANGE,
       MAX(UPDATED_DTTM)               AS NEWEST_CHANGE
FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT_STREAM
WHERE METADATA$ACTION = 'INSERT'
GROUP BY 1
ORDER BY 2 DESC
LIMIT 20;

-- B4. UAT has two procedures named DATA_REPLAY_PROC. This shows which is which, so the test calls the
--     one that matches PROD's.
SELECT PROCEDURE_NAME,
       ARGUMENT_SIGNATURE,
       PROCEDURE_OWNER,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)    AS TEXT_LENGTH
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG = 'DAAS_UAT'
  AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'DATA_REPLAY_PROC'
  AND DELETED IS NULL
ORDER BY LAST_ALTERED;

-- B5. Who may run the rating step's on-demand task in UAT. Run these two statements together. The test
--     needs a role of yours on a line that says OPERATE or OWNERSHIP.
SHOW GRANTS ON TASK DAAS_UAT.DAAS_COMMON.TRIP_RATING_DOMAIN_PIPELINE_ONDEMAND_TASK;
SELECT "privilege", "granted_to", "grantee_name"
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()));

-- B6. A control case for UAT: three guest-days at other properties where a void and a rating share their
--     start and end time, with what each row is now and whether it is on a trip in UAT. Replayed before
--     and after v1.6, these should come out the same both times.
WITH V AS (
    SELECT PROPERTY_CD,
           GUEST_UNIQUE_ID,
           BUSINESS_DT,
           NVL(START_TM, '00:00:00'::TIME)     AS START_TM,
           NVL(END_TM, '00:00:00'::TIME)       AS END_TM,
           TRANSACTION_NBR
    FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT
    WHERE BUSINESS_DT >= '2026-06-01'
      AND RATING_STATUS_CD = 'V'
      AND PROPERTY_CD <> 'WCL'
      AND GAME_TYPE_CD = 'P'
      AND GUEST_UNIQUE_ID <> 0
),
PICKED AS (
    SELECT V.PROPERTY_CD,
           V.GUEST_UNIQUE_ID,
           V.BUSINESS_DT
    FROM V
    JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT A
      ON A.GUEST_UNIQUE_ID = V.GUEST_UNIQUE_ID
     AND A.PROPERTY_CD = V.PROPERTY_CD
     AND A.BUSINESS_DT = V.BUSINESS_DT
     AND NVL(A.START_TM, '00:00:00'::TIME) = V.START_TM
     AND NVL(A.END_TM, '00:00:00'::TIME) = V.END_TM
     AND A.TRANSACTION_NBR <> V.TRANSACTION_NBR
     AND IFNULL(A.RATING_STATUS_CD, '') <> 'V'
    GROUP BY 1, 2, 3
    QUALIFY ROW_NUMBER() OVER (ORDER BY V.BUSINESS_DT DESC, HASH(V.GUEST_UNIQUE_ID)) <= 3
),
LINKS AS (
    SELECT D.TRANSACTION_TABLE_SK              AS SK,
           COUNT_IF(D.DELETE_IND = 'N')        AS LIVE_LINKS,
           COUNT_IF(D.DELETE_IND <> 'N')       AS REMOVED_LINKS
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.BUSINESS_START_DT IN (SELECT BUSINESS_DT FROM PICKED)
    GROUP BY 1
)
SELECT R.PROPERTY_CD,
       R.GUEST_UNIQUE_ID,
       R.BUSINESS_DT,
       R.RATINGS_FACT_SK,
       R.TRANSACTION_NBR,
       '[' || COALESCE(R.RATING_STATUS_CD::VARCHAR, 'null') || ']'     AS RATING_STATUS,
       R.DELETE_IND,
       R.START_TM,
       R.END_TM,
       R.THEO_WIN_AMT,
       '[' || COALESCE(R.SOURCE_SYSTEM_NM::VARCHAR, 'null') || ']'     AS SOURCE_SYSTEM,
       R.CREATED_DTTM,
       R.UPDATED_DTTM,
       COALESCE(L.LIVE_LINKS, 0)                                       AS LIVE_LINKS,
       COALESCE(L.REMOVED_LINKS, 0)                                    AS REMOVED_LINKS
FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT R
JOIN PICKED P
  ON P.PROPERTY_CD = R.PROPERTY_CD
 AND P.GUEST_UNIQUE_ID = R.GUEST_UNIQUE_ID
 AND P.BUSINESS_DT = R.BUSINESS_DT
LEFT JOIN LINKS L ON L.SK = R.RATINGS_FACT_SK
WHERE R.GAME_TYPE_CD = 'P'
ORDER BY R.PROPERTY_CD, R.GUEST_UNIQUE_ID, R.BUSINESS_DT, R.START_TM, R.CREATED_DTTM, R.RATINGS_FACT_SK;
