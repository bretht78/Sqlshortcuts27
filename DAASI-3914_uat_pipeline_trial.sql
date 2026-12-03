-- =====================================================================================================
-- DAASI-3914  UAT: why did the worksheet accept what the pipeline refused?
-- DRAFT FOR REVIEW. UAT only. H1 only reads. T1 makes scratch tables in DAAS_UAT.DAAS_TEMP_WORK, rolls
-- back what it writes to them and drops them. It leaves one small table of findings, which T3 drops.
-- Nothing here touches the ratings table, the trips tables, the stream, the pipeline or PROD.
--
-- Where we are: C3 was the statement exactly as UAT's procedure sends it, and in your worksheet it ran
-- (10 rows inserted). In the pipeline the same statement failed to compile. So the worksheet did not
-- reproduce the failure, and C4 passing there says nothing about the pipeline.
-- The same text behaving two ways means something about HOW it was run differs. The candidates:
--   - the Snowflake release: the two runs were about 50 minutes apart, and new releases arrive in the
--     background
--   - the warehouse: the pipeline used DAAS_UAT_IT_WHSRCTORAW_COMPUTE, your worksheet another one
--   - the way the pipeline runs it: from a JavaScript procedure, inside an open transaction, against a
--     work table it created and filled a moment before
--   - the pipeline's own role, APP_SERVICE_UAT. That one cannot be tried from a worksheet.
-- H1 looks at the first two in the query history. T1 tries the third, on both warehouses.
--
-- Run H1, then T1, T2 and T3, one at a time, under DAAS_TEAM, with the worksheet's database set to
-- DAAS_UAT (it was in your last photo). Send me the results of H1 and T2.
-- =====================================================================================================


-- H1. Which Snowflake release, role and warehouse handled each of the three statements. Read-only.
--     Expect three lines: the pipeline's failed statement, your C3 and your C4. The pipeline's line
--     comes from the account's history view. Yours come from your own query history, so there is no
--     wait for them.
--     What I am looking for: RELEASE_VERSION on line 1 different from lines 2 and 3.
--     TRANSACTION_ID is 0 when a statement did not run inside a transaction. COMPILE_MS is the time
--     Snowflake spent working the statement out before running it, in milliseconds. In the pipeline
--     about ten seconds passed between this statement starting and the rollback after it. COMPILE_MS
--     shows whether that time went into working it out.
WITH H AS (
    SELECT QUERY_ID,
           QUERY_TEXT,
           QUERY_TAG,
           QUERY_TYPE,
           START_TIME,
           EXECUTION_STATUS,
           ERROR_CODE::VARCHAR                 AS ERROR_CODE,
           RELEASE_VERSION,
           ROLE_NAME,
           WAREHOUSE_NAME,
           TRANSACTION_ID::VARCHAR             AS TRANSACTION_ID,
           COMPILATION_TIME::NUMBER            AS COMPILE_MS,
           TOTAL_ELAPSED_TIME::NUMBER          AS TOTAL_MS,
           1                                   AS SRC
    FROM SNOWFLAKE.ACCOUNT_USAGE.QUERY_HISTORY
    WHERE START_TIME >= '2026-12-02 17:30:00 -0800'::TIMESTAMP_LTZ
    UNION ALL
    SELECT QUERY_ID,
           QUERY_TEXT,
           QUERY_TAG,
           QUERY_TYPE,
           START_TIME,
           EXECUTION_STATUS,
           ERROR_CODE::VARCHAR,
           RELEASE_VERSION,
           ROLE_NAME,
           WAREHOUSE_NAME,
           TRANSACTION_ID::VARCHAR,
           COMPILATION_TIME::NUMBER,
           TOTAL_ELAPSED_TIME::NUMBER,
           2
    FROM TABLE(DAAS_UAT.INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER(
             END_TIME_RANGE_START => '2026-12-02 18:00:00 -0800'::TIMESTAMP_LTZ,
             RESULT_LIMIT => 10000))
)
SELECT CASE WHEN QUERY_TAG = '5730342_RATING_DOMAIN_PIPELINE_PROC' THEN '1 pipeline, batch 5730342'
            WHEN POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN QUERY_TEXT)
                 < POSITION('NVL(RF_TEMP.START_TM' IN QUERY_TEXT) THEN '3 worksheet C4, corrected'
            ELSE '2 worksheet C3, as deployed'
       END                                     AS WHICH_RUN,
       START_TIME,
       EXECUTION_STATUS,
       ERROR_CODE,
       RELEASE_VERSION,
       ROLE_NAME,
       WAREHOUSE_NAME,
       TRANSACTION_ID,
       COMPILE_MS,
       TOTAL_MS
