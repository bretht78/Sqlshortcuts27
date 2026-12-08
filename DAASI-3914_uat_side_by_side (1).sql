-- =====================================================================================================
-- DAASI-3914  UAT side by side: the old code and the new code on the same full day of ratings
-- DRAFT FOR REVIEW. UAT only. B0 only reads. B1 makes scratch tables in DAAS_UAT.DAAS_TEMP_WORK and
-- leaves one of them, the comparison, which B9 drops. Nothing here touches the ratings table, the trips
-- tables, the stream, the pipeline or PROD.
--
-- The question: with the new code, does any rating that is not from Hexlite get a different decision?
--
-- How it answers it. The rating step makes all of its decisions in commands 1 to 3 (lines 106 to 396
-- of the procedure file) and writes them to a work table: one row for each rating it will put on a
-- trip or take off one. B1 runs those commands twice over the same day of ratings, for every property:
-- once as PROD's procedure has them today (v1.5) and once as UAT's has them (v1.6). Both run on scratch
-- copies of the work tables, so nothing is written to trips. Then it compares the two results rating
-- by rating.
--
-- Why that is enough. The two versions differ only inside those commands. From line 397 to the end
-- the procedure is the same text in both, and that part reads the work table and nothing else of the
-- run. Same rows in the work table, same trips.
--
-- The decisions, as the comparison names them (a link is the row that ties a rating to a trip):
--   send to trips                   its links are written, or the ones it already has are kept
--   set aside                       nothing is done with it. Right for a void, wrong for a live rating
--   take off trips                  its links are marked removed
--   take off trips, then put back   its links are marked removed and written again in the same run
--   not trip play (game type)       its game type is not one that counts toward trips
--
-- A pass: in B2 the only line with anything under DIFFERENT_DECISION is HEXLITE-CMP, and B3 lists
-- nothing but Hexlite ratings at WCL.
--
-- Run B0 to B5 one at a time, under DAAS_TEAM, with the worksheet's database set to DAAS_UAT and the
-- Large warehouse, as for T1. Send me all six results.
-- (Version of 12/8. B0 to B4 do exactly what they did in the 12/3 file. B5 is new: the answer to
--  Pete's question about HETCMS. If the comparison table from an earlier B1 is still there, B5 runs
--  on it as it is.)
-- =====================================================================================================


-- B0. Is 9/26 a full day in UAT? Read-only. One line per business day, 9/20 to 9/30.
--     Run B1 as written unless the 2026-09-26 line has far fewer RATINGS or PROPERTIES than the lines
--     around it. In that case stop and send me B0, and I will pick the day.
--     The other columns are for the write-up: how many of the day's ratings are from Hexlite, whether
--     any of those are at a property other than WCL (expect 0), and how many of the day's ratings are
--     on a trip in UAT.
SELECT R.BUSINESS_DT,
       COUNT(*)                                                                    AS RATINGS,
       COUNT(DISTINCT R.PROPERTY_CD)                                               AS PROPERTIES,
       COUNT_IF(R.SOURCE_SYSTEM_NM = 'HEXLITE-CMP')                                AS HEXLITE_RATINGS,
       COUNT_IF(R.SOURCE_SYSTEM_NM = 'HEXLITE-CMP' AND R.PROPERTY_CD <> 'WCL')     AS HEXLITE_NOT_AT_WCL,
       MAX(L.RATINGS_ON_A_TRIP)                                                    AS RATINGS_ON_A_TRIP
FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT R
LEFT JOIN (
    SELECT D.BUSINESS_START_DT,
           COUNT(DISTINCT D.TRANSACTION_TABLE_SK)                                  AS RATINGS_ON_A_TRIP
    FROM DAAS_UAT.DAAS_CORE.TRIP_DETAIL D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.DELETE_IND = 'N'
      AND D.BUSINESS_START_DT BETWEEN '2026-09-20' AND '2026-09-30'
    GROUP BY 1
) L
       ON L.BUSINESS_START_DT = R.BUSINESS_DT
WHERE R.BUSINESS_DT BETWEEN '2026-09-20' AND '2026-09-30'
GROUP BY 1
ORDER BY 1;


