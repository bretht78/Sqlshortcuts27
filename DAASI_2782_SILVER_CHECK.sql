/* ---------------------------------------------------------------------------
   DAASI-2782: check of the silver table DAAS_RAW_HETCMS.SYPCN_RAW.
   Version of 2026-12-15. Three read-only queries, run in Prod.
   They create nothing and change nothing. Every table name carries its
   database, so the worksheet's selected database does not matter.

   Why this check
     The fixed TABLE_GAME_SUM_VW was taken out of Prod on 11/25 because it
     read SYPCN from the OpenFlow landing table (bronze). On 12/14 Pete's
     app loaded SYPCN into the silver schema. These queries check that the
     silver table gives the view exactly what the OpenFlow table gave it.

   What the view takes from SYPCN
     One thing only: each property's latest TABLEINFO record, and from it
     the four names the property gave its buckets. (A bucket is one of the
     numbered categories that table dollars such as match play, coupons and
     promo chips are booked to. Each property names four of them itself.)

     So if query 2 says MATCH for every property, the view reads the same
     names from silver that it read from the OpenFlow table, and its output
     cannot differ from the version validated on 11/23 and 11/24.

   If query 2 fails with "does not exist or not authorized"
     The role in the worksheet cannot read the new silver table yet. That
     is a grant for Pete to add. It says nothing about the data.

   The runbook
     This file takes the place of steps 1 to 5 of
     DAASI_2782_SILVER_FIX_RUNBOOK.sql. Pete's app has taken over the work
     of steps 2 and 3 (creating the silver table and loading it), so those
     two steps are not to be run by hand. Step 3 in particular: its stream
     starts with every row already in the OpenFlow table, so on a silver
     table that is already loaded it would load every row a second time.
     Steps 6 and 7, the view change and the redeploy, still apply.
--------------------------------------------------------------------------- */


/* ---------------------------------------------------------------------------
   1. Does the silver table have the columns the view reads?

   The view reads 11 columns of SYPCN. One row for each, with its data type
   in the OpenFlow table and in the silver table.

   Expected: 11 rows, and RESULT is MATCH on every one.
   Any CHECK rows are listed first. A blank SILVER_TYPE means the column is
   not in the silver table. Blank on all 11 rows means the role in the
   worksheet cannot see the silver table at all.
--------------------------------------------------------------------------- */
SELECT
    O.COLUMN_NAME,
    O.DATA_TYPE                                         AS OPENFLOW_TYPE,
    S.DATA_TYPE                                         AS SILVER_TYPE,
    IFF(S.DATA_TYPE = O.DATA_TYPE, 'MATCH', 'CHECK')    AS RESULT
FROM
(
    SELECT COLUMN_NAME,
           DATA_TYPE
    FROM DAAS_PROD.INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = 'DAAS_RAW_HETCMS_OPENFLOW'
      AND TABLE_NAME   = 'SYPCN_RAW'
) O
LEFT JOIN
(
    SELECT COLUMN_NAME,
           DATA_TYPE
    FROM DAAS_PROD.INFORMATION_SCHEMA.COLUMNS
    WHERE TABLE_SCHEMA = 'DAAS_RAW_HETCMS'
      AND TABLE_NAME   = 'SYPCN_RAW'
) S
       ON S.COLUMN_NAME = O.COLUMN_NAME
WHERE O.COLUMN_NAME IN ('PROPERTY_CODE', 'MDLECN', 'MTYPCN', 'MSEQCN',
                        'CDD1CN', 'CDD2CN', 'CDD3CN', 'CDD4CN',
                        'CREATED_DATE', 'OPERATION_DATE', 'OPERATION_SEQUENCE_NBR')
ORDER BY 4, 1;