FROM H
WHERE (QUERY_TAG = '5730342_RATING_DOMAIN_PIPELINE_PROC'
       AND QUERY_TEXT ILIKE 'INSERT INTO DAAS_TEMP.RATINGS_FACT_FINAL_TMP%')
   OR (QUERY_TYPE <> 'SELECT'
       AND QUERY_TEXT ILIKE '%INSERT INTO DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP%')
QUALIFY ROW_NUMBER() OVER (PARTITION BY QUERY_ID ORDER BY SRC) = 1
ORDER BY START_TIME;


-- T1. One statement, about 300 lines: select all of it, down to the CALL line, and run it.
--     It is an anonymous procedure: it runs once, under your own role, is not stored anywhere, and
--     needs no right to create procedures. We have not used one before, and I could test its logic but
--     not run it in Snowflake. If Snowflake refuses it, send me the message.
--     It does by hand what the procedure does up to the statement that failed, and in the same way:
--     from JavaScript, inside a transaction, on a work table created and filled on the spot.
--       1  creates the two work tables with the procedure's own statements (lines 85 and 86 of the
--          procedure file), under scratch names
--       2  BEGIN, then loads the 24 test ratings with the procedure's first statement (lines 106 to
--          166). One thing differs: it reads the ratings table and the test list where the procedure
--          reads the stream, so the stream is not touched. The check on trip configuration is left out.
--       3  runs the procedure's two flagging statements (lines 212 to 258)
--       4  sends my_sql_command_3 (lines 266 to 396)
--       5  ROLLBACK, and drops the two work tables
--     It goes through those five steps once with the statement AS DEPLOYED and once with it
--     CORRECTED, on your warehouse. Then it does both again on the pipeline's warehouse, if your role
--     may use it, and switches back. If it may not, it says so and goes on. To leave the pipeline's
--     warehouse alone, change the name on the CALL line to two quotes: ''
--     Expect: "Done. ... lines. Read them with T2." after a minute or two.
WITH DAASI_3914_TRIAL AS PROCEDURE (PIPELINE_WAREHOUSE VARCHAR)
RETURNS VARCHAR
LANGUAGE JAVASCRIPT
AS
$$
var TMP = "DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP";
var FIN = "DAAS_TEMP_WORK.DAASI_3914_TRIAL_FINAL_TMP";
var OUT = "DAAS_TEMP_WORK.DAASI_3914_TRIAL_RESULT";
var lines = [];

function run(sql) { return snowflake.execute({sqlText: sql}); }
function value(sql) { var rs = run(sql); rs.next(); return rs.getColumnValue(1); }
function note(where, step, result) { lines.push([where, step, String(result)]); }
function brief(err) {
    var text = (err && err.message !== undefined) ? err.message : err;
    return String(text).replace(/\s+/g, " ").substring(0, 300);
}