-- B1. One statement, about 630 lines: select all of it, down to the CALL line, and run it.
--     The same kind of statement as T1: an anonymous procedure. It runs once, under your own role, and
--     is stored nowhere. For each version it does what the procedure does up to the end of command 3,
--     and in the same way: from JavaScript, inside a transaction, on work tables made on the spot.
--       1  creates each version's two work tables with that version's own statements (lines 85 and
--          86), under scratch names
--       2  BEGIN
--       3  command 1 (lines 106 to 166). One thing differs: it reads the ratings table for the days
--          on the CALL line where the procedure reads the stream, so the stream is not touched
--       4  commands 1_2, 2 and 2_1 (lines 201 to 258), then command 3 (lines 266 to 396)
--       5  COMMIT, builds the comparison table, drops the four work tables
--     Command 1_1 (line 175) is left out. It writes to a trips table and decides nothing: it only
--     notes the ratings that have no matched guest.
--     The CALL line holds the first and the last business day to compare. As written that is one day,
--     2026-09-26. For the week ending that day, change the first to '2026-09-20'. Seven days is the
--     most it accepts.
--     It works through a full day twice, so give it several minutes. If you cancel it, run B9.
--     Expect one line that starts with "Done." Anything else says what stopped it: send it to me.
WITH DAASI_3914_COMPARE AS PROCEDURE (FROM_DAY VARCHAR, TO_DAY VARCHAR)
RETURNS VARCHAR
LANGUAGE JAVASCRIPT
AS
$$
var OLD_TMP = "DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP";
var OLD_FIN = "DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_FINAL_TMP";
var NEW_TMP = "DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP";
var NEW_FIN = "DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_FINAL_TMP";
var OUT = "DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE";
var from_day = "";
var to_day = "";

function run(sql) { return snowflake.execute({sqlText: sql}); }
function value(sql) { var rs = run(sql); rs.next(); return rs.getColumnValue(1); }
function days(sql) { return sql.split("{FROM_DAY}").join(from_day).split("{TO_DAY}").join(to_day); }
function brief(err) {
    var text = (err && err.message !== undefined) ? err.message : err;
    return String(text).replace(/\s+/g, " ").substring(0, 300);
}

