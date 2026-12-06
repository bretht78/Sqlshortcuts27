/* ==========================================================================================
   DAASI-3940  RATINGS_FACT_VW variances - third look                            2026-12-05

   Eight statements. Every one only reads. Nothing is created or changed.
   Run each on its own in PROD (a Large warehouse is plenty) and send the results back as text.
   If one stops on a name it cannot find, or on a permission, send me the error and go on.
   P2, P3 and P4 can take a few minutes each.
   If time is short, the three that matter most are P4, P1 and P3.
   There are no guest numbers and no dollar figures written in this file.

   WORDS USED
     Jackpot row   a separate line the casino system writes for a jackpot paid by hand.
                   Its USER_INITIAL is JACKPOT, JPADJ or JACKPOT - MANUAL.
     Late          first loaded more than 30 days after its business day.
     Loader key    TRANSACTION_NBR with blanks and tabs taken out. It is what the slot
                   ratings loader compares to decide whether it already has a rating.
     MERGE         the statement the loader uses to bring new records in. It compares each
                   record with the rows already in the table, updates the row it finds and
                   inserts a new row when it finds none.

   WHERE THINGS STAND
     1. As the table stands now, each of the jackpots in question is in it once.
     2. The copy it holds is a row the slot ratings loader inserted late, during one week.
        Before and after that week the same kind of record updated the row already there.
     3. The table held those jackpots before that week as well, on earlier rows. Those
        earlier rows are no longer in it.

   WHAT IS NOT KNOWN, AND WHAT EACH CHECK IS FOR
     A. Is any rating still in the table twice, at any property?                       P1
     B. Were the earlier rows in the table alongside the late ones, when did they
        leave, and what took them out?                                         P2, P4, P5
     C. What did the loader do differently during that week?                           P3
     D. What was the feed to BigQuery told?                                            P6
   ========================================================================================== */