/* ---------------------------------------------------------------------------
   2. Does the silver table hold what the OpenFlow table holds?

   One row per property.

   OPENFLOW_ROWS, SILVER_ROWS     rows the property has in each table
   OPENFLOW_NAMES, SILVER_NAMES   the four bucket names from the property's
                                  latest TABLEINFO record, read the same way
                                  the view reads them, in the order
                                  bucket 04 | 01 | 03 | 05
                                  Blank means the property has no TABLEINFO
                                  record, so the view uses the standard
                                  names for it.

   Expected: RESULT is MATCH on every row. Any CHECK rows are listed first,
   so if the first row says MATCH, every row does.

   CHECK: NAMES DIFFER
     This is the one that matters to the view. It would read different
     bucket names for that property from silver. Do not change the view
     until it is explained.

   CHECK: ROW COUNTS DIFFER
     The names match, so the view's output is not affected. The copy is not
     row for row, though, and that is worth understanding before relying on
     it. If silver is only a few rows behind, it can be a change that
     landed in the last few minutes. Run the query again before treating it
     as a problem.
--------------------------------------------------------------------------- */
WITH OPENFLOW_COUNTS AS
(
    SELECT PROPERTY_CODE,
           COUNT(*)      AS ROW_COUNT
    FROM DAAS_PROD.DAAS_RAW_HETCMS_OPENFLOW.SYPCN_RAW
    GROUP BY 1
),
SILVER_COUNTS AS
(
    SELECT PROPERTY_CODE,
           COUNT(*)      AS ROW_COUNT
    FROM DAAS_PROD.DAAS_RAW_HETCMS.SYPCN_RAW
    GROUP BY 1
),
OPENFLOW_LATEST AS
(
    SELECT PROPERTY_CODE,
           NVL(UPPER(TRIM(CDD1CN)), '') || ' | ' || NVL(UPPER(TRIM(CDD2CN)), '') || ' | ' ||
           NVL(UPPER(TRIM(CDD3CN)), '') || ' | ' || NVL(UPPER(TRIM(CDD4CN)), '')  AS BUCKET_NAMES
    FROM DAAS_PROD.DAAS_RAW_HETCMS_OPENFLOW.SYPCN_RAW
    WHERE TRIM(MDLECN) = 'TABLEINFO'
      AND TRIM(MTYPCN) = 'CTL'
      AND MSEQCN = 0
    QUALIFY ROW_NUMBER () OVER (PARTITION BY PROPERTY_CODE
                                    ORDER BY CREATED_DATE DESC NULLS LAST, OPERATION_DATE DESC NULLS LAST, OPERATION_SEQUENCE_NBR DESC NULLS LAST) = 1
),
SILVER_LATEST AS
(
    SELECT PROPERTY_CODE,
           NVL(UPPER(TRIM(CDD1CN)), '') || ' | ' || NVL(UPPER(TRIM(CDD2CN)), '') || ' | ' ||
           NVL(UPPER(TRIM(CDD3CN)), '') || ' | ' || NVL(UPPER(TRIM(CDD4CN)), '')  AS BUCKET_NAMES
    FROM DAAS_PROD.DAAS_RAW_HETCMS.SYPCN_RAW
    WHERE TRIM(MDLECN) = 'TABLEINFO'
      AND TRIM(MTYPCN) = 'CTL'
      AND MSEQCN = 0
    QUALIFY ROW_NUMBER () OVER (PARTITION BY PROPERTY_CODE
                                    ORDER BY CREATED_DATE DESC NULLS LAST, OPERATION_DATE DESC NULLS LAST, OPERATION_SEQUENCE_NBR DESC NULLS LAST) = 1
),
ALL_PROPERTIES AS
(
    SELECT PROPERTY_CODE FROM OPENFLOW_COUNTS
    UNION
    SELECT PROPERTY_CODE FROM SILVER_COUNTS
)
SELECT
    P.PROPERTY_CODE,
    NVL(O.ROW_COUNT, 0)         AS OPENFLOW_ROWS,
    NVL(S.ROW_COUNT, 0)         AS SILVER_ROWS,
    N1.BUCKET_NAMES             AS OPENFLOW_NAMES,
    N2.BUCKET_NAMES             AS SILVER_NAMES,
    CASE WHEN NVL(N1.BUCKET_NAMES, '-') <> NVL(N2.BUCKET_NAMES, '-') THEN 'CHECK: NAMES DIFFER'
         WHEN NVL(O.ROW_COUNT, 0) <> NVL(S.ROW_COUNT, 0)             THEN 'CHECK: ROW COUNTS DIFFER'
         ELSE                                                             'MATCH'
    END                         AS RESULT
FROM ALL_PROPERTIES  P
LEFT JOIN OPENFLOW_COUNTS  O  ON O.PROPERTY_CODE  = P.PROPERTY_CODE
LEFT JOIN SILVER_COUNTS    S  ON S.PROPERTY_CODE  = P.PROPERTY_CODE
LEFT JOIN OPENFLOW_LATEST  N1 ON N1.PROPERTY_CODE = P.PROPERTY_CODE
LEFT JOIN SILVER_LATEST    N2 ON N2.PROPERTY_CODE = P.PROPERTY_CODE
ORDER BY 6, 1;


/* ---------------------------------------------------------------------------
   3. Is the silver table being kept current?

   A table can match today and still be a one-time copy. What keeps a
   silver table current is a stream on the OpenFlow table: Snowflake's
   bookmark of the rows that have landed there and have not been copied on
   yet. A merge job checks that stream every five minutes and writes one
   line to this log on each run.

   When this log was last read, on 11/25, it held one kind of line for
   SYPCN: MISSING_STREAM, because no stream existed and nothing was feeding
   silver.

   Expected
     SKIPPED_NO_DATA is now in the list. It means the stream exists and the
     merge job found nothing new on that run. There is usually also a line
     starting with OK, whose ROWS_INSERTED is the number of rows that run
     loaded. Either one means new rows will keep reaching silver within
     about five minutes of landing in the OpenFlow table.
     The MISSING_STREAM line stays in the log as history.

   If instead you see
     Only MISSING_STREAM
                  The app loaded the table some other way, and this log
                  cannot tell whether the table is being kept current. Ask
                  Pete whether the app leaves a stream behind or the load
                  was one time. A one-time copy would fall behind the first
                  time a property renames a bucket.
     A line starting with ERROR
                  A load failed. The message in OUTCOME says why.
--------------------------------------------------------------------------- */
SELECT
    OUTCOME,
    ROWS_INSERTED,
    COUNT(*)        AS RUNS
FROM OPENFLOW_INGESTION.OPENFLOW_CONFIG.DB2_SILVER_MERGE_LOG
WHERE TABLE_NAME = 'SYPCN_RAW'
GROUP BY 1, 2
ORDER BY 3;