/* the procedure's own statements. Only the two work table names are changed */
var SQL_CREATE_TMP = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP AS SELECT RATINGS_FACT_SK, BUSINESS_DT, GUEST_UNIQUE_ID, PROPERTY_CD, TRANSACTION_NBR, RATING_STATUS_CD, START_TM, END_TM, GAME_TYPE_CD, DELETE_IND, UPDATED_DTTM, 'N' AS DELETE_FLG, SOURCE_SYSTEM_NM FROM DAAS_CORE.RATINGS_FACT LIMIT 0`;
var SQL_CREATE_FIN = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_TRIAL_FINAL_TMP AS   SELECT *,'Unmapped' Mappin_Status  FROM DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP LIMIT 0`;
/* my_sql_command_1, reading the ratings table and the test list where the procedure reads the stream */
var SQL_LOAD = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP
    (
        RATINGS_FACT_SK,
        BUSINESS_DT,
        GUEST_UNIQUE_ID,
        PROPERTY_CD,
        TRANSACTION_NBR,
        RATING_STATUS_CD,
        START_TM,
        END_TM,
        GAME_TYPE_CD,
        DELETE_IND,
        UPDATED_DTTM,
        DELETE_FLG,
        SOURCE_SYSTEM_NM
    )
    SELECT
        DISTINCT RF.RATINGS_FACT_SK,
        RF.BUSINESS_DT,
        RFV.GUEST_UNIQUE_ID,
        RF.PROPERTY_CD,
        RF.TRANSACTION_NBR,
        RF.RATING_STATUS_CD,
        RF.START_TM,
        RF.END_TM,
        RF.GAME_TYPE_CD,
        RF.DELETE_IND,
        RF.UPDATED_DTTM,
        'N' AS DELETE_FLG,
        RF.SOURCE_SYSTEM_NM /*DAASI-3914*/
    FROM
        DAAS_CORE.RATINGS_FACT RF
    JOIN
        DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV
    ON
        RF.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK
    WHERE
        /*RFV.GUEST_UNIQUE_ID != 0
        AND*/ IFNULL(RF.GAME_CD,'') <> '95' /*v1.2 added IFNULL for handling records with GAME_CD NULL*/
        AND IFNULL(RF.GAME_TYPE_CD, '')<> ''
        AND RF.RATINGS_FACT_SK IN (SELECT SK FROM DAAS_TEMP_WORK.DAASI_3914_UAT_TEST)
        AND RF.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26')`;
var SQL_DELETE_GUEST_0 = `DELETE FROM DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP WHERE GUEST_UNIQUE_ID = 0`;
/* my_sql_command_2 and my_sql_command_2_1 */
var SQL_FLAG_1 = `UPDATE DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP TMP
    SET
        TMP.DELETE_FLG = 'Y'
    FROM
    (
        SELECT
            A.*,
            IFF( CONTAINS(VD.VALUE, RATING_STATUS_CD) = 1 OR A.DELETE_IND = 'Y', 'Y', 'N') DELETE_FLG
        FROM
            DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP A
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('RATING_STATUS_CD', 'TRIP_TRIGGER', '', '', 'GAMING_VOID_TRANSACTION', BUSINESS_DT::DATE)) VD
        WHERE
            (CONTAINS(VALUE,RATING_STATUS_CD) OR A.DELETE_IND = 'Y')
    )TBL
    WHERE
        NVL(TMP.TRANSACTION_NBR,'') = NVL(TBL.TRANSACTION_NBR,'')
        AND TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
        AND TMP.PROPERTY_CD = TBL.PROPERTY_CD`;
var SQL_FLAG_2 = `UPDATE DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP TMP
    SET
        TMP.DELETE_FLG = 'Y'
    FROM
        DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP TBL
    WHERE
        TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
        AND TMP.PROPERTY_CD = TBL.PROPERTY_CD
        AND (
                (
                    NVL(TMP.START_TM,'0'::TIME) = NVL(TBL.START_TM,'0'::TIME)
                    AND NVL(TMP.END_TM,'0'::TIME) = NVL(TBL.END_TM,'0'::TIME)
                    AND NVL(TBL.SOURCE_SYSTEM_NM,'') NOT IN ('HEXLITE-CMP') /*DAASI-3914 a void from these source systems cancels only itself*/
                )
                OR NVL(TMP.TRANSACTION_NBR,'') = NVL(TBL.TRANSACTION_NBR,'')
            )
        AND TMP.RATING_STATUS_CD <> TBL.RATING_STATUS_CD
        AND TMP.BUSINESS_DT = TBL.BUSINESS_DT
        AND TBL.DELETE_FLG = 'Y'`;
