/* ==========================================================================================
   DAASI-3940  RATINGS_FACT_VW variances: the evidence, in four statements

   Read-only: nothing is changed. Run in PROD. Statements 3 and 4 read large tables and may
   take a few minutes.

   WHAT HAPPENED, IN SHORT
     The casino system sends a hand-paid jackpot record through the slot ratings loader a
     second time when it clears the record out, about three months after the day of play
     (much later at two properties). The loader normally finds the row it already has and
     updates it. For one week in November it compared the record's key exactly, could not
     find the older rows, and added those records as new rows beside the originals.
     The new rows went onto the guests' trips as they were loaded. The original rows were
     later removed from the ratings table, but their trip records stayed in place for two
     more weeks. Until those trip records were marked deleted, the trips and the daily
     activity summary, which is built from trips, counted those jackpots twice.

   WORDS USED
     Actual     what the casino really won or lost on the play. A jackpot is money paid out,
                so it is a negative number.
     Late       a row loaded on or after 2026-10-31 and more than 30 days after its business
                day.
     Trip record   the row that puts one rating on one of a guest's trips. A rating usually
                has three: one each for the property, market and enterprise trip.

   THE FOUR STATEMENTS
     1  The loader's matching rule, day by day                     (the cause)
     2  The late jackpot rows in the view, and whether any is in the view twice
     3  When the late rows went onto trips, and when the removed rows came off
     4  The daily activity summary beside the ratings view, at every property   (today)
   ========================================================================================== */


-- ------------------------------------------------------------------------------------------
-- 1. HOW DID THE SLOT RATINGS LOADER MATCH RECORDS, DAY BY DAY?
--    Reads the loader's MERGE statements back from the account's query history for Nov 9 to
--    20 and says which comparison each one used.
--      ignores blanks in the key    the key is compared with blanks and tabs taken out.
--      compares the key exactly     the key is compared as it is written.
--    Rows loaded before the middle of September hold part of the key padded with blanks, and
--    records now arrive with it trimmed. An exact comparison cannot find those rows, so on a
--    day marked "compares the key exactly" a record for one of them goes in as a new row.
--    Read it as: the lines marked "compares the key exactly" are the week in question, and
--    ROWS_UPDATED falls to a fraction of its usual level a couple of days into it.
-- ------------------------------------------------------------------------------------------
SELECT START_TIME::DATE                                                              AS RUN_DAY,
       CASE WHEN REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' ')
                     ILIKE '%SRC ON FACT.TRANSACTION_NBR = SRC.TRANSACTION_NBR%'
            THEN 'compares the key exactly'
            WHEN REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' ')
                     ILIKE '%SRC ON REPLACE(REPLACE(FACT.TRANSACTION_NBR%'
            THEN 'ignores blanks in the key'
            ELSE 'some other way'
       END                                                                           AS HOW_IT_MATCHED,
       COUNT(*)                                                                      AS RUNS,
       MIN(START_TIME)                                                               AS FIRST_RUN,
       MAX(START_TIME)                                                               AS LAST_RUN,
       SUM(ROWS_INSERTED)                                                            AS ROWS_INSERTED,
       SUM(ROWS_UPDATED)                                                             AS ROWS_UPDATED
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= '2026-11-09'
  AND START_TIME <  '2026-11-21'
  AND QUERY_TYPE = 'MERGE'
  AND QUERY_TEXT ILIKE '%HETCMS_SLOT_RATINGS_FACT_TMP%'
  AND COALESCE(DATABASE_NAME, 'DAAS_PROD') = 'DAAS_PROD'
  AND UPPER(EXECUTION_STATUS) = 'SUCCESS'
GROUP BY 1, 2
ORDER BY FIRST_RUN;