-- ------------------------------------------------------------------------------------------
-- P1. IS ANY RATING THAT WAS LOADED LATE STILL IN THE TABLE TWICE?
--     Takes every live slot rating first loaded on or after 9/10 and more than 30 days
--     after its business day, at every property, and looks for a second live row for the
--     same rating two ways:
--       SAME_KEY_TWICE    another row at that property with the same loader key. This is
--                         the loader's own test.
--       SAME_PLAY_TWICE   another row for the same guest, machine, business day, start
--                         time, end time and Actual, whatever its key says.
--     One line for each business month.
--       Both at zero on every line = each of those ratings is in the table once.
--       In the hundreds = second copies are still there, at the properties listed.
--       A handful under SAME_PLAY_TWICE only is the casino system's own repeats.
-- ------------------------------------------------------------------------------------------
WITH LATE AS (
    SELECT RATINGS_FACT_SK,
           PROPERTY_CD,
           BUSINESS_DT,
           GUEST_UNIQUE_ID,
           SLOT_MACHINE_NBR,
           START_TM,
           END_TM,
           WIN_LOSS_AMT,
           REPLACE(REPLACE(TRANSACTION_NBR, ' ', ''), CHAR(9), '')                      AS LOADER_KEY,
           IFF(USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%', 1, 0)     AS IS_JACKPOT
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE GAME_TYPE_CD = 'S'
      AND COALESCE(DELETE_IND, 'N') <> 'Y'
      AND CREATED_DTTM >= '2026-09-10'
      AND DATEDIFF('day', BUSINESS_DT, CREATED_DTTM) > 30
      AND (    BUSINESS_DT BETWEEN '2026-05-01' AND '2026-09-30'
           OR (PROPERTY_CD IN ('PLV', 'BLV') AND BUSINESS_DT BETWEEN '2023-12-01' AND '2024-03-31'))
),
EVERY_ROW AS (
    SELECT RATINGS_FACT_SK,
           PROPERTY_CD,
           BUSINESS_DT,
           GUEST_UNIQUE_ID,
           SLOT_MACHINE_NBR,
           START_TM,
           END_TM,
           WIN_LOSS_AMT,
           REPLACE(REPLACE(TRANSACTION_NBR, ' ', ''), CHAR(9), '')                      AS LOADER_KEY
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE COALESCE(DELETE_IND, 'N') <> 'Y'
      AND (    BUSINESS_DT BETWEEN '2026-05-01' AND '2026-09-30'
           OR (PROPERTY_CD IN ('PLV', 'BLV') AND BUSINESS_DT BETWEEN '2023-12-01' AND '2024-03-31'))
),
SAME_KEY AS (
    SELECT DISTINCT L.RATINGS_FACT_SK
    FROM LATE L
    JOIN EVERY_ROW E
      ON E.PROPERTY_CD = L.PROPERTY_CD
     AND E.LOADER_KEY  = L.LOADER_KEY
     AND E.RATINGS_FACT_SK <> L.RATINGS_FACT_SK
),
SAME_PLAY AS (
    SELECT DISTINCT L.RATINGS_FACT_SK
    FROM LATE L
    JOIN EVERY_ROW E
      ON E.PROPERTY_CD      = L.PROPERTY_CD
     AND E.BUSINESS_DT      = L.BUSINESS_DT
     AND E.GUEST_UNIQUE_ID  = L.GUEST_UNIQUE_ID
     AND E.SLOT_MACHINE_NBR = L.SLOT_MACHINE_NBR
     AND E.START_TM         = L.START_TM
     AND E.END_TM           = L.END_TM
     AND E.WIN_LOSS_AMT     = L.WIN_LOSS_AMT
     AND E.RATINGS_FACT_SK <> L.RATINGS_FACT_SK
),
JUDGED AS (
    SELECT L.BUSINESS_DT,
           L.PROPERTY_CD,
           L.IS_JACKPOT,
           L.WIN_LOSS_AMT,
           IFF(K.RATINGS_FACT_SK IS NOT NULL, 1, 0)                                     AS BY_KEY,
           IFF(P.RATINGS_FACT_SK IS NOT NULL, 1, 0)                                     AS BY_PLAY,
           IFF(K.RATINGS_FACT_SK IS NOT NULL OR P.RATINGS_FACT_SK IS NOT NULL,
               L.PROPERTY_CD, NULL)                                                     AS HOLDING_PROPERTY
    FROM LATE L
    LEFT JOIN SAME_KEY K
           ON K.RATINGS_FACT_SK = L.RATINGS_FACT_SK
    LEFT JOIN SAME_PLAY P
           ON P.RATINGS_FACT_SK = L.RATINGS_FACT_SK
)
SELECT TO_CHAR(DATE_TRUNC('MONTH', BUSINESS_DT), 'YYYY-MM')                                AS BUSINESS_MONTH,
       COUNT(*)                                                                            AS LATE_ROWS,
       SUM(IS_JACKPOT)                                                                     AS LATE_JACKPOT_ROWS,
       SUM(WIN_LOSS_AMT)                                                                   AS LATE_ACTUAL,
       COUNT(DISTINCT PROPERTY_CD)                                                         AS PROPERTIES,
       SUM(BY_KEY)                                                                         AS SAME_KEY_TWICE,
       SUM(BY_PLAY)                                                                        AS SAME_PLAY_TWICE,
       SUM(IFF(HOLDING_PROPERTY IS NOT NULL, WIN_LOSS_AMT, 0))                             AS ACTUAL_HELD_TWICE,
       LISTAGG(DISTINCT HOLDING_PROPERTY, ', ') WITHIN GROUP (ORDER BY HOLDING_PROPERTY)   AS PROPERTIES_HOLDING_TWO
FROM JUDGED
GROUP BY 1
ORDER BY 1;


-- ------------------------------------------------------------------------------------------
-- P2. DO TRIP ROWS POINT AT RATINGS THAT ARE NO LONGER IN THE TABLE?
--     A trip row keeps the number of the rating it was built from (TRANSACTION_TABLE_SK).
--     The loaders never take a rating out of the table. They only mark it deleted. So a
--     trip row whose rating cannot be found means that rating was removed outright, and
--     the trip row's own dates show when the rating first reached us.
--     Looks at business days Jun 5 to 22, Jul 7 to 22 and Aug 7 to 22 at every property,
--     and Feb 7 to 24, 2024 at PLV and BLV. One line for each business month and property
--     that has any.
--       RATINGS_GONE            ratings that trip rows point at and the table no longer
--                               holds.
--       TRIP_ROWS               the trip rows that point at them. One rating can have up
--                               to three, one for each kind of trip.
--       TRIP_ROWS_STILL_LIVE    of those, the ones not marked deleted.
--       TRIP_ROWS_FIRST_MADE and TRIP_ROWS_LAST_MADE   when those trip rows were written.
--     July is there for comparison. Nothing was loaded late onto July, so its lines show
--     how many ratings go missing in an ordinary month. August and June well above July =
--     the earlier rows were in the table and were then removed outright.
-- ------------------------------------------------------------------------------------------
WITH F AS (
    SELECT RATINGS_FACT_SK
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE BUSINESS_DT BETWEEN '2026-05-29' AND '2026-08-29'
       OR (PROPERTY_CD IN ('PLV', 'BLV') AND BUSINESS_DT BETWEEN '2024-01-31' AND '2024-03-02')
)
SELECT TO_CHAR(DATE_TRUNC('MONTH', TD.BUSINESS_START_DT), 'YYYY-MM')      AS BUSINESS_MONTH,
       TD.PROPERTY_CD,
       COUNT(DISTINCT TD.TRANSACTION_TABLE_SK)                            AS RATINGS_GONE,
       COUNT(*)                                                           AS TRIP_ROWS,
       COUNT_IF(COALESCE(TD.DELETE_IND, 'N') <> 'Y')                      AS TRIP_ROWS_STILL_LIVE,
       MIN(TD.BUSINESS_START_DT)                                          AS FIRST_DAY,
       MAX(TD.BUSINESS_START_DT)                                          AS LAST_DAY,
       MIN(TD.CREATED_DTTM)                                               AS TRIP_ROWS_FIRST_MADE,
       MAX(TD.CREATED_DTTM)                                               AS TRIP_ROWS_LAST_MADE,
       MAX(TD.UPDATED_DTTM)                                               AS TRIP_ROWS_LAST_CHANGED
FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL TD
LEFT JOIN F
       ON F.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
WHERE TD.TRANSACTION_TABLE = 'RATINGS_FACT'
  AND (    TD.BUSINESS_START_DT BETWEEN '2026-06-05' AND '2026-06-22'
       OR  TD.BUSINESS_START_DT BETWEEN '2026-07-07' AND '2026-07-22'
       OR  TD.BUSINESS_START_DT BETWEEN '2026-08-07' AND '2026-08-22'
       OR (TD.PROPERTY_CD IN ('PLV', 'BLV') AND TD.BUSINESS_START_DT BETWEEN '2024-02-07' AND '2024-02-24'))
  AND F.RATINGS_FACT_SK IS NULL
GROUP BY 1, 2
ORDER BY 1, RATINGS_GONE DESC;


-- ------------------------------------------------------------------------------------------
-- P3. WHAT DID THE SLOT RATINGS LOADER RUN, DAY BY DAY?
--     Reads the loader's own statements back from the account's query history for Sep 8
--     to 23 and Nov 8 to 20. One line for each day, kind of statement and wording.
--       WHAT_IT_RAN   for a MERGE, the statement up to its first WHEN. That is the part
--                     that says how a new record is matched to a row already in the table.
--                     For anything else, the first 90 characters. Dates are shown as
--                     yyyy-mm-dd and long numbers as #, so that like runs fall on one line.
--       The wording changing from one day to the next = the loader was redeployed that day.
--       ROWS_INSERTED up and ROWS_UPDATED down on some days = records that were not
--         matched and went in as new rows.
--       A DELETE line = the loader itself took rows out.
-- ------------------------------------------------------------------------------------------
WITH Q AS (
    SELECT START_TIME,
           QUERY_TYPE,
           ROWS_INSERTED,
           ROWS_UPDATED,
           ROWS_DELETED,
           TRIM(REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' '))      AS ONE_LINE
    FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
    WHERE (   START_TIME BETWEEN '2026-09-08' AND '2026-09-24'
           OR START_TIME BETWEEN '2026-11-08' AND '2026-11-21')
      AND QUERY_TYPE IN ('MERGE', 'INSERT', 'UPDATE', 'DELETE')
      AND UPPER(EXECUTION_STATUS) = 'SUCCESS'
      AND (   QUERY_TAG LIKE '%HETCMS_SLOT_RATINGS_FACT_LOAD_PROC'
           OR QUERY_TEXT ILIKE '%HETCMS_SLOT_RATINGS_FACT_TMP%')
)
SELECT START_TIME::DATE                                                      AS RUN_DAY,
       QUERY_TYPE,
       REGEXP_REPLACE(
           REGEXP_REPLACE(
               IFF(QUERY_TYPE = 'MERGE' AND POSITION(' WHEN ' IN UPPER(ONE_LINE)) > 0,
                   LEFT(ONE_LINE, POSITION(' WHEN ' IN UPPER(ONE_LINE)) - 1),
                   LEFT(ONE_LINE, 90)),
               '[0-9]{4}-[0-9]{2}-[0-9]{2}', 'yyyy-mm-dd'),
           '[0-9]{5,}', '#')                                                 AS WHAT_IT_RAN,
       COUNT(*)                                                              AS RUNS,
       SUM(ROWS_INSERTED)                                                    AS ROWS_INSERTED,
       SUM(ROWS_UPDATED)                                                     AS ROWS_UPDATED,
       SUM(ROWS_DELETED)                                                     AS ROWS_DELETED,
       MIN(START_TIME)                                                       AS FIRST_RUN,
       MAX(START_TIME)                                                       AS LAST_RUN
