-- =====================================================================================================
-- DAASI-3914  Missing WCL theo in DAILY_ACTIVITY_SUMMARY_VW          inputs for the permanent fix, part 4
--
-- Read-only. Nothing here has to be run before today's replay. A1 is the one worth two minutes before
-- tonight's main call: it tests, with the view's own numbers, the reason batch 8 is held back. The rest
-- can wait for the week. Run them one at a time. Each reads best as text. If one is refused or fails,
-- skip it and send me the error text.
--
--   Part A  PROD: the view on the held-back days, the work tables, who sends voids, the Hexlite load
--   Part B  UAT: a ready-made case for the third change, or the right to make one
-- (Theo is the casino's expected win on a guest's play. A guest-day is one guest on one day of play.
--  A voided rating is one the property cancelled, usually because it was edited and issued again.)
-- =====================================================================================================


-- =====================================================================================================
-- PART A. PROD
-- =====================================================================================================

-- A1. Does the daily view count a voided rating's minutes and buy-in? Sunday's A2 showed the 2,103 voided
--     table ratings still on trips carry 156,914 minutes and 173,630 of buy-in. This looks at the same
--     guest-days in the view: its table minutes, against the minutes of the ratings on the trip that day,
--     live and voided. Buy-in is shown beside it.
--       Mostly line 1 -> the view counts them, as I expect. Batch 8 stays held back. On those days the
--           view shows DAILY_TABLE_MINUTES today and should show LIVE_MINUTES once the rule change has
--           taken the voided ratings off and put the new ones on. Released before then, those days
--           would show LIVE_MINUTES plus MINUTES_ON_THOSE_VOIDS.
--       Mostly line 2 -> the view leaves voided minutes out. Then nothing is counted twice and batch 8
--           can go out with the main batch tonight (5c in the replay file). Send me the result first.
--       Line 0 is the voided ratings that carry no minutes. Line 3 -> send it to me.
WITH LINKS AS (
    SELECT DISTINCT TRANSACTION_TABLE_SK AS SK
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND DELETE_IND = 'N'
      AND CREATED_DTTM >= '2026-11-11'
),
T AS (
    SELECT R.GUEST_UNIQUE_ID,
           R.BUSINESS_DT,
           COUNT_IF(R.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL)                         AS VOIDS_ON_A_TRIP,
           SUM(IFF(R.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL,
                   NVL(R.TIME_PLAYED_IN_MIN, 0), 0))                                       AS VOID_MINUTES,
           SUM(IFF(R.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL,
                   NVL(R.TABLE_BUY_IN_AMT, 0), 0))                                         AS VOID_BUY_IN,
           SUM(IFF(R.DELETE_IND = 'N' AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E')
                   AND L.SK IS NOT NULL, NVL(R.TIME_PLAYED_IN_MIN, 0), 0))                 AS LIVE_MINUTES_ON_A_TRIP,
           SUM(IFF(R.DELETE_IND = 'N' AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E')
                   AND L.SK IS NOT NULL, NVL(R.TABLE_BUY_IN_AMT, 0), 0))                   AS LIVE_BUY_IN_ON_A_TRIP,
           SUM(IFF(R.DELETE_IND = 'N' AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E'),
                   NVL(R.TIME_PLAYED_IN_MIN, 0), 0))                                       AS LIVE_MINUTES,
           SUM(IFF(R.DELETE_IND = 'N' AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E'),
                   NVL(R.TABLE_BUY_IN_AMT, 0), 0))                                         AS LIVE_BUY_IN
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
    LEFT JOIN LINKS L ON L.SK = R.RATINGS_FACT_SK
    WHERE R.PROPERTY_CD = 'WCL'
      AND R.GAME_TYPE_CD = 'P'
      AND R.CREATED_DTTM >= '2026-11-11'
      AND R.BUSINESS_DT >= '2026-02-25'
      AND R.GUEST_UNIQUE_ID <> 0
      AND IFNULL(R.GAME_CD, '') <> '95'
    GROUP BY 1, 2
    HAVING COUNT_IF(R.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL) > 0
),
D AS (
    SELECT S.GUEST_UNIQUE_ID,
           S.GUEST_ACTIVITY_DATE,
           SUM(S.TABLE_TIME_PLAYED_IN_MIN)     AS TABLE_MINUTES,
           SUM(S.TABLE_BUY_IN_AMT)             AS TABLE_BUY_IN
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DAILY_ACTIVITY_SUMMARY_VW S
    JOIN T
      ON T.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID
     AND T.BUSINESS_DT = S.GUEST_ACTIVITY_DATE
    WHERE S.TRIP_TYPE = 'PROPERTY'
      AND S.PROPERTY_CD = 'WCL'
    GROUP BY 1, 2
)
SELECT CASE WHEN T.VOID_MINUTES = 0 THEN '0 the voided rating carries no minutes'
            WHEN ABS(COALESCE(D.TABLE_MINUTES, 0) - (T.LIVE_MINUTES_ON_A_TRIP + T.VOID_MINUTES)) < 0.01
                 THEN '1 the view counts the voided minutes'
            WHEN ABS(COALESCE(D.TABLE_MINUTES, 0) - T.LIVE_MINUTES_ON_A_TRIP) < 0.01
                 THEN '2 the view leaves the voided minutes out'
            ELSE '3 neither'
       END                                         AS WHAT_THE_VIEW_SHOWS,
       COUNT(*)                                    AS GUEST_DAYS,
       SUM(T.VOIDS_ON_A_TRIP)                      AS VOIDS_ON_A_TRIP,
       SUM(D.TABLE_MINUTES)                        AS DAILY_TABLE_MINUTES,
       SUM(T.VOID_MINUTES)                         AS MINUTES_ON_THOSE_VOIDS,
       SUM(T.LIVE_MINUTES_ON_A_TRIP)               AS LIVE_MINUTES_ON_A_TRIP,
       SUM(T.LIVE_MINUTES)                         AS LIVE_MINUTES,
       ROUND(SUM(D.TABLE_BUY_IN))                  AS DAILY_TABLE_BUY_IN,
       ROUND(SUM(T.VOID_BUY_IN))                   AS BUY_IN_ON_THOSE_VOIDS,
       ROUND(SUM(T.LIVE_BUY_IN_ON_A_TRIP))         AS LIVE_BUY_IN_ON_A_TRIP,
       ROUND(SUM(T.LIVE_BUY_IN))                   AS LIVE_BUY_IN
