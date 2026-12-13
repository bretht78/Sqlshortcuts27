-- =====================================================================================================
-- DAASI-3914  The main batch: two lines to explain                               five read-only queries
-- Goes with DAASI-3914_replay_1209.sql. Nothing here writes. Run on a Large warehouse, one statement at
-- a time, and send me the results. M3 has a clock on it: see its note.
-- Please also run 1a from the replay file once more (its step 6e) and send it with these. It is the
-- before-and-after picture for the ticket, and it was not in Sunday's results.
--
-- Where things stand. The main batch passed every theo and trip check. All 192,484 ratings are on one
-- live trip of each kind. The daily view gained exactly the listed $28,671,933 at all three kinds of
-- trip, on all 84,214 guest-days. No trip that covers a listed day and was built from play alone is
-- over 3 days. Two lines did not read as I had described:
--
--   1. Comp worth (6d, COMP_WORTH_LOWER). Comp worth is the dollar value of the complimentaries, such
--      as rooms and meals, that a guest's play has earned. Trips works it out in a step of its own,
--      TRIP_COMP_WORTH. On the replayed guest-days it rose from $279,027 to $1,016,978 in total, as it
--      should. But on 502 of those 84,214 days (524 at the enterprise kind) it is lower than it was on
--      12/9. It is also lower on 54 days of batch 8 (77 at enterprise), which was not replayed and
--      whose theo did not move. So this figure can change without the day's theo changing. I want to
--      know what moved it, and when, before calling it right or wrong.
--
--   2. Links left on retired trips (F2 and F3, LINK_LEFT_ON_A_RETIRED_TRIP). A link is a row of
--      TRIP_DETAIL. A retired trip is a TRIP_MASTER row with DELETE_IND = 'Y'. 26,928 of the replayed
--      ratings, and 42,685 ratings across WCL, are on their three live trips and also keep a live link
--      to a retired trip. On 12/10 it was 744 across WCL, and I had expected a few thousand at most.
--      The daily view does not count them twice: it reads live trips only, and 6b and 6d agree to
--      the dollar at all three kinds of trip. The one such link the pilot left has since gone
--      (F2, batch 0), so something clears them later.
--
-- M1, M2 and M3 are about the first line: how much, on which days, and whether it came with the
-- replay's run. M4 is about the second. M5 is the text of the step that works out comp worth.
-- =====================================================================================================