/* my_sql_command_3 as UAT's procedure has it today */
var SQL_AS_DEPLOYED = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_TRIAL_FINAL_TMP
    (
        RATINGS_FACT_SK,
        BUSINESS_DT,
        GUEST_UNIQUE_ID,
        PROPERTY_CD,
        TRANSACTION_NBR,
        RATING_STATUS_CD,
        START_TM,
        END_TM,
        GAME_TYPE_CD,
        DELETE_IND,
        UPDATED_DTTM,
        DELETE_FLG,
        SOURCE_SYSTEM_NM,
        MAPPIN_STATUS
    )
    SELECT DISTINCT
        *
    FROM
    (
        SELECT
            RF_TEMP.*,
            'Unmapped'
        FROM
            DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP RF_TEMP
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
        WHERE
            DELETE_FLG != 'Y'
            AND CONTAINS(TPT.VALUE, RF_TEMP.GAME_TYPE_CD)

        UNION ALL

        SELECT
            NEW.RATINGS_FACT_SK,
            NEW.BUSINESS_DT,
            RFV.GUEST_UNIQUE_ID,
            NEW.PROPERTY_CD,
            NEW.TRANSACTION_NBR,
            NEW.RATING_STATUS_CD,
            NEW.START_TM,
            NEW.END_TM,
            NEW.GAME_TYPE_CD,
            NEW.DELETE_IND,
            NEW.UPDATED_DTTM,
            'Y' DELETE_FLG,
            NEW.SOURCE_SYSTEM_NM, /*DAASI-3914*/
            'Unmapped'
        FROM
            DAAS_CORE.RATINGS_FACT NEW
        JOIN
            DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV
        ON
            NEW.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE','TRIP_TRIGGER','','','GAMING_OPEN_TRANSACTION',NEW.BUSINESS_DT::DATE)) TPT
        WHERE EXISTS
        (
            SELECT
                1
            FROM
                DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP RF_TEMP
            WHERE
                RATING_STATUS_CD IN ('V')
                AND (
                        (
                            NVL(RF_TEMP.START_TM,'0'::TIME) = NVL(NEW.START_TM,'0'::TIME)
                            AND NVL(RF_TEMP.END_TM,'0'::TIME) = NVL(NEW.END_TM,'0'::TIME)
                            AND NVL(RF_TEMP.SOURCE_SYSTEM_NM,'') NOT IN ('HEXLITE-CMP') /*DAASI-3914 a void from these source systems cancels only itself*/
                        )
                        OR NVL(RF_TEMP.TRANSACTION_NBR,'') = NVL(NEW.TRANSACTION_NBR,'')
                    )
                    AND RF_TEMP.GUEST_UNIQUE_ID = RFV.GUEST_UNIQUE_ID
                    AND RF_TEMP.PROPERTY_CD = NEW.PROPERTY_CD
                    AND RF_TEMP.BUSINESS_DT = NEW.BUSINESS_DT
                    AND RF_TEMP.DELETE_FLG = 'Y'
        )
        AND EXISTS
        (
            SELECT
                1
            FROM
                DAAS_CORE.TRIP_DETAIL TD
            WHERE
                NEW.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
                AND TD.TRANSACTION_TYPE = 'RATINGS'
                AND TD.DELETE_IND = 'N'
        )
        AND NEW.RATING_STATUS_CD NOT IN ('V')
        AND RFV.RATING_STATUS_CD NOT IN ('V')
        AND LENGTH(RFV.GUEST_UNIQUE_ID) = 11
        AND CONTAINS(TPT.VALUE, NEW.GAME_TYPE_CD)
        AND CONTAINS(TPT.VALUE, RFV.GAME_TYPE_CD)
        AND EXISTS
        (
            SELECT
                1
            FROM
                DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP TMP
            WHERE
                TMP.BUSINESS_DT = NEW.BUSINESS_DT
                AND TMP.GUEST_UNIQUE_ID = NEW.GUEST_UNIQUE_ID
                AND TMP.PROPERTY_CD = NEW.PROPERTY_CD
        )

        UNION ALL

        SELECT
            RF_TEMP.*,
            'Unmapped'
        FROM
            DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP RF_TEMP
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
        WHERE
            DELETE_FLG = 'Y'
            AND CONTAINS(TPT.VALUE, RF_TEMP.GAME_TYPE_CD)
            AND (RF_TEMP.DELETE_IND = 'Y' OR RF_TEMP.RATING_STATUS_CD = 'E')
            AND (RF_TEMP.RATING_STATUS_CD NOT IN ('V') OR NVL(RF_TEMP.SOURCE_SYSTEM_NM,'') IN ('HEXLITE-CMP')) /*DAASI-3914 a rating on a trip that is itself voided comes off its trip*/
            AND EXISTS
            (
                SELECT
                    1
                FROM
                    DAAS_CORE.TRIP_DETAIL TD
                WHERE
                    RF_TEMP.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
                    AND  TD.TRANSACTION_TYPE = 'RATINGS'
                    AND TD.DELETE_IND = 'N'
            )
    )`;
/* my_sql_command_3 from the corrected file */
var SQL_CORRECTED = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_TRIAL_FINAL_TMP
    (
        RATINGS_FACT_SK,
        BUSINESS_DT,
        GUEST_UNIQUE_ID,
        PROPERTY_CD,
        TRANSACTION_NBR,
        RATING_STATUS_CD,
        START_TM,
        END_TM,
        GAME_TYPE_CD,
        DELETE_IND,
        UPDATED_DTTM,
        DELETE_FLG,
        SOURCE_SYSTEM_NM,
        MAPPIN_STATUS
    )
    SELECT DISTINCT
        *
    FROM
    (
        SELECT
            RF_TEMP.*,
            'Unmapped'
        FROM
            DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP RF_TEMP
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
        WHERE
            DELETE_FLG != 'Y'
            AND CONTAINS(TPT.VALUE, RF_TEMP.GAME_TYPE_CD)

        UNION ALL

        SELECT
            NEW.RATINGS_FACT_SK,
            NEW.BUSINESS_DT,
            RFV.GUEST_UNIQUE_ID,
            NEW.PROPERTY_CD,
            NEW.TRANSACTION_NBR,
            NEW.RATING_STATUS_CD,
            NEW.START_TM,
            NEW.END_TM,
            NEW.GAME_TYPE_CD,
            NEW.DELETE_IND,
            NEW.UPDATED_DTTM,
            'Y' DELETE_FLG,
            NEW.SOURCE_SYSTEM_NM, /*DAASI-3914*/
            'Unmapped'
        FROM
            DAAS_CORE.RATINGS_FACT NEW
        JOIN
            DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV
        ON
            NEW.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE','TRIP_TRIGGER','','','GAMING_OPEN_TRANSACTION',NEW.BUSINESS_DT::DATE)) TPT
        WHERE EXISTS
        (
            SELECT
                1
            FROM
                DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP RF_TEMP
            WHERE
                RATING_STATUS_CD IN ('V')
                AND NVL(RF_TEMP.SOURCE_SYSTEM_NM,'') NOT IN ('HEXLITE-CMP') /*DAASI-3914 a void from these source systems cancels only itself*/
                AND (
                        (
                            NVL(RF_TEMP.START_TM,'0'::TIME) = NVL(NEW.START_TM,'0'::TIME)
                            AND NVL(RF_TEMP.END_TM,'0'::TIME) = NVL(NEW.END_TM,'0'::TIME)
                        )
                        OR NVL(RF_TEMP.TRANSACTION_NBR,'') = NVL(NEW.TRANSACTION_NBR,'')
                    )
                    AND RF_TEMP.GUEST_UNIQUE_ID = RFV.GUEST_UNIQUE_ID
                    AND RF_TEMP.PROPERTY_CD = NEW.PROPERTY_CD
                    AND RF_TEMP.BUSINESS_DT = NEW.BUSINESS_DT
                    AND RF_TEMP.DELETE_FLG = 'Y'
        )
        AND EXISTS
        (
            SELECT
                1
            FROM
                DAAS_CORE.TRIP_DETAIL TD
            WHERE
                NEW.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
                AND TD.TRANSACTION_TYPE = 'RATINGS'
                AND TD.DELETE_IND = 'N'
        )
        AND NEW.RATING_STATUS_CD NOT IN ('V')
        AND RFV.RATING_STATUS_CD NOT IN ('V')
        AND LENGTH(RFV.GUEST_UNIQUE_ID) = 11
        AND CONTAINS(TPT.VALUE, NEW.GAME_TYPE_CD)
        AND CONTAINS(TPT.VALUE, RFV.GAME_TYPE_CD)
        AND EXISTS
        (
            SELECT
                1
            FROM
                DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP TMP
            WHERE
                TMP.BUSINESS_DT = NEW.BUSINESS_DT
                AND TMP.GUEST_UNIQUE_ID = NEW.GUEST_UNIQUE_ID
                AND TMP.PROPERTY_CD = NEW.PROPERTY_CD
        )

        UNION ALL

        SELECT
            RF_TEMP.*,
            'Unmapped'
        FROM
            DAAS_TEMP_WORK.DAASI_3914_TRIAL_TMP RF_TEMP
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
        WHERE
            DELETE_FLG = 'Y'
            AND CONTAINS(TPT.VALUE, RF_TEMP.GAME_TYPE_CD)
            AND (RF_TEMP.DELETE_IND = 'Y' OR RF_TEMP.RATING_STATUS_CD = 'E')
            AND (RF_TEMP.RATING_STATUS_CD NOT IN ('V') OR NVL(RF_TEMP.SOURCE_SYSTEM_NM,'') IN ('HEXLITE-CMP')) /*DAASI-3914 a rating on a trip that is itself voided comes off its trip*/
            AND EXISTS
            (
                SELECT
                    1
                FROM
                    DAAS_CORE.TRIP_DETAIL TD
                WHERE
                    RF_TEMP.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
                    AND  TD.TRANSACTION_TYPE = 'RATINGS'
                    AND TD.DELETE_IND = 'N'
            )
    )`;