/* ---- THE OLD CODE: the statements of PROD's procedure today (v1.5). Only the two work table names are changed ---- */
var OLD_CREATE_TMP = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP AS SELECT RATINGS_FACT_SK, BUSINESS_DT, GUEST_UNIQUE_ID, PROPERTY_CD, TRANSACTION_NBR, RATING_STATUS_CD, START_TM, END_TM, GAME_TYPE_CD, DELETE_IND, UPDATED_DTTM, 'N' AS DELETE_FLG FROM DAAS_CORE.RATINGS_FACT LIMIT 0`;
var OLD_CREATE_FIN = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_FINAL_TMP AS   SELECT *,'Unmapped' Mappin_Status  FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP LIMIT 0`;
/* my_sql_command_1, reading the ratings table for the given days where the procedure reads the stream */
var OLD_LOAD = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP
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
        'N' AS DELETE_FLG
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
        AND RF.BUSINESS_DT BETWEEN '{FROM_DAY}' AND '{TO_DAY}'`;
var OLD_DELETE_GUEST_0 = `DELETE FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP WHERE GUEST_UNIQUE_ID = 0`;
/* my_sql_command_2 and my_sql_command_2_1 */
var OLD_FLAG_1 = `UPDATE DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP TMP
    SET
        TMP.DELETE_FLG = 'Y'
    FROM
    (
        SELECT
            A.*,
            IFF( CONTAINS(VD.VALUE, RATING_STATUS_CD) = 1 OR A.DELETE_IND = 'Y', 'Y', 'N') DELETE_FLG
        FROM
            DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP A
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('RATING_STATUS_CD', 'TRIP_TRIGGER', '', '', 'GAMING_VOID_TRANSACTION', BUSINESS_DT::DATE)) VD
        WHERE
            (CONTAINS(VALUE,RATING_STATUS_CD) OR A.DELETE_IND = 'Y')
    )TBL
    WHERE
        NVL(TMP.TRANSACTION_NBR,'') = NVL(TBL.TRANSACTION_NBR,'')
        AND TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
        AND TMP.PROPERTY_CD = TBL.PROPERTY_CD`;
var OLD_FLAG_2 = `UPDATE DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP TMP
    SET
        TMP.DELETE_FLG = 'Y'
    FROM
        DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP TBL
    WHERE
        TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
        AND TMP.PROPERTY_CD = TBL.PROPERTY_CD
        AND (
                (
                    NVL(TMP.START_TM,'0'::TIME) = NVL(TBL.START_TM,'0'::TIME)
                    AND NVL(TMP.END_TM,'0'::TIME) = NVL(TBL.END_TM,'0'::TIME)
                )
                OR NVL(TMP.TRANSACTION_NBR,'') = NVL(TBL.TRANSACTION_NBR,'')
            )
        AND TMP.RATING_STATUS_CD <> TBL.RATING_STATUS_CD
        AND TMP.BUSINESS_DT = TBL.BUSINESS_DT
        AND TBL.DELETE_FLG = 'Y'`;
/* my_sql_command_3 */
var OLD_HAND_ON = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_FINAL_TMP
    SELECT DISTINCT
        *
    FROM
    (
        SELECT
            RF_TEMP.*,
            'Unmapped'
        FROM
            DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP RF_TEMP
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
                DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP RF_TEMP
            WHERE
                RATING_STATUS_CD IN ('V')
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
                DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP TMP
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
            DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP RF_TEMP
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
        WHERE
            DELETE_FLG = 'Y'
            AND CONTAINS(TPT.VALUE, RF_TEMP.GAME_TYPE_CD)
            AND (RF_TEMP.DELETE_IND = 'Y' OR RF_TEMP.RATING_STATUS_CD = 'E')
            AND RF_TEMP.RATING_STATUS_CD NOT IN ('V')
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

/* ---- THE NEW CODE: the statements of v1.6, as UAT's procedure sends them. Only the two work table names are changed ---- */
var NEW_CREATE_TMP = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP AS SELECT RATINGS_FACT_SK, BUSINESS_DT, GUEST_UNIQUE_ID, PROPERTY_CD, TRANSACTION_NBR, RATING_STATUS_CD, START_TM, END_TM, GAME_TYPE_CD, DELETE_IND, UPDATED_DTTM, 'N' AS DELETE_FLG, SOURCE_SYSTEM_NM FROM DAAS_CORE.RATINGS_FACT LIMIT 0`;
var NEW_CREATE_FIN = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_FINAL_TMP AS   SELECT *,'Unmapped' Mappin_Status  FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP LIMIT 0`;
var NEW_LOAD = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP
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
        AND RF.BUSINESS_DT BETWEEN '{FROM_DAY}' AND '{TO_DAY}'`;
var NEW_DELETE_GUEST_0 = `DELETE FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP WHERE GUEST_UNIQUE_ID = 0`;
var NEW_FLAG_1 = `UPDATE DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP TMP
    SET
        TMP.DELETE_FLG = 'Y'
    FROM
    (
        SELECT
            A.*,
            IFF( CONTAINS(VD.VALUE, RATING_STATUS_CD) = 1 OR A.DELETE_IND = 'Y', 'Y', 'N') DELETE_FLG
        FROM
            DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP A
        JOIN
            TABLE(DAAS_COMMON.TRIP_CONFIG_UDF('RATING_STATUS_CD', 'TRIP_TRIGGER', '', '', 'GAMING_VOID_TRANSACTION', BUSINESS_DT::DATE)) VD
        WHERE
            (CONTAINS(VALUE,RATING_STATUS_CD) OR A.DELETE_IND = 'Y')
    )TBL
    WHERE
        NVL(TMP.TRANSACTION_NBR,'') = NVL(TBL.TRANSACTION_NBR,'')
        AND TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
        AND TMP.PROPERTY_CD = TBL.PROPERTY_CD`;
var NEW_FLAG_2 = `UPDATE DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP TMP
    SET
        TMP.DELETE_FLG = 'Y'
    FROM
        DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP TBL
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
var NEW_HAND_ON = `INSERT INTO DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_FINAL_TMP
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
            DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP RF_TEMP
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
                DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP RF_TEMP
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
                DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP TMP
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
            DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP RF_TEMP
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

/* the last part of my_sql_command_1, the same text in both versions: only properties that are set up for trips */
var CONFIG_CHECK = `
        AND EXISTS
        (
            SELECT
                1
            FROM
                DAAS_CORE.TRIP_CONFIG TC
            WHERE
                TC.PROPERTY_CD = RF.PROPERTY_CD
                AND ACTIVE_FLG = 'Y'
                AND EXISTS
                (
                    SELECT
                        1
                    FROM
                        DAAS_COMMON.PROPERTY_MARKET_LKP LKP
                    WHERE
                    TC.PROPERTY_CD = LKP.PROPERTY_CD
                )
        )`;