FROM Q
GROUP BY 1, 2, 3
ORDER BY 1, FIRST_RUN;


-- ------------------------------------------------------------------------------------------
-- P4. WHAT TOOK ROWS OUT OF THE TABLE, AND WHEN?
--     Every statement since 9/10 that removed rows from a table named RATINGS_FACT (a
--     DELETE, or a MERGE with a delete in it), and every statement that emptied, rebuilt,
--     altered or dropped such a table. Summed by day, database, user, role and kind of
--     statement.
--       DATABASE_NAME   the database the session was in. The name RATINGS_FACT is matched
--                       in any database, so lines for UAT or DEV may show. ONE_STATEMENT
--                       says which table was meant.
--       ONE_TAG         the label the statement ran under. A stored procedure signs its
--                       work there.
--       No PROD lines = nothing took rows out by any of these routes.
-- ------------------------------------------------------------------------------------------
SELECT START_TIME::DATE                                                AS CHANGE_DAY,
       DATABASE_NAME,
       USER_NAME,
       ROLE_NAME,
       QUERY_TYPE,
       COUNT(*)                                                        AS STATEMENTS,
       SUM(ROWS_DELETED)                                               AS ROWS_DELETED,
       MIN(START_TIME)                                                 AS FIRST_ONE,
       MAX(START_TIME)                                                 AS LAST_ONE,
       MAX(QUERY_TAG)                                                  AS ONE_TAG,
       MIN(LEFT(TRIM(REGEXP_REPLACE(QUERY_TEXT, '\\s+', ' ')), 400))   AS ONE_STATEMENT
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= '2026-09-10'
  AND UPPER(EXECUTION_STATUS) = 'SUCCESS'
  AND (   (QUERY_TYPE IN ('DELETE', 'MERGE') AND ROWS_DELETED > 0)
       OR  QUERY_TYPE NOT IN ('SELECT', 'INSERT', 'UPDATE', 'DELETE', 'MERGE', 'CALL', 'ALTER_SESSION', 'USE',
                              'BEGIN_TRANSACTION', 'COMMIT', 'ROLLBACK', 'SHOW', 'DESCRIBE', 'SET', 'UNSET',
                              'COPY', 'UNLOAD', 'EXPLAIN', 'GRANT', 'REVOKE'))
  AND REGEXP_LIKE(QUERY_TEXT,
                     '^.*(DELETE\\s+FROM|MERGE\\s+INTO|TRUNCATE(\\s+TABLE)?(\\s+IF\\s+EXISTS)?'
                  || '|CREATE(\\s+OR\\s+REPLACE)?(\\s+TRANSIENT)?\\s+TABLE(\\s+IF\\s+NOT\\s+EXISTS)?'
                  || '|ALTER\\s+TABLE(\\s+IF\\s+EXISTS)?|(UN)?DROP\\s+TABLE(\\s+IF\\s+EXISTS)?)'
                  || '\\s+("?[A-Za-z0-9_]+"?\\.){0,2}"?RATINGS_FACT"?([^_A-Za-z0-9].*)?$',
                  'is')
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, FIRST_ONE;