var SQL_LOOK = `SELECT LISTAGG(PROPERTY_CD || ' ' || TO_CHAR(BUSINESS_DT, 'YYYY-MM-DD') || ' ' || DELETE_FLG || ' ' || N, '; ')
           WITHIN GROUP (ORDER BY PROPERTY_CD, BUSINESS_DT, DELETE_FLG)
FROM (SELECT PROPERTY_CD, BUSINESS_DT, DELETE_FLG, COUNT(*) AS N FROM DAAS_TEMP_WORK.DAASI_3914_TRIAL_FINAL_TMP GROUP BY 1, 2, 3)`;

/* one attempt: build the work table the way the procedure does, inside a transaction, then send the one statement */
function attempt(where, which, sql, with_look) {
    try {
        run(SQL_CREATE_TMP);
        run(SQL_CREATE_FIN);
        run("BEGIN;");
        run(SQL_LOAD);
        var loaded = value("SELECT COUNT(1) FROM " + TMP);
        run(SQL_DELETE_GUEST_0);
        run(SQL_FLAG_1);
        run(SQL_FLAG_2);
        var flagged = value("SELECT COUNT(1) FROM " + TMP + " WHERE DELETE_FLG = 'Y'");
        var setup = " (work table: " + loaded + " ratings, " + flagged + " flagged)";
        try {
            var rs = run(sql);
            rs.next();
            note(where, which, "no error, rows inserted " + rs.getColumnValue(1) + setup);
            if (with_look) { note(where, "what the corrected statement passed on", value(SQL_LOOK)); }
        } catch (err_stmt) {
            note(where, which, "FAILED: " + brief(err_stmt) + setup);
        }
    } catch (err) {
        note(where, which, "NOT TRIED, an earlier step stopped: " + brief(err));
    } finally {
        try { run("ROLLBACK"); } catch (e1) { note(where, "rollback", brief(e1)); }
        try { run("DROP TABLE IF EXISTS " + FIN); } catch (e2) { note(where, "drop", brief(e2)); }
        try { run("DROP TABLE IF EXISTS " + TMP); } catch (e3) { note(where, "drop", brief(e3)); }
    }
}
function trial(where) {
    attempt(where, "the statement AS DEPLOYED", SQL_AS_DEPLOYED, false);
    attempt(where, "the statement CORRECTED", SQL_CORRECTED, true);
}