var SQL_CONFIG_PROBE = `SELECT COUNT(1)
FROM DAAS_CORE.TRIP_CONFIG TC
WHERE ACTIVE_FLG = 'Y'
  AND EXISTS (SELECT 1 FROM DAAS_COMMON.PROPERTY_MARKET_LKP LKP WHERE TC.PROPERTY_CD = LKP.PROPERTY_CD)`;

/* ---- THE COMPARISON: one row for each rating either version read or handed on. This part is not the procedure's ---- */
var SQL_COMPARE = `CREATE OR REPLACE TABLE DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE AS
WITH OLD_WORK AS (
    SELECT RATINGS_FACT_SK                                     AS SK,
           MAX(DELETE_FLG)                                     AS FLAGGED
    FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP
    GROUP BY 1
),
NEW_WORK AS (
    SELECT RATINGS_FACT_SK                                     AS SK,
           MAX(DELETE_FLG)                                     AS FLAGGED
    FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP
    GROUP BY 1
),
OLD_HAND AS (
    SELECT RATINGS_FACT_SK                                     AS SK,
           COUNT_IF(DELETE_FLG <> 'Y')                         AS ROWS_SEND,
           COUNT_IF(DELETE_FLG = 'Y' AND DELETE_IND <> 'N')    AS ROWS_OFF,
           COUNT_IF(DELETE_FLG = 'Y' AND DELETE_IND = 'N')     AS ROWS_OFF_AND_BACK,
           HASH_AGG(RATINGS_FACT_SK, BUSINESS_DT, GUEST_UNIQUE_ID, PROPERTY_CD, TRANSACTION_NBR, RATING_STATUS_CD, START_TM, END_TM, GAME_TYPE_CD, DELETE_IND, UPDATED_DTTM, DELETE_FLG, MAPPIN_STATUS) AS ROWS_HASH
    FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_FINAL_TMP
    GROUP BY 1
),
NEW_HAND AS (
    SELECT RATINGS_FACT_SK                                     AS SK,
           COUNT_IF(DELETE_FLG <> 'Y')                         AS ROWS_SEND,
           COUNT_IF(DELETE_FLG = 'Y' AND DELETE_IND <> 'N')    AS ROWS_OFF,
           COUNT_IF(DELETE_FLG = 'Y' AND DELETE_IND = 'N')     AS ROWS_OFF_AND_BACK,
           HASH_AGG(RATINGS_FACT_SK, BUSINESS_DT, GUEST_UNIQUE_ID, PROPERTY_CD, TRANSACTION_NBR, RATING_STATUS_CD, START_TM, END_TM, GAME_TYPE_CD, DELETE_IND, UPDATED_DTTM, DELETE_FLG, MAPPIN_STATUS) AS ROWS_HASH
    FROM DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_FINAL_TMP
    GROUP BY 1
),
SEEN AS (
    SELECT SK FROM OLD_WORK
    UNION
    SELECT SK FROM NEW_WORK
    UNION
    SELECT SK FROM OLD_HAND
    UNION
    SELECT SK FROM NEW_HAND
),
ON_TRIP AS (
    SELECT DISTINCT TD.TRANSACTION_TABLE_SK                    AS SK
    FROM DAAS_CORE.TRIP_DETAIL TD
    WHERE TD.TRANSACTION_TYPE = 'RATINGS'
      AND TD.DELETE_IND = 'N'
      AND TD.TRANSACTION_TABLE_SK IN (SELECT SK FROM SEEN)
)
SELECT S.SK                                                    AS RATINGS_FACT_SK,
       RF.PROPERTY_CD,
       RF.BUSINESS_DT,
       RF.SOURCE_SYSTEM_NM,
       RF.GAME_TYPE_CD,
       RF.THEO_WIN_AMT,
       IFF(RF.DELETE_IND = 'N' AND IFNULL(RF.RATING_STATUS_CD, '') NOT IN ('V', 'E'), 'live', 'void or deleted')    AS RATING_IS,
       IFF(T.SK IS NULL, 'N', 'Y')                             AS ON_A_TRIP_NOW,
       CASE WHEN OH.SK IS NULL AND OW.SK IS NULL THEN 'not in this run'
            WHEN OH.SK IS NULL AND OW.FLAGGED = 'Y' THEN 'set aside'
            WHEN OH.SK IS NULL THEN 'not trip play (game type)'
            WHEN OH.ROWS_OFF = 0 AND OH.ROWS_OFF_AND_BACK = 0 THEN 'send to trips'
            WHEN OH.ROWS_SEND = 0 AND OH.ROWS_OFF_AND_BACK = 0 THEN 'take off trips'
            WHEN OH.ROWS_SEND = 0 AND OH.ROWS_OFF = 0 THEN 'take off trips, then put back'
            ELSE 'mixed: send ' || TO_VARCHAR(OH.ROWS_SEND) || ', off ' || TO_VARCHAR(OH.ROWS_OFF) || ', off and back ' || TO_VARCHAR(OH.ROWS_OFF_AND_BACK)
       END                                                     AS OLD_DECISION,
       CASE WHEN NH.SK IS NULL AND NW.SK IS NULL THEN 'not in this run'
            WHEN NH.SK IS NULL AND NW.FLAGGED = 'Y' THEN 'set aside'
            WHEN NH.SK IS NULL THEN 'not trip play (game type)'
            WHEN NH.ROWS_OFF = 0 AND NH.ROWS_OFF_AND_BACK = 0 THEN 'send to trips'
            WHEN NH.ROWS_SEND = 0 AND NH.ROWS_OFF_AND_BACK = 0 THEN 'take off trips'
            WHEN NH.ROWS_SEND = 0 AND NH.ROWS_OFF = 0 THEN 'take off trips, then put back'
            ELSE 'mixed: send ' || TO_VARCHAR(NH.ROWS_SEND) || ', off ' || TO_VARCHAR(NH.ROWS_OFF) || ', off and back ' || TO_VARCHAR(NH.ROWS_OFF_AND_BACK)
       END                                                     AS NEW_DECISION,
       IFF((OW.FLAGGED IS NOT DISTINCT FROM NW.FLAGGED) AND (OH.ROWS_HASH IS NOT DISTINCT FROM NH.ROWS_HASH), 'Y', 'N')    AS DECISIONS_MATCH
FROM SEEN S
LEFT JOIN DAAS_CORE.RATINGS_FACT RF
       ON RF.RATINGS_FACT_SK = S.SK
      AND RF.BUSINESS_DT BETWEEN '{FROM_DAY}' AND '{TO_DAY}'
LEFT JOIN OLD_WORK OW ON OW.SK = S.SK
LEFT JOIN NEW_WORK NW ON NW.SK = S.SK
LEFT JOIN OLD_HAND OH ON OH.SK = S.SK
LEFT JOIN NEW_HAND NH ON NH.SK = S.SK
LEFT JOIN ON_TRIP T ON T.SK = S.SK`;

