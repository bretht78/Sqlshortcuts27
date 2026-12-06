/* ==========================================================================================
   DAASI-3940  RATINGS_FACT_VW variances - proof queries and two follow-ups      2026-12-05

   Six statements. Every one only reads. Nothing is created or changed.
   Run each on its own in PROD (a Large warehouse is plenty) and send the results back as text.
   If one stops on a name it cannot find, or on a permission, send me the error and go on.
   There are no guest numbers and no dollar figures written in this file.

   PART 1, Q1 to Q4, is the proof for the ticket. Each query is short and stands alone.
   PART 2, F1 and F2, is for us and not for the ticket. Run F1 soon: it reads the UAT copy
   of the table, and that copy is replaced from time to time.

   WORDS USED
     Actual        what the casino really won or lost on the play (WIN_LOSS_AMT).
     Theo          what the game's math says the casino should win on it (THEO_WIN_AMT).
     Jackpot row   a separate line the casino system writes for a jackpot paid by hand.
                   Its USER_INITIAL is JACKPOT, JPADJ or JACKPOT - MANUAL.
     Late          first loaded on or after 10/31 and more than 30 days after its business
                   day.
     Loader key    TRANSACTION_NBR with blanks and tabs taken out. It names the play, and
                   it stays the same when a record is loaded a second time. The row number
                   (RATINGS_FACT_SK) does not: a second load gets a new one.
     MERGE         the statement the loader uses to bring records in. It compares each
                   record with the rows already in the table, updates the row it finds and
                   inserts a new row when it finds none.
   ========================================================================================== */


/* ==========================================================================================
   PART 1.  PROOF
   ========================================================================================== */

-- ------------------------------------------------------------------------------------------
-- Q1. HOW DID THE SLOT RATINGS LOADER MATCH RECORDS, DAY BY DAY?
--     Reads the loader's MERGE statements back from the account's query history for Nov 9
--     to 20, in PROD, and says which comparison each one used.
--       ignores blanks in the key    the key is compared with blanks and tabs taken out.
--       compares the key exactly     the key is compared as it is written.
--     Rows loaded before 9/10 hold the user part of the key padded with blanks, and records
--     now arrive with it trimmed. An exact comparison cannot find those rows, so on a day
--     marked "compares the key exactly" a record for one of them goes in as a new row.
--       ROWS_UPDATED falls to a fraction of its usual level a couple of days in, because
--       records that should have updated a row were being inserted.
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
-- Q2. WHAT REMOVED ROWS FROM THE TABLE OUTRIGHT, AND WHEN?
--     Every DELETE on RATINGS_FACT in PROD since 9/10 that removed at least one row, with
--     its query ID so that anyone can open the statement itself and confirm its target.
--     Times show in the session's zone, with the offset.
--       A row removed this way is gone from the table. Nothing is left behind to say so,
--       which is the difference from marking a row deleted (DELETE_IND = 'Y').
-- ------------------------------------------------------------------------------------------
SELECT RAN_AT,
       ROWS_DELETED,
       QUERY_ID,
       LEFT(STATEMENT, 200)                                         AS STATEMENT
FROM (
    SELECT START_TIME                                               AS RAN_AT,
           ROWS_DELETED,
           QUERY_ID,
           TRIM(REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' '))            AS STATEMENT
    FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
    WHERE START_TIME >= '2026-09-10'
      AND QUERY_TYPE = 'DELETE'
      AND ROWS_DELETED > 0
      AND DATABASE_NAME = 'DAAS_PROD'
      AND UPPER(EXECUTION_STATUS) = 'SUCCESS'
)
WHERE STATEMENT ILIKE 'DELETE FROM DAAS_CORE.RATINGS_FACT WHERE %'
   OR STATEMENT ILIKE 'DELETE FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT WHERE %'
ORDER BY RAN_AT;