if (value("SELECT CURRENT_DATABASE()") !== "DAAS_UAT") {
    return "Nothing was run. Set this worksheet's database to DAAS_UAT, then run T1 again.";
}
if (value("SELECT IFNULL(CURRENT_TRANSACTION(), 'none')") !== "none") {
    return "Nothing was run. This session has a transaction open. Finish it, then run T1 again.";
}
var home = String(value("SELECT IFNULL(CURRENT_WAREHOUSE(), '')"));
if (home === "") {
    return "Nothing was run. Pick a warehouse for this worksheet, then run T1 again.";
}
note("this session", "role, Snowflake release", value("SELECT CURRENT_ROLE()") + ", " + value("SELECT CURRENT_VERSION()"));

trial("your warehouse, " + home);

var other = (PIPELINE_WAREHOUSE === undefined || PIPELINE_WAREHOUSE === null) ? "" : String(PIPELINE_WAREHOUSE).toUpperCase();
if (other !== "" && other !== home.toUpperCase()) {
    var switched = false;
    try {
        run("USE WAREHOUSE " + other);
        switched = true;
    } catch (err_wh) {
        note("the pipeline's warehouse, " + other, "not tried: this role may not use it", brief(err_wh));
    }
    if (switched) {
        try {
            trial("the pipeline's warehouse, " + other);
        } finally {
            try { run("USE WAREHOUSE " + home); } catch (e4) { note("this session", "could not switch back to " + home, brief(e4)); }
        }
    }
}