if (value("SELECT CURRENT_DATABASE()") !== "DAAS_UAT") {
    return "Nothing was run. Set this worksheet's database to DAAS_UAT, then run B1 again.";
}
if (value("SELECT IFNULL(CURRENT_TRANSACTION(), 'none')") !== "none") {
    return "Nothing was run. This session has a transaction open. Finish it, then run B1 again.";
}
if (String(value("SELECT IFNULL(CURRENT_WAREHOUSE(), '')")) === "") {
    return "Nothing was run. Pick a warehouse for this worksheet, then run B1 again.";
}
from_day = (FROM_DAY === undefined || FROM_DAY === null) ? "" : String(FROM_DAY).trim();
to_day = (TO_DAY === undefined || TO_DAY === null) ? "" : String(TO_DAY).trim();
var shape = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/;
if (!shape.test(from_day) || !shape.test(to_day)) {
    return "Nothing was run. Write both days on the CALL line as 'YYYY-MM-DD'.";
}
var span;
try {
    span = Number(value(days("SELECT DATEDIFF(day, TO_DATE('{FROM_DAY}'), TO_DATE('{TO_DAY}'))")));
} catch (err_day) {
    return "Nothing was run. One of the two days is not a date: " + brief(err_day);
}
if (!(span >= 0 && span <= 6)) {
    return "Nothing was run. The second day must be the first day or up to six days after it.";
}