-- ------------------------------------------------------------------------------------------
-- Q3. THE JACKPOT ROWS LOADED LATE: HOW MANY, WHEN, AND IS ANY STILL IN THE VIEW TWICE?
--     Live jackpot rows in the view that were loaded late, for August 2026 at every
--     property but WCL and for February 2024 at PLV and BLV. One line for each month.
--       JACKPOT_ROWS_LOADED_LATE and ACTUAL   set these beside the difference between the
--                                 two report runs for the same months.
--       LOADED_IN_THAT_WEEK       how many were loaded between 11/11 09:30 and 11/18 11:15,
--                                 the stretch for which Q1 shows the exact comparison. Both
--                                 clocks are taken to be Pacific, the zone the query
--                                 history shows its times in.
--       STILL_IN_THE_VIEW_TWICE   how many have a second live row for the same play (the
--                                 same loader key at the same property). Zero = the view
--                                 counts each of them once.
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
-- Q4. DOES AUGUST LOOK LIKE ITS NEIGHBOURS, WITH THE LATE ROWS AND WITHOUT THEM?
--     Slot play in the view for June to October 2026, every property but WCL. Actual stays
--     close to a steady share of theo from month to month, so that share is the yardstick.
--       ACTUAL_TO_THEO                  the view as it stands.
--       WITHOUT_THE_LATE_JACKPOT_ROWS   the same with the late jackpot rows left out.
--       August in line with the other months in the first column and out of line in the
--       second = the late rows belong in the month, once.
-- ------------------------------------------------------------------------------------------
SELECT TO_CHAR(DATE_TRUNC('MONTH', BUSINESS_DT), 'YYYY-MM')                                  AS BUSINESS_MONTH,
       ROUND(SUM(THEO_WIN_AMT))                                                              AS SLOT_THEO,
       ROUND(SUM(WIN_LOSS_AMT))                                                              AS SLOT_ACTUAL,
       ROUND(SUM(WIN_LOSS_AMT) / NULLIF(SUM(THEO_WIN_AMT), 0), 3)                            AS ACTUAL_TO_THEO,
       ROUND(SUM(IFF(    CREATED_DTTM >= '2026-10-31'
                     AND DATEDIFF('day', BUSINESS_DT, CREATED_DTTM) > 30
                     AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%'),
                     0, WIN_LOSS_AMT)) / NULLIF(SUM(THEO_WIN_AMT), 0), 3)                    AS WITHOUT_THE_LATE_JACKPOT_ROWS
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW
WHERE BUSINESS_DT BETWEEN '2026-06-01' AND '2026-10-31'
  AND GAME_TYPE_CD = 'S'
  AND COALESCE(DELETE_IND, 'N') <> 'Y'
  AND PROPERTY_CD <> 'WCL'
GROUP BY 1
ORDER BY 1;


/* ==========================================================================================
   PART 2.  FOLLOW-UPS (for us, not for the ticket)
   ========================================================================================== */

-- ------------------------------------------------------------------------------------------
-- F1. WHAT EXACTLY WAS REMOVED, AND WHAT DOES PROD HOLD NOW IN ITS PLACE?
--     The UAT copy of the table was taken from PROD before the November removal, so it
--     still holds the rows that were removed. This takes every row that was in that copy
--     and cannot be found in PROD now, for August 2026 at every property but WCL and for
--     Jan 15 to Mar 15, 2024 at PLV and BLV, and looks up what PROD holds for the same
--     play. It can take several minutes.
--       PROPERTY              PLV and BLV on their own lines, every other property together.
--       KIND                  jackpot or other play.
--       WAS_MARKED_DELETED    the removed row's own DELETE_IND.
--       PROD_HOLDS_NOW        1 a live row for the same play
--                             2 only a row marked deleted for the same play
--                             3 nothing for that play
--                             4 the same row after all, under another day or property
--                               (looked up by its row number with no limit on the date).
--       Lines under 1 = an earlier copy was removed and the play is still counted once.
--       Lines under 2 or 3 that were not marked deleted = play that was counted before the
--         removal and is not counted now. THEO and ACTUAL size it.
-- ------------------------------------------------------------------------------------------
WITH CANDIDATE AS (
    SELECT U.RATINGS_FACT_SK,
           U.PROPERTY_CD,
           U.BUSINESS_DT,
           U.THEO_WIN_AMT,
           U.WIN_LOSS_AMT,
           COALESCE(U.DELETE_IND, 'N')                                          AS DELETE_IND,
           IFF(U.USER_INITIAL ILIKE '%JACKPOT%' OR U.USER_INITIAL ILIKE 'JPADJ%',
               'jackpot', 'other play')                                         AS KIND,
           REPLACE(REPLACE(U.TRANSACTION_NBR, ' ', ''), CHAR(9), '')            AS LOADER_KEY
    FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT U
    LEFT JOIN DAAS_PROD.DAAS_CORE.RATINGS_FACT P
           ON P.RATINGS_FACT_SK = U.RATINGS_FACT_SK
          AND (    P.BUSINESS_DT BETWEEN '2026-07-25' AND '2026-09-07'
               OR (P.PROPERTY_CD IN ('PLV', 'BLV') AND P.BUSINESS_DT BETWEEN '2024-01-08' AND '2024-03-22'))
    WHERE (    U.BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
           OR (U.PROPERTY_CD IN ('PLV', 'BLV') AND U.BUSINESS_DT BETWEEN '2024-01-15' AND '2024-03-15'))
      AND U.PROPERTY_CD <> 'WCL'
      AND U.CREATED_DTTM < '2026-11-17 10:00:00'
      AND P.RATINGS_FACT_SK IS NULL
),
ELSEWHERE AS (
    SELECT DISTINCT C.RATINGS_FACT_SK
    FROM CANDIDATE C
    JOIN DAAS_PROD.DAAS_CORE.RATINGS_FACT P
      ON P.RATINGS_FACT_SK = C.RATINGS_FACT_SK
),
SAME_PLAY AS (
    SELECT C.RATINGS_FACT_SK,
           MAX(IFF(COALESCE(P.DELETE_IND, 'N') <> 'Y', 1, 0))                   AS HAS_A_LIVE_ROW
    FROM CANDIDATE C
    JOIN DAAS_PROD.DAAS_CORE.RATINGS_FACT P
      ON P.PROPERTY_CD = C.PROPERTY_CD
     AND P.BUSINESS_DT = C.BUSINESS_DT
     AND REPLACE(REPLACE(P.TRANSACTION_NBR, ' ', ''), CHAR(9), '') = C.LOADER_KEY
    WHERE (    P.BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
           OR (P.PROPERTY_CD IN ('PLV', 'BLV') AND P.BUSINESS_DT BETWEEN '2024-01-15' AND '2024-03-15'))
    GROUP BY 1
)
SELECT TO_CHAR(DATE_TRUNC('MONTH', C.BUSINESS_DT), 'YYYY-MM')                    AS BUSINESS_MONTH,
       IFF(C.PROPERTY_CD IN ('PLV', 'BLV'), C.PROPERTY_CD, 'all others')         AS PROPERTY,
       C.KIND,
       C.DELETE_IND                                                              AS WAS_MARKED_DELETED,
       CASE WHEN E.RATINGS_FACT_SK IS NOT NULL THEN '4 the same row, under another day or property'
            WHEN S.RATINGS_FACT_SK IS NULL     THEN '3 nothing for that play'
            WHEN S.HAS_A_LIVE_ROW = 1          THEN '1 a live row for the same play'
            ELSE                                    '2 only a row marked deleted'
       END                                                                       AS PROD_HOLDS_NOW,
       COUNT(*)                                                                  AS ROWS_REMOVED,
       COUNT(DISTINCT C.PROPERTY_CD)                                             AS PROPERTIES,
       SUM(C.THEO_WIN_AMT)                                                       AS THEO,
       SUM(C.WIN_LOSS_AMT)                                                       AS ACTUAL
