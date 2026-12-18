-- ==========================================================================================
-- DAASI-2938  GUEST_AIRPORT_MILEAGE_DIM delta feed for EDS
-- RECON, 2026-12-07.  Nine queries. Every one only reads; nothing is created or changed.
-- ==========================================================================================
-- Run them in order under your usual role and paste the results into the text file as
-- before. If one stops with an error, paste the error and carry on with the next.
--
--   A. The source table           1 columns   2 one-line picture   3 day by day
--                                 4 what writes to it
--   B. The view                   5 its SQL (the "view logic" the ticket asks for)
--   C. The delta feeds we have    6 tables   7 last-run bookmarks   8 procedures   9 tasks
--
-- Queries 4, 8 and 9 read Snowflake's account history, which can run a few hours behind.
-- That does not matter for what they are asked here.
-- ==========================================================================================


-- ==========================================================================================
-- A. THE SOURCE TABLE
-- ==========================================================================================

-- ------------------------------------------------------------------------------------------
-- 1. WHAT ARE THE SOURCE TABLE'S COLUMNS?
--    The build draft was typed from a photo of the table's DDL. This list lets me check
--    every column name and type against it before anything is deployed.
-- ------------------------------------------------------------------------------------------
SELECT ORDINAL_POSITION,
       COLUMN_NAME,
       DATA_TYPE,
       CHARACTER_MAXIMUM_LENGTH,
       NUMERIC_PRECISION,
       NUMERIC_SCALE,
       DATETIME_PRECISION
FROM DAAS_PROD.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA = 'DAAS_CORE'
  AND TABLE_NAME = 'GUEST_AIRPORT_MILEAGE_DIM'
ORDER BY ORDINAL_POSITION;


-- ------------------------------------------------------------------------------------------
-- 2. THE SOURCE TABLE IN ONE LINE
--    One pass over the whole table. On a small warehouse it may take a minute or two.
--      TOTAL_ROWS              how big the table is.
--      NO_UPDATED_DT           rows with an empty UPDATED_DT. The feed picks rows by
--                              UPDATED_DT, so a row counted here would never be sent.
--                              This should be 0.
--      CHANGED_AFTER_CREATION  rows whose UPDATED_DT is later than their CREATED_DT. The
--                              ticket says "all inserts". 0 agrees with that. A large
--                              number means rows are also changed in place.
--      MARK_I, MARK_U, MARK_D  the table's own LAST_DML_CD marks: new, changed, deleted.
--      FLAGGED_DELETED         rows with DELETE_IND = 'Y'. A delete done this way is one
--                              the feed can see, because the row is still there to send.
--      CITIES_SEEN             roughly how many different GUEST_CITY values your role is
--                              shown. 0 or 1 means your role is shown a masked stand-in
--                              and not the real cities, which matters when we test.
--      LAST_UPDATED against NOW_SESSION and NOW_UTC
--                              shows which clock UPDATED_DT is written in.
-- ------------------------------------------------------------------------------------------
SELECT COUNT(*)                                                           AS TOTAL_ROWS,
       COUNT_IF(UPDATED_DT IS NULL)                                       AS NO_UPDATED_DT,
       COUNT_IF(UPDATED_DT > CREATED_DT)                                  AS CHANGED_AFTER_CREATION,
       COUNT_IF(LAST_DML_CD = 'I')                                        AS MARK_I,
       COUNT_IF(LAST_DML_CD = 'U')                                        AS MARK_U,
       COUNT_IF(LAST_DML_CD = 'D')                                        AS MARK_D,
       COUNT_IF(LAST_DML_CD IS NULL OR LAST_DML_CD NOT IN ('I', 'U', 'D')) AS MARK_OTHER,
       COUNT_IF(DELETE_IND = 'Y')                                         AS FLAGGED_DELETED,
       APPROX_COUNT_DISTINCT(GUEST_CITY)                                  AS CITIES_SEEN,
       MIN(CREATED_DT)                                                    AS FIRST_CREATED,
       MAX(CREATED_DT)                                                    AS LAST_CREATED,
       MIN(UPDATED_DT)                                                    AS FIRST_UPDATED,
       MAX(UPDATED_DT)                                                    AS LAST_UPDATED,
       CURRENT_TIMESTAMP()::TIMESTAMP_NTZ                                 AS NOW_SESSION,
       SYSDATE()                                                          AS NOW_UTC