var with_config = true;
var config_note = "";
try {
    value(SQL_CONFIG_PROBE);
} catch (err_config) {
    with_config = false;
    config_note = " NOTE: the trip-configuration check at the end of command 1 was left out of both versions, because this role could not read it (" + brief(err_config) + ").";
}

var stage = "clearing an earlier result";
var failed = "";
var old_read = 0, new_read = 0, old_handed = 0, new_handed = 0, compared = 0, different = 0, different_not_hexlite = 0;
try {
    run("DROP TABLE IF EXISTS " + OUT);
    stage = "creating the work tables";
    run(OLD_CREATE_TMP);
    run(OLD_CREATE_FIN);
    run(NEW_CREATE_TMP);
    run(NEW_CREATE_FIN);
    run("BEGIN;");

    stage = "the old code, command 1";
    run(days(OLD_LOAD) + (with_config ? CONFIG_CHECK : ""));
    old_read = value("SELECT COUNT(1) FROM " + OLD_TMP);
    stage = "the old code, command 1_2";
    run(OLD_DELETE_GUEST_0);
    stage = "the old code, command 2";
    run(OLD_FLAG_1);
    stage = "the old code, command 2_1";
    run(OLD_FLAG_2);
    stage = "the old code, command 3";
    run(OLD_HAND_ON);
    old_handed = value("SELECT COUNT(1) FROM " + OLD_FIN);

    stage = "the new code, command 1";
    run(days(NEW_LOAD) + (with_config ? CONFIG_CHECK : ""));
    new_read = value("SELECT COUNT(1) FROM " + NEW_TMP);
    stage = "the new code, command 1_2";
    run(NEW_DELETE_GUEST_0);
    stage = "the new code, command 2";
    run(NEW_FLAG_1);
    stage = "the new code, command 2_1";
    run(NEW_FLAG_2);
    stage = "the new code, command 3";
    run(NEW_HAND_ON);
    new_handed = value("SELECT COUNT(1) FROM " + NEW_FIN);

    stage = "the commit";
    run("COMMIT;");
    stage = "building the comparison";
    run(days(SQL_COMPARE));
    compared = value("SELECT COUNT(1) FROM " + OUT);
    different = value("SELECT COUNT(1) FROM " + OUT + " WHERE DECISIONS_MATCH = 'N'");
    different_not_hexlite = value("SELECT COUNT(1) FROM " + OUT + " WHERE DECISIONS_MATCH = 'N' AND IFNULL(SOURCE_SYSTEM_NM, '') <> 'HEXLITE-CMP'");
} catch (err) {
    failed = "Stopped at: " + stage + ". " + brief(err);
    try { run("ROLLBACK"); } catch (e0) { failed += " (rollback: " + brief(e0) + ")"; }
}
var left = [];
var work_tables = [OLD_FIN, OLD_TMP, NEW_FIN, NEW_TMP];
for (var i = 0; i < work_tables.length; i++) {
    try { run("DROP TABLE IF EXISTS " + work_tables[i]); } catch (e1) { left.push(work_tables[i]); }
}
var tidy_note = (left.length === 0) ? "" : " Could not drop " + left.join(", ") + ": B9 drops them.";
if (failed !== "") {
    try { run("DROP TABLE IF EXISTS " + OUT); } catch (e2) { tidy_note += " Could not drop " + OUT + ": B9 drops it."; }
    return failed + " No comparison was made." + tidy_note + config_note;
}
if (Number(old_read) === 0 && Number(new_read) === 0) {
    try { run("DROP TABLE IF EXISTS " + OUT); } catch (e3) { tidy_note += " Could not drop " + OUT + ": B9 drops it."; }
    return "Nothing to compare: UAT has no ratings for " + from_day + " to " + to_day + " that the rating step would read." + tidy_note + config_note;
}
return "Done. Business days " + from_day + " to " + to_day + "."
    + " Old code: " + old_read + " ratings read, " + old_handed + " rows handed on."
    + " New code: " + new_read + " ratings read, " + new_handed + " rows handed on."
    + " Ratings compared: " + compared + ". Different decision: " + different + ", of which not from Hexlite: " + different_not_hexlite + "."
    + " Read the result with B2 to B5." + tidy_note + config_note;
$$
CALL DAASI_3914_COMPARE('2026-09-26', '2026-09-26');