-- ------------------------------------------------------------------------------------------
-- P5. HOW FAR BACK CAN THE TABLE BE READ, AND WHAT DID IT HOLD AT THE START OF 12/2?
--     The first statement shows the table's settings. retention_time is the number of days
--     the table can be read as it used to be. created_on is when the table itself was
--     made. A recent date there means it was rebuilt.
--     The second reads CAC's jackpot rows for Aug 13 to 18 as the table stood at the start
--     of 12/2. If that is further back than retention_time allows it stops with an error,
--     and that is an answer too.
--       LOADED_AT_THE_TIME in the hundreds = the earlier rows were still in the table
--         then, alongside the late ones.
--       LOADED_AT_THE_TIME close to nothing = they were already gone by then.
-- ------------------------------------------------------------------------------------------
SHOW TABLES LIKE 'RATINGS_FACT' IN SCHEMA DAAS_PROD.DAAS_CORE;

SELECT COUNT(*)                                        AS JACKPOT_ROWS,
       COUNT_IF(CREATED_DTTM <  '2026-10-31')          AS LOADED_AT_THE_TIME,
       COUNT_IF(CREATED_DTTM >= '2026-10-31')          AS LOADED_LATE,
       SUM(WIN_LOSS_AMT)                               AS ACTUAL
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT AT (TIMESTAMP => '2026-12-02 00:00:00'::TIMESTAMP_LTZ)
WHERE PROPERTY_CD = 'CAC'
  AND BUSINESS_DT BETWEEN '2026-08-13' AND '2026-08-18'
  AND COALESCE(DELETE_IND, 'N') <> 'Y'
  AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%');