FROM CANDIDATE C
LEFT JOIN ELSEWHERE E
       ON E.RATINGS_FACT_SK = C.RATINGS_FACT_SK
LEFT JOIN SAME_PLAY S
       ON S.RATINGS_FACT_SK = C.RATINGS_FACT_SK
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, 2, 3, 4, 5;


-- ------------------------------------------------------------------------------------------
-- F2. THE WHOLE LIST THAT WAS REMOVED IN NOVEMBER, BY BUSINESS MONTH
--     The November removal took its row numbers from a work table. If that table is still
--     there, this sets each row number on it beside the UAT copy and totals the list by
--     what was to be done with the row and by business month. It can take several minutes.
--       The months that show under the action that removes rows are the months a copy of
--       the view made before the removal still has too many rows for.
--       FOUND_IN_THE_UAT_COPY short of ROWS_ON_THE_LIST = the UAT copy has been replaced
--       since, and F1 will have come back empty for the same reason.
-- ------------------------------------------------------------------------------------------
SELECT R.RECOMMENDED_ACTION,
       TO_CHAR(DATE_TRUNC('MONTH', U.BUSINESS_DT), 'YYYY-MM')        AS BUSINESS_MONTH,
       COUNT(*)                                                      AS ROWS_ON_THE_LIST,
       COUNT(DISTINCT R.DELETE_SK)                                   AS ROW_NUMBERS_ON_THE_LIST,
       COUNT(U.RATINGS_FACT_SK)                                      AS FOUND_IN_THE_UAT_COPY,
       COUNT(DISTINCT U.PROPERTY_CD)                                 AS PROPERTIES,
       SUM(U.THEO_WIN_AMT)                                           AS THEO,
       SUM(U.WIN_LOSS_AMT)                                           AS ACTUAL
FROM DAAS_PROD.DAAS_TEMP_WORK.RATINGS_FACT_PRPRDS_DUP_REVIEW R
LEFT JOIN DAAS_UAT.DAAS_CORE.RATINGS_FACT U
       ON U.RATINGS_FACT_SK = R.DELETE_SK
GROUP BY 1, 2
ORDER BY 1, 2;
