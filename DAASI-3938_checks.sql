/* ============================================================================
   DAASI-3938  Add CREATED_BY to DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW

   Every statement here only reads. Nothing is changed.

   PART A  Run now, before the pull request.
   PART B  The three proofs. Run after the UAT deploy, then after the PROD deploy.
   ============================================================================ */


/* ============================ PART A: BEFORE ============================== */

-- A1. Does any other view or dynamic table read this view?
--     One built as SELECT * on top of it stops working when a column is added.
--     Expected: no rows. If rows come back, send them to me before deploying.
SELECT REFERENCING_DATABASE,
       REFERENCING_SCHEMA,
       REFERENCING_OBJECT_NAME,
       REFERENCING_OBJECT_DOMAIN
FROM SNOWFLAKE.ACCOUNT_USAGE.OBJECT_DEPENDENCIES
WHERE REFERENCED_DATABASE IN ('DAAS_PROD', 'DAAS_UAT')
  AND REFERENCED_SCHEMA = 'DAAS_TIBCO_DWS_VW'
  AND REFERENCED_OBJECT_NAME = 'PATRON_PREFERENCE_VW'
ORDER BY 1, 2, 3;


-- A2. Starting point in UAT and PROD (this same query is proof B1 afterwards).
--     Expected now, in both databases:
--       PATRON_PREFERENCE      24 columns, CREATED_BY is column 21
--       PATRON_PREFERENCE_VW   19 columns, CREATED_BY_POSITION is empty
--     If UAT looks different from PROD here, stop and send me the result.
SELECT TABLE_CATALOG AS DATABASE_NAME,
       TABLE_NAME,
       COUNT(*) AS COLUMN_CNT,
       MAX(IFF(COLUMN_NAME = 'CREATED_BY', ORDINAL_POSITION, NULL)) AS CREATED_BY_POSITION
FROM DAAS_UAT.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA IN ('DAAS_TIBCO_DWS', 'DAAS_TIBCO_DWS_VW')
  AND TABLE_NAME IN ('PATRON_PREFERENCE', 'PATRON_PREFERENCE_VW')
GROUP BY 1, 2
UNION ALL
SELECT TABLE_CATALOG,
       TABLE_NAME,
       COUNT(*),
       MAX(IFF(COLUMN_NAME = 'CREATED_BY', ORDINAL_POSITION, NULL))
FROM DAAS_PROD.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA IN ('DAAS_TIBCO_DWS', 'DAAS_TIBCO_DWS_VW')
  AND TABLE_NAME IN ('PATRON_PREFERENCE', 'PATRON_PREFERENCE_VW')
GROUP BY 1, 2
ORDER BY 1, 2;


-- A3. Who can read the view today. Keep a screenshot of each; B3 compares.
SHOW GRANTS ON VIEW DAAS_UAT.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;
SHOW GRANTS ON VIEW DAAS_PROD.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;


-- A4. The bot's footprint on preference 11151, in one grid.
--     Expected (numbers drift upward; the bot writes every day):
--       Y Y Y   about 3,393   bot created the row and was the last to write it
--       N Y Y   about   328   someone else created it, bot was the last to write it
--       Y N N   about    13   bot created it, someone else wrote it afterwards
--       N N N   the rest      bot never touched it
--     MODIFIER_BOT should always equal UPDATED_BY_BOT. That is what lets Emily
--     use C_MODIFIER = 'BOT' on the view today, before any deploy.
SELECT IFF(CREATED_BY = 'BOT', 'Y', 'N') AS CREATED_BY_BOT,
       IFF(UPDATED_BY = 'BOT', 'Y', 'N') AS UPDATED_BY_BOT,
       IFF(MODIFIER   = 'BOT', 'Y', 'N') AS MODIFIER_BOT,
       COUNT(*) AS ROW_CNT
FROM DAAS_PROD.DAAS_TIBCO_DWS.PATRON_PREFERENCE
WHERE PREFERENCE_ID = 11151
GROUP BY 1, 2, 3
ORDER BY ROW_CNT DESC;


-- A5. OPTIONAL. Who has read the view in the last 30 days, and did the same
--     query write into another table? This catches a job that copies the view
--     with SELECT *, which A1 cannot see. It needs access to ACCESS_HISTORY;
--     if Snowflake says "does not exist or not authorized", skip it.
SELECT ah.USER_NAME,
       w.VALUE:"objectName"::STRING AS WRITES_TO,
       COUNT(DISTINCT ah.QUERY_ID)  AS QUERIES,
       MAX(ah.QUERY_START_TIME)     AS LAST_RUN
FROM SNOWFLAKE.ACCOUNT_USAGE.ACCESS_HISTORY ah,
     LATERAL FLATTEN(INPUT => ah.DIRECT_OBJECTS_ACCESSED) r,
     LATERAL FLATTEN(INPUT => ah.OBJECTS_MODIFIED, OUTER => TRUE) w
WHERE ah.QUERY_START_TIME >= DATEADD(DAY, -30, CURRENT_TIMESTAMP())
  AND r.VALUE:"objectName"::STRING = 'DAAS_PROD.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW'
GROUP BY 1, 2
ORDER BY QUERIES DESC;


/* ====================== PART B: THE THREE PROOFS ==========================
   Run after the UAT deploy. Run again after the PROD deploy.
   ========================================================================== */

-- B1. The view gained exactly one column, and it is the last one.
--     Rerun query A2 above.
--     Expected in the database just deployed:
--       PATRON_PREFERENCE      24 columns, CREATED_BY is column 21   (unchanged)
--       PATRON_PREFERENCE_VW   20 columns, CREATED_BY is column 20   (was 19, empty)


-- B2. The new column shows the same values as the table, row for row in total.
--     Expected: RESULT says MATCH on every line. In PROD one of the lines is
--     BOT, which is the filter Emily asked for.

-- B2 for UAT
SELECT CREATED_BY,
       COUNT_IF(SRC = 'VIEW')  AS VIEW_ROWS,
       COUNT_IF(SRC = 'TABLE') AS TABLE_ROWS,
       IFF(COUNT_IF(SRC = 'VIEW') = COUNT_IF(SRC = 'TABLE'), 'MATCH', 'DIFFERENT') AS RESULT
FROM (
    SELECT 'VIEW' AS SRC, CREATED_BY
    FROM DAAS_UAT.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW
    UNION ALL
    SELECT 'TABLE' AS SRC, CREATED_BY
    FROM DAAS_UAT.DAAS_TIBCO_DWS.PATRON_PREFERENCE
)
GROUP BY CREATED_BY
ORDER BY TABLE_ROWS DESC;

-- B2 for PROD
SELECT CREATED_BY,
       COUNT_IF(SRC = 'VIEW')  AS VIEW_ROWS,
       COUNT_IF(SRC = 'TABLE') AS TABLE_ROWS,
       IFF(COUNT_IF(SRC = 'VIEW') = COUNT_IF(SRC = 'TABLE'), 'MATCH', 'DIFFERENT') AS RESULT
FROM (
    SELECT 'VIEW' AS SRC, CREATED_BY
    FROM DAAS_PROD.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW
    UNION ALL
    SELECT 'TABLE' AS SRC, CREATED_BY
    FROM DAAS_PROD.DAAS_TIBCO_DWS.PATRON_PREFERENCE
)
GROUP BY CREATED_BY
ORDER BY TABLE_ROWS DESC;


-- B3. The same roles can still read the view.
--     Expected: the same list as the A3 screenshot for that database.
SHOW GRANTS ON VIEW DAAS_UAT.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;
SHOW GRANTS ON VIEW DAAS_PROD.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;