-- ------------------------------------------------------------------------------------------
-- P6. WHAT WAS THE FEED TO BIGQUERY TOLD?
--     RATINGS_FACT_DELTA_PROC compares the table with itself as of its last run and writes
--     what changed to a delta table, marking each row I (new), U (changed) or D (gone).
--     The first statement shows when it last ran. The second shows what the delta table
--     holds for CAC's jackpot rows on Aug 13 to 18.
--       D, loaded at the time, SAME_RATING_UNDER_ANOTHER_MARK = no
--            an earlier row the feed reported as gone, with nothing put in its place
--            under the same number. That is a removal.
--       D and I for the same rating (SAME_RATING_UNDER_ANOTHER_MARK = yes)
--            a row whose key was rewritten in place. The feed reports that as the old
--            row gone and a new one arrived.
--       I, loaded late
--            the late rows.
--       No D lines that were loaded at the time = either the feed never reported the
--         earlier rows as gone, or the delta table is emptied once BigQuery has read it.
-- ------------------------------------------------------------------------------------------
SELECT *
FROM DAAS_PROD_SELF_SERVICE_STRATEGIC_ANALYTICS.DAAS_STRATEGIC_ANALYTICS.DAAS_DELTA_CDC
WHERE DELTA_PROCESS = 'RATINGS_FACT';

WITH D AS (
    SELECT DML_CODE,
           CREATED_DTTM,
           UPDATED_DTTM,
           WIN_LOSS_AMT,
           MIN(DML_CODE) OVER (PARTITION BY RATINGS_FACT_SK)      AS FIRST_MARK,
           MAX(DML_CODE) OVER (PARTITION BY RATINGS_FACT_SK)      AS LAST_MARK
    FROM DAAS_PROD_SELF_SERVICE_STRATEGIC_ANALYTICS.DAAS_STRATEGIC_ANALYTICS.RATINGS_FACT_DELTA
    WHERE PROPERTY_CD = 'CAC'
      AND BUSINESS_DT BETWEEN '2026-08-13' AND '2026-08-18'
      AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%')
)
SELECT DML_CODE,
       IFF(CREATED_DTTM >= '2026-10-31', '2 late', '1 at the time')      AS LOADED,
       IFF(FIRST_MARK <> LAST_MARK, 'yes', 'no')                         AS SAME_RATING_UNDER_ANOTHER_MARK,
       COUNT(*)                                                          AS ROW_CNT,
       SUM(WIN_LOSS_AMT)                                                 AS ACTUAL,
       MIN(UPDATED_DTTM)                                                 AS FIRST_UPDATED,
       MAX(UPDATED_DTTM)                                                 AS LAST_UPDATED
FROM D
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;