FROM T
LEFT JOIN D
       ON D.GUEST_UNIQUE_ID = T.GUEST_UNIQUE_ID
      AND D.GUEST_ACTIVITY_DATE = T.BUSINESS_DT
GROUP BY 1
ORDER BY 1;

-- A2. Which work tables do the load procedures really use? Sunday's A1 listed three load procedures
--     beside the rating step, but my search also caught longer names that only contain RATINGS_FACT_TMP.
--     This prints the exact names each procedure uses. v1.6 adds a column to the rating step's two:
--     DAAS_TEMP.RATINGS_FACT_TMP and DAAS_TEMP.RATINGS_FACT_FINAL_TMP.
--       The load procedures show names of their own (longer, or in another schema) -> nothing else
--           touches the rating step's tables. That question is closed.
--       A load procedure shows DAAS_TEMP.RATINGS_FACT_TMP, or RATINGS_FACT_TMP with nothing in front ->
--           it may share the rating step's table. I would need that procedure's text before v1.6 goes
--           anywhere.
SELECT PROCEDURE_CATALOG,
       PROCEDURE_SCHEMA,
       PROCEDURE_NAME,
       LAST_ALTERED,
       ARRAY_TO_STRING(ARRAY_SORT(ARRAY_DISTINCT(REGEXP_SUBSTR_ALL(UPPER(PROCEDURE_DEFINITION),
           '[A-Z0-9_$.{}]*RATINGS_FACT_TMP[A-Z0-9_$]*|[A-Z0-9_$.{}]*RATINGS_FACT_FINAL_TMP[A-Z0-9_$]*'))), '   ')
                                                   AS TABLE_NAMES_IT_USES
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG IN ('DAAS_PROD', 'DAAS_UAT')
  AND DELETED IS NULL
  AND (CONTAINS(UPPER(PROCEDURE_DEFINITION), 'RATINGS_FACT_TMP')
       OR CONTAINS(UPPER(PROCEDURE_DEFINITION), 'RATINGS_FACT_FINAL_TMP'))
ORDER BY 1, 2, 3;