FROM DAAS_PROD.DAAS_CORE.GUEST_AIRPORT_MILEAGE_DIM;


-- ------------------------------------------------------------------------------------------
-- 3. THE LAST 30 DAYS, DAY BY DAY
--    One line per day that has rows stamped with that day's UPDATED_DT. This is the size of
--    a day's delta and the time of day the table is loaded.
--      ROWS_STAMPED      rows the feed would send for that day.
--      DIFFERENT_STAMPS  how many different UPDATED_DT values those rows carry. 1 or 2 means
--                        each load stamps all its rows with one time.
--      FIRST_STAMP, LAST_STAMP   the time of day of the earliest and latest stamp.
--      CHANGED_ROWS      rows that day whose UPDATED_DT is later than their CREATED_DT.
--    No lines at all = nothing in the table has been touched for 30 days. LAST_UPDATED in
--    query 2 then says when it last was.
-- ------------------------------------------------------------------------------------------
SELECT TO_CHAR(UPDATED_DT, 'YYYY-MM-DD')         AS UPDATED_DAY,
       COUNT(*)                                  AS ROWS_STAMPED,
       COUNT(DISTINCT UPDATED_DT)                AS DIFFERENT_STAMPS,
       TO_CHAR(MIN(UPDATED_DT), 'HH24:MI:SS')    AS FIRST_STAMP,
       TO_CHAR(MAX(UPDATED_DT), 'HH24:MI:SS')    AS LAST_STAMP,
       COUNT_IF(UPDATED_DT > CREATED_DT)         AS CHANGED_ROWS,
       COUNT_IF(DELETE_IND = 'Y')                AS FLAGGED_DELETED
FROM DAAS_PROD.DAAS_CORE.GUEST_AIRPORT_MILEAGE_DIM
WHERE UPDATED_DT >= DATEADD(DAY, -30, CURRENT_DATE())
GROUP BY 1
ORDER BY 1 DESC;


-- ------------------------------------------------------------------------------------------
-- 4. WHAT HAS WRITTEN TO THE SOURCE TABLE IN THE LAST 30 DAYS?
--    Every successful statement that put rows into the table, changed them, removed them,
--    emptied it or rebuilt it, grouped by kind. This is the check on "all inserts".
--      Only INSERT lines (or MERGE lines with ROWS_UPDATED and ROWS_DELETED at 0)
--            the table is insert-only, as the ticket says.
--      A MERGE or UPDATE line with ROWS_UPDATED above 0
--            rows are changed in place. The feed still sends them, since UPDATED_DT moves,
--            but "mark every row I" needs a second look.
--      A DELETE line with ROWS_DELETED above 0, or a TRUNCATE, DROP or CREATE TABLE line
--            rows are removed outright. A feed that reads UPDATED_DT cannot see that, and
--            the copy downstream would keep rows we no longer have.
--    LAST_SEEN and LAST_SEEN_UTC are the same moment on two clocks. Set against the stamps
--    in query 3 they show which clock UPDATED_DT is written in.
--    ONE_STATEMENT is the start of one of the statements, to show what the loader is.
-- ------------------------------------------------------------------------------------------
SELECT DATABASE_NAME,
       QUERY_TYPE,
       USER_NAME,
       ROLE_NAME,
       COUNT(DISTINCT TO_CHAR(START_TIME, 'YYYY-MM-DD'))                   AS DAYS_SEEN,
       COUNT(*)                                                            AS STATEMENTS,
       SUM(ROWS_INSERTED)                                                  AS ROWS_INSERTED,
       SUM(ROWS_UPDATED)                                                   AS ROWS_UPDATED,
       SUM(ROWS_DELETED)                                                   AS ROWS_DELETED,
       MIN(TO_CHAR(START_TIME, 'HH24:MI'))                                 AS EARLIEST_START,
       MAX(TO_CHAR(END_TIME, 'HH24:MI'))                                   AS LATEST_END,
       TO_CHAR(MAX(START_TIME), 'YYYY-MM-DD HH24:MI')                      AS LAST_SEEN,
       TO_CHAR(CONVERT_TIMEZONE('UTC', MAX(START_TIME)), 'YYYY-MM-DD HH24:MI') AS LAST_SEEN_UTC,
       LEFT(REGEXP_REPLACE(MAX(QUERY_TEXT), '\\s+', ' '), 200)             AS ONE_STATEMENT
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= DATEADD(DAY, -30, CURRENT_TIMESTAMP())
  AND EXECUTION_STATUS = 'SUCCESS'
  AND QUERY_TYPE <> 'SELECT'
  AND QUERY_TEXT ILIKE '%GUEST_AIRPORT_MILEAGE_DIM%'
  AND REGEXP_COUNT(QUERY_TEXT,
             '(INSERT\\s+(OVERWRITE\\s+)?INTO|MERGE\\s+INTO|UPDATE|DELETE\\s+FROM'
          || '|TRUNCATE(\\s+TABLE)?(\\s+IF\\s+EXISTS)?'
          || '|CREATE(\\s+OR\\s+REPLACE)?(\\s+TRANSIENT)?\\s+TABLE(\\s+IF\\s+NOT\\s+EXISTS)?'
          || '|(ALTER|DROP)\\s+TABLE(\\s+IF\\s+EXISTS)?|SWAP\\s+WITH|COPY\\s+INTO)'
          || '\\s+("?[A-Za-z0-9_$]+"?\\.){0,2}"?GUEST_AIRPORT_MILEAGE_DIM"?([^A-Za-z0-9_$]|$)',
             1, 'i') > 0
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;


