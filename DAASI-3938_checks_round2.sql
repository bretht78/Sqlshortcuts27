/* ============================================================================
   DAASI-3938  Checks, round 2  (run BEFORE the UAT pull request)

   Every statement only reads. Nothing is changed.
   Run each numbered item on its own and paste the results into one text file,
   the same way as round 1. C1 and C2 take seconds. C3 may take a minute.
   ============================================================================ */


-- C1. The code of every view that reads PATRON_PREFERENCE_VW.
--     Round 1 (A1) found six. I will read each one for three things that would
--     break it, or quietly change it, once our view gains a CREATED_BY column:
--       * SELECT * (or alias.*) over our view
--       * a CREATED_BY with no table name in front of it, in a query that joins
--         our view to something else
--       * NATURAL JOIN
--     Expected: 6 rows, possibly a few more if the same names exist elsewhere.
SELECT TABLE_CATALOG || '.' || TABLE_SCHEMA || '.' || TABLE_NAME AS VIEW_NAME,
       VIEW_DEFINITION
FROM SNOWFLAKE.ACCOUNT_USAGE.VIEWS
WHERE DELETED IS NULL
  AND TABLE_CATALOG IN ('DAAS_PROD', 'DAAS_UAT')
  AND TABLE_NAME IN ('DWS_PATRON_PREFERENCES_VW',
                     'ESP_24_MONTH_PREFERENCE_VW',
                     'ESP_24_MONTH_PREFERENCE_VW_UAT',
                     'GST_PREF_SPECIFIED_VW')
ORDER BY 1;


-- C2. Who can read the UAT view today.
--     Round 1 captured PROD only, because the two SHOW statements ran together
--     and Snowflake kept the last result. This is the "before" picture for UAT.
SHOW GRANTS ON VIEW DAAS_UAT.DAAS_TIBCO_DWS_VW.PATRON_PREFERENCE_VW;


-- C3. Who has queried the view in the last 2 days, in PROD and UAT, and what
--     their queries look like. One line per distinct query shape.
--     I am looking for whether the TIBCO service and the Streamlit app name
--     their columns or use SELECT *. FAILED is the baseline to compare against
--     after each deploy.
SELECT USER_NAME,
       DATABASE_NAME,
       COUNT(*) AS RUNS,
       COUNT_IF(EXECUTION_STATUS <> 'SUCCESS') AS FAILED,
       MAX(START_TIME) AS LAST_RUN,
       LEFT(ANY_VALUE(QUERY_TEXT), 400) AS SAMPLE_QUERY
FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
WHERE START_TIME >= DATEADD(DAY, -2, CURRENT_TIMESTAMP())
  AND QUERY_TEXT ILIKE '%PATRON_PREFERENCE_VW%'
GROUP BY USER_NAME, DATABASE_NAME, QUERY_PARAMETERIZED_HASH
ORDER BY RUNS DESC
LIMIT 25;