-- B2. THE ANSWER. One line per source system: how many ratings were compared, and how many got the
--     same decision from both versions.
--     A pass: DIFFERENT_DECISION is 0 on every line except HEXLITE-CMP, and the HEXLITE-CMP line says
--     WCL under PROPERTIES.
SELECT IFNULL(SOURCE_SYSTEM_NM, '(none)')                                  AS SOURCE_SYSTEM,
       IFF(COUNT(DISTINCT PROPERTY_CD) <= 3,
           LISTAGG(DISTINCT PROPERTY_CD, ', ') WITHIN GROUP (ORDER BY PROPERTY_CD),
           TO_VARCHAR(COUNT(DISTINCT PROPERTY_CD)) || ' properties')       AS PROPERTIES,
       COUNT(*)                                                            AS RATINGS_COMPARED,
       COUNT_IF(DECISIONS_MATCH = 'Y')                                       AS SAME_DECISION,
       COUNT_IF(DECISIONS_MATCH = 'N')                                       AS DIFFERENT_DECISION
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE
GROUP BY 1
ORDER BY 1;

-- B3. THE DIFFERENCES, by kind: what the old code decided, what the new code decides, how many
--     ratings and how much theo. (Theo is the casino's expected win on the play.)
--     Expect Hexlite ratings at WCL only, of these kinds:
--       live, not on a trip   set aside                     -> send to trips    the fix itself
--       live, on a trip       take off trips, then put back -> send to trips    no more off and on
--       void, on a trip       set aside                     -> take off trips   a void leaves its trip
--     One more kind is harmless if it shows: live, on a trip, take off trips, then put back -> set
--     aside. That is a rating that shares its transaction number with a void. It stays on its trip
--     either way. A line of any other kind, or from another property or source system: send it to me
--     before anything else.
SELECT PROPERTY_CD,
       IFNULL(SOURCE_SYSTEM_NM, '(none)')                                  AS SOURCE_SYSTEM,
       RATING_IS,
       ON_A_TRIP_NOW,
       OLD_DECISION,
       NEW_DECISION,
       COUNT(*)                                                            AS RATINGS,
       SUM(THEO_WIN_AMT)                                                   AS THEO
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE
WHERE DECISIONS_MATCH = 'N'
GROUP BY 1, 2, 3, 4, 5, 6
ORDER BY 1, 2, 7 DESC;

-- B4. THE SAME BY PROPERTY, for the record: every property in the comparison, with its count.
--     A pass: 0 under DIFFERENT_DECISION on every line except WCL.
SELECT PROPERTY_CD,
       COUNT(*)                                                            AS RATINGS_COMPARED,
       COUNT_IF(DECISIONS_MATCH = 'N')                                       AS DIFFERENT_DECISION
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE
GROUP BY 1
ORDER BY 3 DESC, 1;

-- B5. PETE'S QUESTION: does a rating that is not from Hexlite go the same way as it always did?
--     Every rating in the comparison that is not from Hexlite, grouped by what the old code decided
--     for it, with how many got the same decision from the new code.
--     HETCMS has no status V rows: it marks a removed rating deleted. So for HETCMS the kinds read:
--       live, send to trips                 ordinary play
--       live, set aside                     a deleted rating beside it, with the same number, or with
--                                           the same times and another status (the time rule)
--       void or deleted, take off trips     a deleted rating that was on a trip comes off it
--       void or deleted, set aside          a deleted rating that was on no trip
--     A pass: DIFFERENT_WITH_NEW_CODE is 0 on every line.
SELECT IFNULL(SOURCE_SYSTEM_NM, '(none)')                                  AS SOURCE_SYSTEM,
       RATING_IS,
       ON_A_TRIP_NOW,
       OLD_DECISION,
       COUNT(*)                                                            AS RATINGS,
       COUNT_IF(DECISIONS_MATCH = 'Y')                                     AS SAME_WITH_NEW_CODE,
       COUNT_IF(DECISIONS_MATCH = 'N')                                     AS DIFFERENT_WITH_NEW_CODE
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE
WHERE IFNULL(SOURCE_SYSTEM_NM, '') <> 'HEXLITE-CMP'
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3, 4;

-- B9. Clean up, once the screenshots are taken. The first line drops the comparison. The other four
--     matter only if B1 was cancelled part way.
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_BY_SIDE;
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_TMP;
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_OLD_FINAL_TMP;
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_TMP;
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_SIDE_NEW_FINAL_TMP;