-- ==========================================================================================
-- B. THE VIEW
-- ==========================================================================================

-- ------------------------------------------------------------------------------------------
-- 5. WHAT IS THE VIEW'S SQL?
--    The second thing the ticket asks for: the logic of the view EDS reads today, so they
--    can build the same view over their own copy. It also shows whether the view leaves
--    out columns or rows (deleted ones, for example), which decides what the feed sends.
-- ------------------------------------------------------------------------------------------
SELECT GET_DDL('VIEW', 'DAAS_PROD.DAAS_CORE_MARKETING_VW.GUEST_AIRPORT_MILEAGE_DIM_VW') AS VIEW_DDL;


-- ==========================================================================================
-- C. THE DELTA FEEDS WE ALREADY HAVE
-- ==========================================================================================

-- ------------------------------------------------------------------------------------------
-- 6. WHICH DELTA TABLES ARE IN THE EDS SCHEMA?
--    The family the new table joins: how they are named, which role owns them, and whether
--    they are still being written to.
--      ROW_COUNT growing large   = rows pile up; nothing empties the table.
--      ROW_COUNT small or 0      = something empties it once it has been read.
--      LAST_ALTERED months old   = that feed is no longer running.
-- ------------------------------------------------------------------------------------------
SELECT TABLE_NAME,
       TABLE_OWNER,
       IS_TRANSIENT,
       ROW_COUNT,
       CREATED,
       LAST_ALTERED
FROM DAAS_PROD_SELF_SERVICE_STRATEGIC_ANALYTICS.INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'DAAS_STRATEGIC_ANALYTICS'
  AND TABLE_NAME ILIKE '%DELTA%'
ORDER BY TABLE_NAME;


-- ------------------------------------------------------------------------------------------
-- 7. WHEN DID EACH DELTA FEED LAST RUN?
--    The whole bookmark table: one line per feed. It shows how the feeds are named in
--    DELTA_PROCESS and which ones are alive. On DAASI-3940 we found the ratings feed had
--    not run since 7/30.
--      DAYS_AGO of 0 or 1 on most lines = the feeds run daily and ours joins a live family.
--      Large DAYS_AGO on every line     = none of them is running. That is a question for
--                                         Greg before we build another.
-- ------------------------------------------------------------------------------------------
SELECT DELTA_PROCESS,
       LAST_RUN_DATE,
       DATEDIFF(DAY, LAST_RUN_DATE, CURRENT_TIMESTAMP()::TIMESTAMP_NTZ) AS DAYS_AGO
FROM DAAS_PROD_SELF_SERVICE_STRATEGIC_ANALYTICS.DAAS_STRATEGIC_ANALYTICS.DAAS_DELTA_CDC
ORDER BY DELTA_PROCESS;