-- ------------------------------------------------------------------------------------------
-- 2. THE JACKPOT ROWS LOADED LATE: HOW MANY, WHEN, AND IS ANY STILL IN THE VIEW TWICE?
--    Live jackpot rows in the view that were loaded late, for August 2026 at every property
--    but WCL and for February 2024 at PLV and BLV. One line for each month.
--      JACKPOT_ROWS_LOADED_LATE and ACTUAL   the size of what was added.
--      LOADED_IN_THAT_WEEK       how many were loaded in the stretch for which statement 1
--                                shows the exact comparison.
--      STILL_IN_THE_VIEW_TWICE   how many have a second live row for the same play (the same
--                                loader key at the same property).
--    Read it as: STILL_IN_THE_VIEW_TWICE = 0 means the view counts each of them once today.
-- ------------------------------------------------------------------------------------------
WITH V AS (
    SELECT PROPERTY_CD,
           BUSINESS_DT,
           CREATED_DTTM,
           WIN_LOSS_AMT,
           IFF(    CREATED_DTTM >= '2026-10-31'
               AND DATEDIFF('day', BUSINESS_DT, CREATED_DTTM) > 30
               AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%'), 1, 0)     AS LATE_JACKPOT,
           COUNT(*) OVER (PARTITION BY PROPERTY_CD,
                                       REPLACE(REPLACE(TRANSACTION_NBR, ' ', ''), CHAR(9), '')) AS LIVE_ROWS_FOR_THIS_PLAY
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
    WHERE (    BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
           OR (PROPERTY_CD IN ('PLV', 'BLV') AND BUSINESS_DT BETWEEN '2024-02-01' AND '2024-02-29'))
      AND PROPERTY_CD <> 'WCL'
      AND COALESCE(DELETE_IND, 'N') <> 'Y'
)
SELECT TO_CHAR(DATE_TRUNC('MONTH', BUSINESS_DT), 'YYYY-MM')                AS BUSINESS_MONTH,
       COUNT(DISTINCT PROPERTY_CD)                                         AS PROPERTIES,
       COUNT(*)                                                            AS JACKPOT_ROWS_LOADED_LATE,
       SUM(WIN_LOSS_AMT)                                                   AS ACTUAL,
       COUNT_IF(    CREATED_DTTM >= '2026-11-11 09:30:00'
                AND CREATED_DTTM <  '2026-11-18 11:15:00')                 AS LOADED_IN_THAT_WEEK,
       COUNT_IF(LIVE_ROWS_FOR_THIS_PLAY > 1)                               AS STILL_IN_THE_VIEW_TWICE
FROM V
WHERE LATE_JACKPOT = 1
GROUP BY 1
ORDER BY 1;


-- ------------------------------------------------------------------------------------------
-- 3. WHEN DID THE LATE ROWS GO ONTO TRIPS, AND WHEN DID THE REMOVED ROWS COME OFF?
--    August 2026, every property but WCL. One line for each day on which either happened.
--      LATE_ROWS_PUT_ON_TRIPS         late jackpot rows, by the day each was first put on a
--                                     trip.
--      REMOVED_ROWS_TAKEN_OFF_TRIPS   ratings that trip records point at and the ratings
--                                     table no longer holds, by the day their trip records
--                                     were marked deleted.
--    Read it as: from the days in the first column until the day in the second, the trips
--    held both the original and the late copy of those jackpots.
-- ------------------------------------------------------------------------------------------
WITH LATE_ROWS AS (
    SELECT RF.RATINGS_FACT_SK,
           MIN(TD.CREATED_DTTM)::DATE                                         AS DAY
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT RF
    JOIN DAAS_PROD.DAAS_CORE.TRIP_DETAIL TD
      ON TD.TRANSACTION_TABLE = 'RATINGS_FACT'
     AND TD.TRANSACTION_TABLE_SK = RF.RATINGS_FACT_SK
     AND TD.BUSINESS_START_DT BETWEEN '2026-07-25' AND '2026-09-07'
    WHERE RF.BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
      AND RF.PROPERTY_CD <> 'WCL'
      AND COALESCE(RF.DELETE_IND, 'N') <> 'Y'
      AND (RF.USER_INITIAL ILIKE '%JACKPOT%' OR RF.USER_INITIAL ILIKE 'JPADJ%')
      AND RF.CREATED_DTTM >= '2026-10-31'
      AND DATEDIFF('day', RF.BUSINESS_DT, RF.CREATED_DTTM) > 30
    GROUP BY RF.RATINGS_FACT_SK
),
REMOVED_ROWS AS (
    SELECT TD.TRANSACTION_TABLE_SK,
           MAX(TD.UPDATED_DTTM)::DATE                                         AS DAY
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL TD
    LEFT JOIN DAAS_PROD.DAAS_CORE.RATINGS_FACT RF
           ON RF.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
          AND RF.BUSINESS_DT BETWEEN '2026-07-18' AND '2026-09-14'
    WHERE TD.TRANSACTION_TABLE = 'RATINGS_FACT'
      AND TD.BUSINESS_START_DT BETWEEN '2026-08-01' AND '2026-08-31'
      AND TD.PROPERTY_CD <> 'WCL'
      AND RF.RATINGS_FACT_SK IS NULL
    GROUP BY TD.TRANSACTION_TABLE_SK
    HAVING COUNT_IF(COALESCE(TD.DELETE_IND, 'N') <> 'Y') = 0
)
SELECT DAY,
       SUM(LATE_ROW)                                                          AS LATE_ROWS_PUT_ON_TRIPS,
       SUM(REMOVED_ROW)                                                       AS REMOVED_ROWS_TAKEN_OFF_TRIPS
FROM (
    SELECT DAY, 1 AS LATE_ROW, 0 AS REMOVED_ROW FROM LATE_ROWS
    UNION ALL
    SELECT DAY, 0 AS LATE_ROW, 1 AS REMOVED_ROW FROM REMOVED_ROWS
) X
GROUP BY DAY
ORDER BY DAY;


-- ------------------------------------------------------------------------------------------
-- 4. IS THE DAILY ACTIVITY SUMMARY RIGHT AT EVERY PROPERTY TODAY?
--    Slot Actual from the ratings view beside slot Actual in the daily activity summary, for
--    August 2026 at every property but WCL and for February 2024 at PLV and BLV. One line
--    for each property and month, the largest shortfall in the daily summary first.
--      DAILY_MINUS_RATINGS       the daily summary minus the ratings view.
--      LATE_JACKPOTS             the late jackpot rows, as the ratings view holds them.
--      SHARE_OF_LATE_JACKPOTS    DAILY_MINUS_RATINGS as a share of LATE_JACKPOTS.
--    Read it as: a share near 0.00 means the two agree and each jackpot is counted once. A
--    share near 1.00 would mean that property's daily summary still counts them twice.
-- ------------------------------------------------------------------------------------------
WITH R AS (
    SELECT TO_CHAR(BUSINESS_DT, 'YYYY-MM')                                          AS BUSINESS_MONTH,
           PROPERTY_CD,
           SUM(WIN_LOSS_AMT)                                                        AS SLOT_ACTUAL,
           SUM(IFF((USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%')
                   AND CREATED_DTTM >= '2026-10-31'
                   AND DATEDIFF('day', BUSINESS_DT, CREATED_DTTM) > 30,
                   WIN_LOSS_AMT, 0))                                                AS LATE_JACKPOTS
    FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
    WHERE GAME_TYPE_CD = 'S'
      AND COALESCE(DELETE_IND, 'N') <> 'Y'
      AND (   (BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31' AND PROPERTY_CD <> 'WCL')
           OR (BUSINESS_DT BETWEEN '2024-02-01' AND '2024-02-29' AND PROPERTY_CD IN ('PLV', 'BLV')))
    GROUP BY 1, 2
),
D AS (
    SELECT TO_CHAR(GUEST_ACTIVITY_DATE, 'YYYY-MM')                                  AS BUSINESS_MONTH,
           PROPERTY_CD,
           SUM(SLOT_WIN_LOSS_AMT)                                                   AS SLOT_ACTUAL
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DAILY_ACTIVITY_SUMMARY_VW
    WHERE TRIP_TYPE = 'PROPERTY'
      AND (   (GUEST_ACTIVITY_DATE BETWEEN '2026-08-01' AND '2026-08-31' AND PROPERTY_CD <> 'WCL')
           OR (GUEST_ACTIVITY_DATE BETWEEN '2024-02-01' AND '2024-02-29' AND PROPERTY_CD IN ('PLV', 'BLV')))
    GROUP BY 1, 2
)
SELECT COALESCE(R.BUSINESS_MONTH, D.BUSINESS_MONTH)                                 AS BUSINESS_MONTH,
       COALESCE(R.PROPERTY_CD, D.PROPERTY_CD)                                       AS PROPERTY_CD,
       R.SLOT_ACTUAL                                                                AS RATINGS_SLOT_ACTUAL,
       D.SLOT_ACTUAL                                                                AS DAILY_SUMMARY_SLOT_ACTUAL,
       COALESCE(D.SLOT_ACTUAL, 0) - COALESCE(R.SLOT_ACTUAL, 0)                      AS DAILY_MINUS_RATINGS,
       R.LATE_JACKPOTS,
       ROUND((COALESCE(D.SLOT_ACTUAL, 0) - COALESCE(R.SLOT_ACTUAL, 0))
             / NULLIF(R.LATE_JACKPOTS, 0), 2)                                       AS SHARE_OF_LATE_JACKPOTS
FROM R
FULL OUTER JOIN D
       ON D.BUSINESS_MONTH = R.BUSINESS_MONTH
      AND D.PROPERTY_CD = R.PROPERTY_CD
ORDER BY DAILY_MINUS_RATINGS, 1, 2;
