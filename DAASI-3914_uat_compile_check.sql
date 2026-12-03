-- =====================================================================================================
-- DAASI-3914  UAT: try the corrected statement in a worksheet BEFORE the procedure is deployed again
-- DRAFT FOR REVIEW. UAT only. Writes two scratch tables in DAAS_UAT.DAAS_TEMP_WORK and drops them.
-- Nothing here touches the ratings table, the trips tables, the pipeline or PROD.
--
-- Why: the UAT run of 12/02 (batch 5730342) failed on one statement of the procedure, my_sql_command_3:
--     SQL compilation error: Unsupported subquery type cannot be evaluated
-- That statement has a subquery (the EXISTS at lines 323 to 343 of the procedure file) and I had put the
-- Hexlite condition inside its OR, at line 335. Snowflake cannot work that form out. In the corrected
-- file the same condition is at line 331, outside the OR, beside the status test.
-- Outside the OR it covers both halves of the OR, so in this step a Hexlite void now leaves every other
-- rating alone. In the first version it could still rewrite the trip links of a rating that shared its
-- transaction number. Which ratings end up on trips is the same in both. I ran the two versions side by
-- side on the real rows: same result after every run.
--
-- What this file does: it runs that one statement by hand, on the 24 test ratings, writing to a scratch
-- table instead of the procedure's work table. First as UAT has it today, which should fail the same
-- way. Then corrected, which should work. So the corrected file is known to compile in Snowflake before
-- it goes through a pull request. My own rehearsal runs on a different database engine, and that engine
-- accepts both forms. That is how the first version got past me.
--
-- Run C1 to C6 in order, one statement at a time, under DAAS_TEAM (the role that built the test list).
-- Send me: what C3 answers, what C4 answers, and the lines of C5.
-- Part R is for after the corrected procedure is deployed.
-- =====================================================================================================


-- =====================================================================================================
-- PART C. Before the pull request
-- =====================================================================================================

-- C1. A scratch copy of the procedure's work table DAAS_TEMP.RATINGS_FACT_TMP, holding the 24 test
--     ratings as the procedure holds them when it reaches the statement that failed: the same 13
--     columns, with the 14 voids flagged. (A void is a rating the property cancelled.)
--     Expect: Table DAASI_3914_CHECK_TMP successfully created.
CREATE OR REPLACE TABLE DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP AS
SELECT RF.RATINGS_FACT_SK,
       RF.BUSINESS_DT,
       T.GUEST                                                             AS GUEST_UNIQUE_ID,
       RF.PROPERTY_CD,
       RF.TRANSACTION_NBR,
       RF.RATING_STATUS_CD,
       RF.START_TM,
       RF.END_TM,
       RF.GAME_TYPE_CD,
       RF.DELETE_IND,
       RF.UPDATED_DTTM,
       IFF(RF.RATING_STATUS_CD = 'V' OR RF.DELETE_IND = 'Y', 'Y', 'N')     AS DELETE_FLG,
       RF.SOURCE_SYSTEM_NM
FROM DAAS_UAT.DAAS_CORE.RATINGS_FACT RF
JOIN DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_UAT_TEST T
  ON T.SK = RF.RATINGS_FACT_SK
WHERE RF.BUSINESS_DT IN ('2026-09-15', '2026-09-25', '2026-09-26');

-- C2. A scratch copy of the second work table, empty. This is the procedure's own statement (line 86)
--     with the table names swapped. Expect: Table DAASI_3914_CHECK_FINAL_TMP successfully created.
CREATE OR REPLACE TABLE DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP AS
SELECT *,'Unmapped' Mappin_Status
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP LIMIT 0;