-- ------------------------------------------------------------------------------------------
-- 8. HOW ARE THE EXISTING DELTA PROCEDURES WRITTEN?
--    Every live procedure, in any environment, that reads or writes the bookmark table.
--    Ours should look like its siblings: same schema, same language, same way of moving the
--    bookmark.
--      HOW_IT_FINDS_CHANGES   'compares with its last run' = reads the table as it stood at
--                             the last run and works out what changed (the ratings feed).
--                             'picks rows by a date column' = the way this ticket asks for.
--      PROCEDURE_TEXT         the full text, shown only for the newest DAAS_PROD procedure
--                             of each kind, to keep the result small. Those one or two
--                             texts are what I need most from this query.
-- ------------------------------------------------------------------------------------------
WITH P AS (
    SELECT PROCEDURE_CATALOG,
           PROCEDURE_SCHEMA,
           PROCEDURE_NAME,
           ARGUMENT_SIGNATURE,
           PROCEDURE_LANGUAGE,
           PROCEDURE_OWNER,
           CREATED,
           LAST_ALTERED,
           PROCEDURE_DEFINITION,
           IFF(REGEXP_COUNT(PROCEDURE_DEFINITION,
                 '(AT|BEFORE)\\s*\\(\\s*(TIMESTAMP|OFFSET|STATEMENT)\\s*=>', 1, 'i') > 0,
               'compares with its last run',
               'picks rows by a date column')                              AS HOW_IT_FINDS_CHANGES
    FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
    WHERE DELETED IS NULL
      AND PROCEDURE_DEFINITION ILIKE '%DAAS_DELTA_CDC%'
)
SELECT PROCEDURE_CATALOG,
       PROCEDURE_SCHEMA,
       PROCEDURE_NAME,
       ARGUMENT_SIGNATURE,
       PROCEDURE_LANGUAGE,
       PROCEDURE_OWNER,
       CREATED,
       LAST_ALTERED,
       HOW_IT_FINDS_CHANGES,
       LENGTH(PROCEDURE_DEFINITION)                                        AS TEXT_LENGTH,
       IFF(PROCEDURE_CATALOG = 'DAAS_PROD'
           AND ROW_NUMBER() OVER (PARTITION BY PROCEDURE_CATALOG, HOW_IT_FINDS_CHANGES
                                  ORDER BY CREATED DESC, PROCEDURE_NAME) = 1,
           PROCEDURE_DEFINITION,
           NULL)                                                           AS PROCEDURE_TEXT
FROM P
ORDER BY PROCEDURE_CATALOG, HOW_IT_FINDS_CHANGES, CREATED DESC, PROCEDURE_NAME;


-- ------------------------------------------------------------------------------------------
-- 9. WHICH TASKS RUN THE DELTA PROCEDURES, AND WHEN?
--    The latest saved version of every task whose statement mentions DELTA. It gives the
--    pattern for our task: which schema it sits in, which warehouse it uses, how the
--    schedule is written and at what hour the feeds run.
--      STATE is empty for a task that stands on its own; LAST_COMMITTED_ON and
--      LAST_SUSPENDED_ON then show whether it was last started or stopped.
--    No lines at all = the delta procedures are not run by Snowflake tasks, and we need to
--    find what does run them.
-- ------------------------------------------------------------------------------------------
SELECT DATABASE_NAME,
       SCHEMA_NAME,
       NAME,
       OWNER,
       WAREHOUSE_NAME,
       SCHEDULE,
       STATE,
       PREDECESSORS,
       GRAPH_VERSION_CREATED_ON,
       LAST_COMMITTED_ON,
       LAST_SUSPENDED_ON,
       DEFINITION
FROM SNOWFLAKE.ACCOUNT_USAGE.TASK_VERSIONS
WHERE DEFINITION ILIKE '%DELTA%'
QUALIFY ROW_NUMBER() OVER (PARTITION BY DATABASE_NAME, SCHEMA_NAME, NAME
                           ORDER BY GRAPH_VERSION_CREATED_ON DESC) = 1
ORDER BY DATABASE_NAME, SCHEMA_NAME, NAME;
