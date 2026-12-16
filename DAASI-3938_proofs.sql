/* ============================================================================
   DAASI-3938  Proofs after each deploy  (UAT first, then PROD)

   Every statement only reads. Four proofs per environment, plus one optional
   check. Proofs 1 to 3 take seconds. Proof 4 reads query history, which lags
   by up to 45 minutes, so run it about an hour after the deploy.

   This file replaces Part B of DAASI-3938_checks.sql. The old B1 was the query
   that took seven minutes. Proof 1 here is instant.
   ============================================================================ */


/* ================================== UAT ================================== */

-- 1. The view gained exactly one column, and it is the last one.
--    Expected: 20 rows. Row 20 is CREATED_BY. Rows 1 to 19 are the same 19
--    columns the view had before.
DESCRIBE VIEW DAAS_UAT.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;


-- 2. The new column shows exactly what the table holds.
--    Expected: RESULT says MATCH on every line.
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


-- 3. The same roles can still read the view.
--    Expected, as captured before the deploy on 12/15:
--      SELECT     APP_SERVICE_UAT, AUTH SNOWFLAKE VIEW UAT, DAAS TIBCO UAT,
--                 DAAS_TIBCO_READ, SUPPORT_READER
--      OWNERSHIP  DEVOPS_SERVICE_UAT
SHOW GRANTS ON VIEW DAAS_UAT.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;


-- 4. The service that reads the view kept working, straight through the deploy.
--    One line per hour for the last 12 hours.
--    Expected: lines before and after the deploy hour, FAILED = 0 on all of them.
--    Hours show in the worksheet's time zone (Pacific in your earlier results).
SELECT DATE_TRUNC('HOUR', START_TIME) AS HOUR_STARTING,
       COUNT(*) AS RUNS,
       COUNT_IF(EXECUTION_STATUS <> 'SUCCESS') AS FAILED
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= DATEADD(HOUR, -12, CURRENT_TIMESTAMP())
  AND USER_NAME = 'DAAS_TIBCO_PAT_USER_UAT'
  AND QUERY_TEXT ILIKE '%PATRON_PREFERENCE_VW%'
GROUP BY 1
ORDER BY 1;


-- OPTIONAL for UAT. The three UAT views that read this one still compile.
--    EXPLAIN only compiles a statement. It does not run it, so this is quick.
--    Run it once BEFORE the deploy and once AFTER. What matters is that the
--    outcome is the same both times: a plan comes back, with no error.
--    If Snowflake says a view "does not exist or not authorized", your role
--    cannot read that view. Skip this check; the code review of those views
--    already covers it.
EXPLAIN USING TEXT
SELECT COUNT(*) FROM DAAS_UAT.DAAS_EXPORT_VW.ESP_24_MONTH_PREFERENCE_VW
UNION ALL
SELECT COUNT(*) FROM DAAS_UAT.DAAS_EXPORT_VW.ESP_24_MONTH_PREFERENCE_VW_UAT
UNION ALL
SELECT COUNT(*) FROM DAAS_UAT.DAAS_TIBCO_DWS_VW.GST_PREF_SPECIFIED_VW;


/* ================================== PROD ================================= */

-- 1. The view gained exactly one column, and it is the last one.
--    Expected: 20 rows. Row 20 is CREATED_BY.
DESCRIBE VIEW DAAS_PROD.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;


-- 2. The new column shows exactly what the table holds.
--    Expected: RESULT says MATCH on every line. One of the lines is BOT,
--    which is the filter the ticket asks for.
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


-- 3. The same roles can still read the view.
--    Expected, as captured before the deploy on 12/15:
--      SELECT     APP_SERVICE_PROD, AUTH SNOWFLAKE VIEW PROD,
--                 AUTH SNOWFLAKE VIEW PROD BKP, DAAS TIBCO PROD, DAAS_TEAM,
--                 DAAS_TIBCO_READ, DASHBOARD_SVC, SUPPORT_READER
--      OWNERSHIP  DEVOPS_SERVICE_PROD
SHOW GRANTS ON VIEW DAAS_PROD.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;


-- 4. The service that reads the view kept working, straight through the deploy.
--    Expected: lines before and after the deploy hour, FAILED = 0 on all of them.
SELECT DATE_TRUNC('HOUR', START_TIME) AS HOUR_STARTING,
       COUNT(*) AS RUNS,
       COUNT_IF(EXECUTION_STATUS <> 'SUCCESS') AS FAILED
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= DATEADD(HOUR, -12, CURRENT_TIMESTAMP())
  AND USER_NAME = 'DAAS_TIBCO_PAT_USER_PROD'
  AND QUERY_TEXT ILIKE '%PATRON_PREFERENCE_VW%'
GROUP BY 1
ORDER BY 1;


-- OPTIONAL for PROD. The three PROD views that read this one still compile.
--    Same rules as the UAT version: run it before and after, and compare.
EXPLAIN USING TEXT
SELECT COUNT(*) FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.DWS_PATRON_PREFERENCES_VW
UNION ALL
SELECT COUNT(*) FROM DAAS_PROD.DAAS_EXPORT_VW.ESP_24_MONTH_PREFERENCE_VW
UNION ALL
SELECT COUNT(*) FROM DAAS_PROD.DAAS_EXPORT_VW.ESP_24_MONTH_PREFERENCE_VW_UAT;