-- C3. The statement exactly as UAT's procedure sends it today. Only the two work table names are
--     swapped for the scratch tables, and DAAS_UAT is written in front of the other names.
--     Expect it to FAIL: SQL compilation error, Unsupported subquery type cannot be evaluated.
--     That shows this worksheet sees what the task saw. (The task's message named line 58, position 8.
--     Here the line and position can read differently. The wording is what counts.)
--     If it does NOT fail, stop here and tell me. C4 would then prove nothing.
--     If it is refused for a missing right instead (the function TRIP_CONFIG_UDF is the likely one),
--     that is about the role and says nothing about the code. Run these three lines, then C3, C4 and
--     C5, and switch back to DAAS_TEAM for C6. Refused under that role too: send me the message.
--         GRANT SELECT ON TABLE DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP TO ROLE DAAS_UAT_DEVELOPER;
--         GRANT SELECT, INSERT ON TABLE DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP TO ROLE DAAS_UAT_DEVELOPER;
--         USE ROLE DAAS_UAT_DEVELOPER;
INSERT INTO DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP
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
            DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP RF_TEMP
        JOIN
            TABLE(DAAS_UAT.DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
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
            DAAS_UAT.DAAS_CORE.RATINGS_FACT NEW
        JOIN
            DAAS_UAT.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV
        ON
            NEW.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK
        JOIN
            TABLE(DAAS_UAT.DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE','TRIP_TRIGGER','','','GAMING_OPEN_TRANSACTION',NEW.BUSINESS_DT::DATE)) TPT
        WHERE EXISTS
        (
            SELECT
                1
            FROM
                DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP RF_TEMP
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
                DAAS_UAT.DAAS_CORE.TRIP_DETAIL TD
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
                DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP TMP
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
            DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP RF_TEMP
        JOIN
            TABLE(DAAS_UAT.DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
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
                    DAAS_UAT.DAAS_CORE.TRIP_DETAIL TD
                WHERE
                    RF_TEMP.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
                    AND  TD.TRANSACTION_TYPE = 'RATINGS'
                    AND TD.DELETE_IND = 'N'
            )
    );

-- C4. The same statement from the corrected file. One line differs: the HEXLITE-CMP condition is line
--     66 of the statement, straight after the status test, where in C3 it is line 70, inside the OR.
--     Expect: number of rows inserted 10.
--     If it fails, do not deploy. Send me the message.
INSERT INTO DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP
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
            DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP RF_TEMP
        JOIN
            TABLE(DAAS_UAT.DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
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
            DAAS_UAT.DAAS_CORE.RATINGS_FACT NEW
        JOIN
            DAAS_UAT.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV
        ON
            NEW.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK
        JOIN
            TABLE(DAAS_UAT.DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE','TRIP_TRIGGER','','','GAMING_OPEN_TRANSACTION',NEW.BUSINESS_DT::DATE)) TPT
        WHERE EXISTS
        (
            SELECT
                1
            FROM
                DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP RF_TEMP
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
                DAAS_UAT.DAAS_CORE.TRIP_DETAIL TD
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
                DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP TMP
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
            DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP RF_TEMP
        JOIN
            TABLE(DAAS_UAT.DAAS_COMMON.TRIP_CONFIG_UDF('GAME_TYPE_CODE', 'TRIP_TRIGGER', '', '', 'GAMING_OPEN_TRANSACTION', RF_TEMP.BUSINESS_DT::DATE)) TPT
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
                    DAAS_UAT.DAAS_CORE.TRIP_DETAIL TD
                WHERE
                    RF_TEMP.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK
                    AND  TD.TRANSACTION_TYPE = 'RATINGS'
                    AND TD.DELETE_IND = 'N'
            )
    );

-- C5. What C4 wrote: the ratings this statement passes on to the trip steps.
--     Expect three lines, every one with DELETE_FLG N:
--       TAC  2026-09-15  N  4     the control's four ratings
--       WCL  2026-09-25  N  3     the ticket guest's three ratings of 9/25
--       WCL  2026-09-26  N  3     and his three of 9/26
--     None of the 14 voids is passed on.
SELECT PROPERTY_CD,
       BUSINESS_DT,
       DELETE_FLG,
       COUNT(*)                        AS RATINGS_PASSED_ON
FROM DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- C6. Drop the two scratch tables.
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_FINAL_TMP;
DROP TABLE IF EXISTS DAAS_UAT.DAAS_TEMP_WORK.DAASI_3914_CHECK_TMP;


-- =====================================================================================================
-- PART R. After the corrected procedure is deployed to UAT
-- =====================================================================================================

-- R1. Which text does UAT hold now? Two lines, as in 0b of the test file.
--       Line 'UAT now': LAST_ALTERED should be the time of the new deploy, later than 2026-12-02 08:20
--       (Snowflake shows Pacific time). Your role may not be shown the text on this line, so its other
--       columns can be empty. This line is enough to carry on.
--       Line 'history view': shows the text, up to two hours late. Once its LAST_ALTERED matches the
--       first line, HAS_THE_CORRECTION must be true. TEXT_LENGTH is 31524 for the file as I sent it.
--       Your own header edit adds to that. Last time it added 8.
SELECT 'UAT now'                                                       AS WHERE_FROM,
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION)                                    AS TEXT_LENGTH,
       POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN PROCEDURE_DEFINITION) > 0
       AND POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN PROCEDURE_DEFINITION)
           < POSITION('NVL(RF_TEMP.START_TM' IN PROCEDURE_DEFINITION)  AS HAS_THE_CORRECTION
FROM DAAS_UAT.INFORMATION_SCHEMA.PROCEDURES
WHERE PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
UNION ALL
SELECT 'history view, can lag',
       LAST_ALTERED,
       LENGTH(PROCEDURE_DEFINITION),
       POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN PROCEDURE_DEFINITION) > 0
       AND POSITION('NVL(RF_TEMP.SOURCE_SYSTEM_NM' IN PROCEDURE_DEFINITION)
           < POSITION('NVL(RF_TEMP.START_TM' IN PROCEDURE_DEFINITION)
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG = 'DAAS_UAT'
  AND PROCEDURE_SCHEMA = 'DAAS_COMMON'
  AND PROCEDURE_NAME = 'TRIP_RATING_DOMAIN_PIPELINE_PROC'
  AND DELETED IS NULL
ORDER BY 1;

-- R2. Then go back to the test file (DAASI-3914_uat_test.sql), under DAAS_UAT_DEVELOPER:
--       0c   Expect WCL 20 and TAC 4 still waiting, changed 2026-12-02 17:31:18. (The test file's own
--            note says to expect no rows. That was for the first time through.) Anything else: stop
--            and send it to me.
--       2b   EXECUTE TASK. Do NOT run 2a again. The 24 rows are already waiting from the first try.
--       2c, 2d, then Parts 3 and 4, exactly as written there. None of the expected numbers has changed.
--     P3 will also list batch 5730342 with FAILURE and no counts. That is the first try.
--     Where the test file says "the change at line 335", read line 331.