try {
    run("CREATE OR REPLACE TABLE " + OUT + " (LINE_NO NUMBER, RUN_ON VARCHAR, STEP VARCHAR, FINDING VARCHAR)");
    for (var i = 0; i < lines.length; i++) {
        snowflake.execute({
            sqlText: "INSERT INTO " + OUT + " (LINE_NO, RUN_ON, STEP, FINDING) VALUES (?, ?, ?, ?)",
            binds: [i + 1, lines[i][0], lines[i][1], lines[i][2]]
        });
    }
} catch (err_out) {
    var flat = [];
    for (var j = 0; j < lines.length; j++) { flat.push(lines[j].join(" : ")); }
    return "Could not write the result table (" + brief(err_out) + "). The findings: " + flat.join(" || ");
}
return "Done. " + lines.length + " lines. Read them with T2.";
$$
CALL DAASI_3914_TRIAL('DAAS_UAT_IT_WHSRCTORAW_COMPUTE');


-- T2. The findings: three lines for each warehouse, after one line about the session. How to read them:
--       AS DEPLOYED says FAILED ... Unsupported subquery ..., and CORRECTED says no error, 10 rows
--           -> the trial reproduces the pipeline, and the corrected statement passes under the same
--              conditions. Deploy the corrected file.
--       AS DEPLOYED says no error on every line
--           -> not reproduced. What differs is then something only the pipeline has (its role, or the
--              task itself), or the Snowflake release (H1). The deploy itself becomes the test.
--       CORRECTED says FAILED anywhere -> do not deploy. Send it to me.
--       NOT TRIED -> a step before the statement stopped. That says nothing about the statement.
--     "What the corrected statement passed on" should read:
--         TAC 2026-09-15 N 4; WCL 2026-09-25 N 3; WCL 2026-09-26 N 3
SELECT LINE_NO,
       RUN_ON,
       STEP,
       FINDING
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_TRIAL_RESULT
ORDER BY LINE_NO;

-- T3. Drop the findings table once you have sent me T2.
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_TRIAL_RESULT;