-- M1. Comp worth on the listed guest-days, the 12/9 picture against now: one line per batch, kind of
--     trip and direction. "Before" is the picture step 2d took on 12/9.
--       The 'lower' lines should carry the counts 6d gave: 502, 502 and 524 for batch 1, and 54, 54 and
--       77 for batch 8.
--       COMP_WORTH_CHANGE on those lines is the dollars involved. BIGGEST_SINGLE_CHANGE and
--       CHANGED_BY_UNDER_1_DOLLAR show whether it is many small amounts or a few large ones.
--       REWRITTEN_SINCE_THE_CALL counts the days whose row in the daily table was written again after
--       the main call (9:10 on Snowflake's clock, from 6f).
WITH LISTED AS (
    SELECT DISTINCT BATCH_NBR,
           GUEST_UNIQUE_ID,
           BUSINESS_DT
    FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY
),
KINDS AS (
    SELECT L.BATCH_NBR,
           L.GUEST_UNIQUE_ID,
           L.BUSINESS_DT,
           K.TRIP_TYPE
    FROM LISTED L
    CROSS JOIN (SELECT 'PROPERTY' AS TRIP_TYPE UNION ALL SELECT 'MARKET' UNION ALL SELECT 'ENTERPRISE') K
),
NOW_ROWS AS (
    SELECT S.GUEST_UNIQUE_ID,
           S.GUEST_ACTIVITY_DATE,
           S.TRIP_TYPE,
           SUM(S.TOTAL_THEO_WIN_AMT)                           AS TOTAL_THEO,
           SUM(S.COMP_WORTH)                                   AS COMP_WORTH,
           MAX(S.UPDATED_DTTM)                                 AS LAST_WRITTEN
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DAILY_ACTIVITY_SUMMARY_VW S
    JOIN (SELECT DISTINCT GUEST_UNIQUE_ID, BUSINESS_DT FROM LISTED) GD
      ON GD.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID
     AND GD.BUSINESS_DT = S.GUEST_ACTIVITY_DATE
    WHERE S.GUEST_ACTIVITY_DATE >= '2026-02-01'
      AND S.TRIP_MASTER_ID <> -1
      AND ((S.TRIP_TYPE = 'PROPERTY' AND S.PROPERTY_CD = 'WCL')
           OR (S.TRIP_TYPE = 'MARKET' AND S.MARKET_CD = 'WCM')
           OR S.TRIP_TYPE = 'ENTERPRISE')
    GROUP BY 1, 2, 3
),
PAIRED AS (
    SELECT K.BATCH_NBR,
           K.TRIP_TYPE,
           COALESCE(B.COMP_WORTH, 0)                           AS CW_BEFORE,
           COALESCE(N.COMP_WORTH, 0)                           AS CW_NOW,
           COALESCE(B.TOTAL_THEO, 0)                           AS THEO_BEFORE,
           COALESCE(N.TOTAL_THEO, 0)                           AS THEO_NOW,
           N.LAST_WRITTEN
    FROM KINDS K
    LEFT JOIN DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_BEFORE B
           ON B.GUEST_UNIQUE_ID = K.GUEST_UNIQUE_ID
          AND B.GUEST_ACTIVITY_DATE = K.BUSINESS_DT
          AND B.TRIP_TYPE = K.TRIP_TYPE
    LEFT JOIN NOW_ROWS N
           ON N.GUEST_UNIQUE_ID = K.GUEST_UNIQUE_ID
          AND N.GUEST_ACTIVITY_DATE = K.BUSINESS_DT
          AND N.TRIP_TYPE = K.TRIP_TYPE
)
SELECT BATCH_NBR,
       TRIP_TYPE,
       CASE WHEN CW_NOW < CW_BEFORE - 0.01 THEN '1 lower'
            WHEN CW_NOW > CW_BEFORE + 0.01 THEN '3 higher'
            ELSE '2 the same'
       END                                                                 AS COMP_WORTH_IS,
       COUNT(*)                                                            AS GUEST_DAYS,
       COUNT_IF(LAST_WRITTEN >= '2026-12-13 09:10:00')                     AS REWRITTEN_SINCE_THE_CALL,
       ROUND(SUM(CW_BEFORE), 2)                                            AS COMP_WORTH_BEFORE,
       ROUND(SUM(CW_NOW), 2)                                               AS COMP_WORTH_NOW,
       ROUND(SUM(CW_NOW - CW_BEFORE), 2)                                   AS COMP_WORTH_CHANGE,
       ROUND(MAX(ABS(CW_NOW - CW_BEFORE)), 2)                              AS BIGGEST_SINGLE_CHANGE,
       COUNT_IF(ABS(CW_NOW - CW_BEFORE) > 0.01
                AND ABS(CW_NOW - CW_BEFORE) < 1)                           AS CHANGED_BY_UNDER_1_DOLLAR,
       ROUND(SUM(THEO_BEFORE))                                             AS THEO_BEFORE,
       ROUND(SUM(THEO_NOW))                                                AS THEO_NOW
FROM PAIRED
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- M2. The 15 largest drops in batch 1 and in batch 8, at the property kind of trip: the day's theo and
--     comp worth in the 12/9 picture and now, the same day's comp worth at the enterprise kind, and
--     the trip the day sits on. About 30 lines.
--       WRITTEN_BEFORE is when the day's row had last been written as of 12/9, so it says how old the
--       12/9 figure was. WRITTEN_NOW is when it was last written.
--       I want real cases to set beside the procedure text from M5. A day that carried comp worth but
--       little or no theo on 12/9, for instance, would mean the old figure was out of date.
WITH LISTED AS (
    SELECT BATCH_NBR,
           GUEST_UNIQUE_ID,
           BUSINESS_DT,
           COUNT(*)                                            AS LISTED_RATINGS,
           SUM(THEO_WIN_AMT)                                   AS LISTED_THEO
    FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY
    WHERE BATCH_NBR IN (1, 8)
    GROUP BY 1, 2, 3
),
NOW_ROWS AS (
    SELECT S.GUEST_UNIQUE_ID,
           S.GUEST_ACTIVITY_DATE,
           SUM(IFF(S.TRIP_TYPE = 'PROPERTY', S.TOTAL_THEO_WIN_AMT, 0))     AS TOTAL_THEO,
           SUM(IFF(S.TRIP_TYPE = 'PROPERTY', S.COMP_WORTH, 0))             AS COMP_WORTH,
           SUM(IFF(S.TRIP_TYPE = 'ENTERPRISE', S.COMP_WORTH, 0))           AS ENTERPRISE_COMP_WORTH,
           MAX(IFF(S.TRIP_TYPE = 'PROPERTY', S.TRIP_MASTER_ID, NULL))      AS TRIP_MASTER_ID,
           MAX(IFF(S.TRIP_TYPE = 'PROPERTY', S.UPDATED_DTTM, NULL))        AS LAST_WRITTEN
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DAILY_ACTIVITY_SUMMARY_VW S
    JOIN (SELECT DISTINCT GUEST_UNIQUE_ID, BUSINESS_DT FROM LISTED) GD
      ON GD.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID
     AND GD.BUSINESS_DT = S.GUEST_ACTIVITY_DATE
    WHERE S.GUEST_ACTIVITY_DATE >= '2026-02-01'
      AND S.TRIP_MASTER_ID <> -1
      AND ((S.TRIP_TYPE = 'PROPERTY' AND S.PROPERTY_CD = 'WCL')
           OR S.TRIP_TYPE = 'ENTERPRISE')
    GROUP BY 1, 2
)
SELECT L.BATCH_NBR,
       L.GUEST_UNIQUE_ID,
       L.BUSINESS_DT,
       L.LISTED_RATINGS,
       L.LISTED_THEO,
       COALESCE(B.TOTAL_THEO, 0)                                           AS THEO_BEFORE,
       COALESCE(N.TOTAL_THEO, 0)                                           AS THEO_NOW,
       COALESCE(B.COMP_WORTH, 0)                                           AS COMP_WORTH_BEFORE,
       COALESCE(N.COMP_WORTH, 0)                                           AS COMP_WORTH_NOW,
       ROUND(COALESCE(N.COMP_WORTH, 0) - COALESCE(B.COMP_WORTH, 0), 2)     AS COMP_WORTH_CHANGE,
       COALESCE(E.COMP_WORTH, 0)                                           AS ENTERPRISE_BEFORE,
       COALESCE(N.ENTERPRISE_COMP_WORTH, 0)                                AS ENTERPRISE_NOW,
       B.LAST_UPDATED                                                      AS WRITTEN_BEFORE,
       N.LAST_WRITTEN                                                      AS WRITTEN_NOW,
       N.TRIP_MASTER_ID,
       M.TRIP_START_DT,
       M.TRIP_END_DT,
       M.CREATED_DTTM                                                      AS TRIP_CREATED,
       M.UPDATED_DTTM                                                      AS TRIP_UPDATED
FROM LISTED L
LEFT JOIN DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_BEFORE B
       ON B.GUEST_UNIQUE_ID = L.GUEST_UNIQUE_ID
      AND B.GUEST_ACTIVITY_DATE = L.BUSINESS_DT
      AND B.TRIP_TYPE = 'PROPERTY'
LEFT JOIN DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_BEFORE E
       ON E.GUEST_UNIQUE_ID = L.GUEST_UNIQUE_ID
      AND E.GUEST_ACTIVITY_DATE = L.BUSINESS_DT
      AND E.TRIP_TYPE = 'ENTERPRISE'
LEFT JOIN NOW_ROWS N
       ON N.GUEST_UNIQUE_ID = L.GUEST_UNIQUE_ID
      AND N.GUEST_ACTIVITY_DATE = L.BUSINESS_DT
LEFT JOIN DAAS_PROD.DAAS_CORE.TRIP_MASTER M
       ON M.TRIP_MASTER_ID = N.TRIP_MASTER_ID
WHERE COALESCE(N.COMP_WORTH, 0) < COALESCE(B.COMP_WORTH, 0) - 0.01
QUALIFY ROW_NUMBER() OVER (PARTITION BY L.BATCH_NBR
                           ORDER BY COALESCE(B.COMP_WORTH, 0) - COALESCE(N.COMP_WORTH, 0) DESC,
                                    L.GUEST_UNIQUE_ID, L.BUSINESS_DT) <= 15
ORDER BY L.BATCH_NBR, COMP_WORTH_CHANGE, L.GUEST_UNIQUE_ID, L.BUSINESS_DT;

-- M3. PLEASE RUN THIS ONE BEFORE 11:00 AM CENTRAL ON MONDAY 12/14. It asks the daily table how it
--     stood at 9:09 on Snowflake's clock on Sunday 12/13, one minute before the main call, with trips
--     idle (Time Travel). If PROD keeps only one day of history, that moment is gone after 11:00.
--     One line per batch and kind of trip, with comp worth at three moments: the 12/9 picture, 9:09
--     on 12/13, and now.
--       LOWER_THAN_ON_12_9             the same count as 6d's COMP_WORTH_LOWER
--       ALREADY_LOWER_BEFORE_THE_CALL  of those, the days that were already lower at 9:09. The replay
--                                      cannot have moved these.
--       WENT_LOWER_AFTER_THE_CALL      days lower now than at 9:09. These moved in the replay's run or
--                                      in a later one.
--       THEO_MOVED_BEFORE_THE_CALL     days whose theo changed between 12/9 and 9:09. I expect 0 for
--                                      batches 1, 8 and 9. Batch 0 shows its 119 days, because the
--                                      pilot ran after the 12/9 picture was taken.
--     It also gives the cleanest before and after for the replay itself: for batch 1, THEO_NOW less
--     THEO_BEFORE_THE_CALL should be the listed 28,671,933 on each line.
--     If it answers "Time travel data is not available", or the role may not read the table, skip it
--     and send me the message. M1's REWRITTEN_SINCE_THE_CALL is the fallback.
WITH LISTED AS (
    SELECT DISTINCT BATCH_NBR,
           GUEST_UNIQUE_ID,
           BUSINESS_DT
    FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY
),
KINDS AS (
    SELECT L.BATCH_NBR,
           L.GUEST_UNIQUE_ID,
           L.BUSINESS_DT,
           K.TRIP_TYPE
    FROM LISTED L
    CROSS JOIN (SELECT 'PROPERTY' AS TRIP_TYPE UNION ALL SELECT 'MARKET' UNION ALL SELECT 'ENTERPRISE') K
),
MORNING AS (
    SELECT S.GUEST_UNIQUE_ID,
           S.GUEST_ACTIVITY_DATE,
           S.TRIP_TYPE,
           SUM(S.TOTAL_THEO_WIN_AMT)                           AS TOTAL_THEO,
           SUM(NVL(S.COMP_WORTH, 0))                           AS COMP_WORTH
    FROM DAAS_PROD.DAAS_CORE.DAILY_ACTIVITY_SUMMARY AT(TIMESTAMP => '2026-12-13 09:09:00 -0800'::TIMESTAMP_LTZ) S
    JOIN DAAS_PROD.DAAS_CORE.TRIP_MASTER AT(TIMESTAMP => '2026-12-13 09:09:00 -0800'::TIMESTAMP_LTZ) M
      ON M.TRIP_MASTER_ID = S.TRIP_MASTER_ID
    JOIN (SELECT DISTINCT GUEST_UNIQUE_ID, BUSINESS_DT FROM LISTED) GD
      ON GD.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID
     AND GD.BUSINESS_DT = S.GUEST_ACTIVITY_DATE
    WHERE M.DELETE_IND = 'N'
      AND S.DELETE_IND = 'N'
      AND S.TRIP_MASTER_ID <> -1
      AND S.GUEST_ACTIVITY_DATE >= '2026-02-01'
      AND ((S.TRIP_TYPE = 'PROPERTY' AND S.PROPERTY_CD = 'WCL')
           OR (S.TRIP_TYPE = 'MARKET' AND S.MARKET_CD = 'WCM')
           OR S.TRIP_TYPE = 'ENTERPRISE')
    GROUP BY 1, 2, 3
),
NOW_ROWS AS (
    SELECT S.GUEST_UNIQUE_ID,
           S.GUEST_ACTIVITY_DATE,
           S.TRIP_TYPE,
           SUM(S.TOTAL_THEO_WIN_AMT)                           AS TOTAL_THEO,
           SUM(S.COMP_WORTH)                                   AS COMP_WORTH
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DAILY_ACTIVITY_SUMMARY_VW S
    JOIN (SELECT DISTINCT GUEST_UNIQUE_ID, BUSINESS_DT FROM LISTED) GD
      ON GD.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID
     AND GD.BUSINESS_DT = S.GUEST_ACTIVITY_DATE
    WHERE S.GUEST_ACTIVITY_DATE >= '2026-02-01'
      AND S.TRIP_MASTER_ID <> -1
      AND ((S.TRIP_TYPE = 'PROPERTY' AND S.PROPERTY_CD = 'WCL')
           OR (S.TRIP_TYPE = 'MARKET' AND S.MARKET_CD = 'WCM')
           OR S.TRIP_TYPE = 'ENTERPRISE')
    GROUP BY 1, 2, 3
),
PAIRED AS (
    SELECT K.BATCH_NBR,
           K.TRIP_TYPE,
           COALESCE(B.COMP_WORTH, 0)                           AS CW_129,
           COALESCE(G.COMP_WORTH, 0)                           AS CW_MORNING,
           COALESCE(N.COMP_WORTH, 0)                           AS CW_NOW,
           COALESCE(B.TOTAL_THEO, 0)                           AS THEO_129,
           COALESCE(G.TOTAL_THEO, 0)                           AS THEO_MORNING,
           COALESCE(N.TOTAL_THEO, 0)                           AS THEO_NOW
    FROM KINDS K
    LEFT JOIN DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_BEFORE B
           ON B.GUEST_UNIQUE_ID = K.GUEST_UNIQUE_ID
          AND B.GUEST_ACTIVITY_DATE = K.BUSINESS_DT
          AND B.TRIP_TYPE = K.TRIP_TYPE
    LEFT JOIN MORNING G
           ON G.GUEST_UNIQUE_ID = K.GUEST_UNIQUE_ID
          AND G.GUEST_ACTIVITY_DATE = K.BUSINESS_DT
          AND G.TRIP_TYPE = K.TRIP_TYPE
    LEFT JOIN NOW_ROWS N
           ON N.GUEST_UNIQUE_ID = K.GUEST_UNIQUE_ID
          AND N.GUEST_ACTIVITY_DATE = K.BUSINESS_DT
          AND N.TRIP_TYPE = K.TRIP_TYPE
)
SELECT BATCH_NBR,
       TRIP_TYPE,
       COUNT(*)                                                            AS GUEST_DAYS,
       COUNT_IF(CW_NOW < CW_129 - 0.01)                                    AS LOWER_THAN_ON_12_9,
       COUNT_IF(CW_NOW < CW_129 - 0.01 AND CW_MORNING < CW_129 - 0.01)     AS ALREADY_LOWER_BEFORE_THE_CALL,
       COUNT_IF(CW_NOW < CW_MORNING - 0.01)                                AS WENT_LOWER_AFTER_THE_CALL,
       COUNT_IF(ABS(THEO_MORNING - THEO_129) >= 0.01)                      AS THEO_MOVED_BEFORE_THE_CALL,
       ROUND(SUM(CW_129))                                                  AS COMP_WORTH_ON_12_9,
       ROUND(SUM(CW_MORNING))                                              AS COMP_WORTH_BEFORE_THE_CALL,
       ROUND(SUM(CW_NOW))                                                  AS COMP_WORTH_NOW,
       ROUND(SUM(THEO_MORNING))                                            AS THEO_BEFORE_THE_CALL,
       ROUND(SUM(THEO_NOW))                                                AS THEO_NOW
FROM PAIRED
GROUP BY 1, 2
ORDER BY 1, 2;

-- M4. The live links on retired trips across WCL, the 42,685 ratings of F3: by kind of retired trip
--     and the day that trip was retired. Trips retired before 12/7 share one line per kind.
--       RATINGS_ON_THE_LIST      how many of those ratings are in batch 0 or 1 of the replay list
--       LINKS_WRITTEN_THAT_DAY   links written on the day their trip was retired, as the pilot's was
--     A rating can sit on more than one retired trip, so RATINGS adds up to more than F3's figure.
--     What I am looking for: are nearly all of them on trips retired on 12/13, the day of the replay?
--     If the days before it hold only a few hundred, the pipeline clears these links itself, and F3
--     run again on Monday morning should show the 42,685 falling.
--     Like F3, this reads every WCL link written since 11/11, so give it a few minutes.
WITH LEFT_BEHIND AS (
    SELECT D.TRANSACTION_TABLE_SK                              AS SK,
           D.TRIP_MASTER_ID,
           COALESCE(M.TRIP_TYPE, 'no trip row')                AS RETIRED_TRIP_KIND,
           M.UPDATED_DTTM                                      AS RETIRED_AT,
           D.CREATED_DTTM                                      AS LINK_WRITTEN_AT
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    LEFT JOIN DAAS_PROD.DAAS_CORE.TRIP_MASTER M
           ON M.TRIP_MASTER_ID = D.TRIP_MASTER_ID
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.DELETE_IND = 'N'
      AND D.PROPERTY_CD = 'WCL'
      AND D.CREATED_DTTM >= '2026-11-11'
      AND IFNULL(M.DELETE_IND, 'Y') <> 'N'
),
ON_THE_LIST AS (
    SELECT DISTINCT RATINGS_FACT_SK
    FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY
    WHERE BATCH_NBR IN (0, 1)
)
SELECT X.RETIRED_TRIP_KIND,
       CASE WHEN X.RETIRED_AT IS NULL THEN 'no trip row'
            WHEN X.RETIRED_AT >= '2026-12-07' THEN TO_CHAR(X.RETIRED_AT::DATE, 'YYYY-MM-DD')
            ELSE 'before 12/07'
       END                                                                 AS TRIP_RETIRED_ON,
       COUNT(*)                                                            AS LINKS,
       COUNT(DISTINCT X.TRIP_MASTER_ID)                                    AS RETIRED_TRIPS,
       COUNT(DISTINCT X.SK)                                                AS RATINGS,
       COUNT(DISTINCT IFF(L.RATINGS_FACT_SK IS NOT NULL, X.SK, NULL))      AS RATINGS_ON_THE_LIST,
       COUNT_IF(X.LINK_WRITTEN_AT::DATE = X.RETIRED_AT::DATE)              AS LINKS_WRITTEN_THAT_DAY
FROM LEFT_BEHIND X
LEFT JOIN ON_THE_LIST L
       ON L.RATINGS_FACT_SK = X.SK
GROUP BY 1, 2
ORDER BY 2, 1;

-- M5. The text of the step that works out comp worth. One line. Copy the PROCEDURE_DEFINITION cell
--     into the results file: it is about 17,000 characters. TEXT_LENGTH should be 17312, as it was on
--     11/27. If the file is easier to reach in the repo, send me that instead.
SELECT PROCEDURE_SCHEMA,
       PROCEDURE_NAME,
       ARGUMENT_SIGNATURE,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)                AS TEXT_LENGTH,
       MD5(PROCEDURE_DEFINITION)                   AS TEXT_MD5,
       PROCEDURE_DEFINITION
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG = 'DAAS_PROD'
  AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_COMP_WORTH_LOAD_PROC'
  AND DELETED IS NULL;