-- A3. Which source systems send voids as rows of their own? Sunday's A4 found no voided rating at any
--     other property in 30 days. This widens it to 90 days of play and every status: one line per source
--     system, status and deleted mark. v1.6 changes the rules for HEXLITE-CMP alone, and this is the
--     evidence for that scope in the pull request.
--       [V] appears under HEXLITE-CMP only -> the scope is right as drafted.
--       [V] appears under another source system -> tell me. It stays on the old rules in v1.6, and we
--           would check whether its ratings are being set aside the same way.
SELECT '[' || COALESCE(SOURCE_SYSTEM_NM::VARCHAR, 'null') || ']'       AS SOURCE_SYSTEM,
       '[' || COALESCE(RATING_STATUS_CD::VARCHAR, 'null') || ']'       AS RATING_STATUS,
       DELETE_IND,
       COUNT(*)                                                        AS ROW_COUNT,
       COUNT(DISTINCT PROPERTY_CD)                                     AS PROPERTIES,
       MIN(PROPERTY_CD)                                                AS ONE_OF_THEM,
       MIN(BUSINESS_DT)                                                AS FIRST_PLAY_DAY,
       MAX(BUSINESS_DT)                                                AS LAST_PLAY_DAY
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
WHERE BUSINESS_DT >= DATEADD(day, -90, CURRENT_DATE())
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- A4. Optional. The text of the procedure that loads Hexlite's ratings. It was changed on 11/16, five
--     days after the reload, and it is what voids a rating in place when the property edits it. Its text
--     would show how that is written and what the 11/16 change was, so v1.6 does not repeat or undo it.
--     The easier road is the repo: the file's history in GitHub Desktop shows that change and who made
--     it. If you would rather use this query, copy the PROCEDURE_DEFINITION cell into the results file.
--     The length and MD5 let me check the copy.
SELECT PROCEDURE_SCHEMA,
       PROCEDURE_NAME,
       ARGUMENT_SIGNATURE,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)                AS TEXT_LENGTH,
       MD5(PROCEDURE_DEFINITION)                   AS TEXT_MD5,
       PROCEDURE_DEFINITION
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG = 'DAAS_PROD'
  AND PROCEDURE_NAME = 'HEXLITE_CMP_RATINGS_LOAD_PROC'
  AND DELETED IS NULL;


-- =====================================================================================================
-- PART B. UAT. Use the UAT role if DAAS_TEAM is refused.
-- =====================================================================================================
-- Sunday's results show UAT is ready for the main test: the ticket guest's 20 ratings, his three trips,
-- an empty stream, and the replay procedure that matches PROD's. The third change in v1.6 (a rating that
-- is voided while on a trip comes off it) needs one more thing: a voided rating that is on a trip in UAT.

-- B1. Does UAT already hold one? Up to 10 WCL guest-days in UAT with a voided table rating on a trip,
--     smallest days first.
--       Rows -> the test case exists. I will pick one for the runbook.
--       No rows -> UAT has none, and the test needs one rating voided by hand after it is linked. B2
--           shows who may do that.
WITH WCL AS (
    SELECT RATINGS_FACT_SK,
           GUEST_UNIQUE_ID,
           BUSINESS_DT,
           RATING_STATUS_CD,
           DELETE_IND,
           TIME_PLAYED_IN_MIN
    FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT
    WHERE PROPERTY_CD = 'WCL'
      AND SOURCE_SYSTEM_NM = 'HEXLITE-CMP'
      AND GAME_TYPE_CD = 'P'
      AND GUEST_UNIQUE_ID <> 0
      AND BUSINESS_DT >= '2026-09-01'
),
LINKS AS (
    SELECT DISTINCT TRANSACTION_TABLE_SK AS SK
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND DELETE_IND = 'N'
      AND BUSINESS_START_DT >= '2026-09-01'
      AND TRANSACTION_TABLE_SK IN (SELECT RATINGS_FACT_SK FROM WCL)
)
SELECT W.GUEST_UNIQUE_ID,
       W.BUSINESS_DT,
       COUNT_IF(W.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL)                             AS VOIDS_ON_A_TRIP,
       SUM(IFF(W.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL,
               NVL(W.TIME_PLAYED_IN_MIN, 0), 0))                                           AS MINUTES_ON_THOSE_VOIDS,
       COUNT_IF(W.DELETE_IND = 'N' AND IFNULL(W.RATING_STATUS_CD, '') NOT IN ('V', 'E')
                AND L.SK IS NOT NULL)                                                      AS LIVE_ON_A_TRIP,
       COUNT_IF(W.DELETE_IND = 'N' AND IFNULL(W.RATING_STATUS_CD, '') NOT IN ('V', 'E')
                AND L.SK IS NULL)                                                          AS LIVE_NOT_ON_A_TRIP,
       COUNT(*)                                                                            AS TABLE_RATINGS_THAT_DAY
FROM WCL W
LEFT JOIN LINKS L ON L.SK = W.RATINGS_FACT_SK
GROUP BY 1, 2
HAVING COUNT_IF(W.RATING_STATUS_CD = 'V' AND L.SK IS NOT NULL) > 0
ORDER BY 7, 1, 2
LIMIT 10;

-- B2. Who may change a row of UAT's ratings table. Run these two statements together. Voiding one test
--     rating by hand needs a role of yours on a line that says UPDATE or OWNERSHIP. If none of yours is
--     there, that step of the test is one to ask Pete for.
SHOW GRANTS ON TABLE DAAS_UAT.DAAS_CORE.RATINGS_FACT;
SELECT "privilege", "granted_to", "grantee_name"
FROM TABLE(RESULT_SCAN(LAST_QUERY_ID()))
WHERE "privilege" IN ('UPDATE', 'OWNERSHIP', 'INSERT', 'DELETE')
ORDER BY 1, 3;
