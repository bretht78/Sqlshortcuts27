CREATE OR REPLACE PROCEDURE DAAS_COMMON.TRIP_RATING_DOMAIN_PIPELINE_PROC("BATCH_ID" FLOAT, "SHARD_NAME" VARCHAR(16777216), "WAREHOUSE_NAME" VARCHAR(16777216), "CUSTOM_PARAM1" VARCHAR(16777216), "CUSTOM_PARAM2" VARCHAR(16777216))
RETURNS VARCHAR(16777216)
LANGUAGE JAVASCRIPT
EXECUTE AS CALLER
AS '
/*
#####################################################################################
Author: HEMANTH V 
Purpose:  
Input Parameters: BATCH_ID, SHARD_NAME, WAREHOUSE_NAME, CUSTOM_PARAM1, CUSTOM_PARAM2
Output Value: SUCCESS for successful execution and for failed execution it returns sql statement causing issue with error description
Create Date:  
Version: 1.2
MODIFY : HEMANTH V 
Version: 1.1	
FIX : ISSUE (DAASS-6179,DAASS-6180)	
Purpose: 
1)In my_sql_command_11  order by clause not working as expected its updating lower value even though we are using order by i.e(in the same transaction for the guest ABC, if dates are 2022-09-01 and 2022-09-02). To fix this issue we are going with row_number function instead of the order by in the subquery.
2)COMMENTED GUEST_UNIQUE_ID,PROPERTY_CD,MARKET_CD,TRIP_TYPE  since we are using trip_master_id which is an unique column in trip_master table
UPDATE
	DAAS_CORE.TRIP_MASTER TM
SET
	TM.TRIP_END_DT = SPLIT_PART(TRIP_INDICATOR,''|'',3) ,
	TM.UPDATED_DTTM = CURRENT_TIMESTAMP(),
	TM.UPDATED_BY = CURRENT_USER(),
	TM.BATCH_ID =` + BATCH_ID + `,
	TM.LAST_DML_CD = ''U''
FROM
(select * from (select  RT.GUEST_UNIQUE_ID,RT.PROPERTY_CD,RT.MARKET_CD,RT.trip_type,RT.TRIP_INDICATOR,ROW_NUMBER() OVER (PARTITION BY SPLIT_PART(RT.TRIP_INDICATOR,''|'',2) ORDER BY SPLIT_PART(RT.TRIP_INDICATOR,''|'',3) DESC) RNUMBER from DAAS_TEMP.TRIP_RESULT_TMP RT) RT where RNUMBER=1)RT
WHERE
	SPLIT_PART(TRIP_INDICATOR,''|'',1)= ''Y''
AND TM.TRIP_MASTER_ID=IFF(length(SPLIT_PART(TRIP_INDICATOR,''|'',2))=0,0,SPLIT_PART(TRIP_INDICATOR,''|'',2))
AND TM.DELETE_IND = ''N''
AND length(SPLIT_PART(TRIP_INDICATOR,''|'',3))>0

Modified By : Riya Batra
Modified Date: 11/21/2022
Version: 1.2
Purpose: FIX : ISSUE (DAASS-6516) - Trips are not getting created for records with GAME_CD as NULL

Modified By : Ram Modepalli
Modified Date: 02/07/2023
Version: 1.3
Purpose: FIX : Handled Guest_Unique_ID 0 records

Modified By : HEMANTH V
Modified Date: 08/21/2023
Version: 1.4
Purpose: To handling post date change in ratings_fact modified code in my_sql_command_6 and my_sql_command_7 (AND (FN.DELETE_FLG = ''Y'' or TD.TRANSACTION_START_DTTM ::DATE<>FN.BUSINESS_DT::DATE )) and (TRANSACTION_SUB_TYPE = IFF(TD.TRANSACTION_START_DTTM ::DATE<>TBL.TRANSACTION_START_DTTM::DATE,''TRANSACTION DATE CHANGED'',''VOIDED''))

Modified By : Sunita V
Modified Date: 06/09/2023
Version: 1.5
Purpose: To add property_cd in trip_detail table(search with text DETAIL_PROPERTY_CD for changes)

Modified By : Chris
Modified Date: 11/28/2026
Version: 1.6
Purpose: FIX : ISSUE (DAASI-3914) - WCL table ratings from Hexlite were missing from trips (search with text DAASI-3914 for changes)
Hexlite records an edit of a rating as a void row plus a new rating with the same start and end time. The rule in
my_sql_command_2_1 that matches a void to a rating by start and end time set the new rating aside as if it had been
voided, so it never reached a trip.
For the source systems listed in void_self_only_sources (HEXLITE-CMP) a void now cancels only itself:
1) my_sql_command_2_1 : the start and end time match is skipped when the void is from a listed source system
2) my_sql_command_3 second select : the same, where a void in the stream takes a rating that is already on a trip off it
3) my_sql_command_3 third select : a rating on a trip that is itself voided is now taken off its trip
SOURCE_SYSTEM_NM is carried in DAAS_TEMP.RATINGS_FACT_TMP and DAAS_TEMP.RATINGS_FACT_FINAL_TMP for this.
Ratings from every other source system follow the same rules as before.
#####################################################################################
*/

proc_output = "";
			
proc_step = "";
			
snowflake.execute( {sqlText: "USE WAREHOUSE " + WAREHOUSE_NAME} );
			
tag = BATCH_ID + "_RATING_DOMAIN_PIPELINE_PROC";
			
snowflake.execute( {sqlText: "ALTER SESSION SET QUERY_TAG = ''" + tag + "''" });

/*DAASI-3914 : source systems whose void rows cancel only themselves, as a quoted comma separated list*/
void_self_only_sources = "''HEXLITE-CMP''";

snowflake.execute( {sqlText: "CREATE OR REPLACE TABLE DAAS_TEMP.RATINGS_FACT_TMP AS SELECT RATINGS_FACT_SK, BUSINESS_DT, GUEST_UNIQUE_ID, PROPERTY_CD, TRANSACTION_NBR, RATING_STATUS_CD, START_TM, END_TM, GAME_TYPE_CD, DELETE_IND, UPDATED_DTTM, ''N'' AS DELETE_FLG, SOURCE_SYSTEM_NM FROM DAAS_CORE.RATINGS_FACT LIMIT 0;"});
snowflake.execute( {sqlText: "CREATE OR REPLACE TABLE DAAS_TEMP.RATINGS_FACT_FINAL_TMP AS   SELECT *,''Unmapped'' Mappin_Status  FROM DAAS_TEMP.RATINGS_FACT_TMP LIMIT 0;"} );
snowflake.execute( {sqlText: "TRUNCATE TABLE DAAS_TEMP.YET_TO_DELETE_TBL;"}); 
snowflake.execute( {sqlText: "TRUNCATE TABLE DAAS_TEMP.TRIP_RESULT_TMP_0;"});
snowflake.execute( {sqlText: "TRUNCATE TABLE DAAS_TEMP.TRIP_RESULT_TMP  ;"});
snowflake.execute( {sqlText: "TRUNCATE TABLE DAAS_TEMP.TRIP_RESULT_TEMP1;"});

try
{

	snowflake.execute( {sqlText: "BEGIN;" } );
			
	proc_step = "Data_Process";
			
			
	/*
	1) Identify Valid Winnet_id
	   Note: only transactions with valid Winnet_id will contribute to a trip
	2) Removing invalied property codes 
	*/
			
	my_sql_command_1 =`INSERT INTO DAAS_TEMP.RATINGS_FACT_TMP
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
		''N'' AS DELETE_FLG,
		RF.SOURCE_SYSTEM_NM /*DAASI-3914*/
	FROM
		DAAS_CORE.RATINGS_FACT_STREAM RF /* DAAS_CORE.RATINGS_FACT RF stream need to be replaced*/
	JOIN 
		DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV 
	ON
		RF.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK	
	WHERE
		/*RFV.GUEST_UNIQUE_ID != 0
		AND*/ IFNULL(RF.GAME_CD,'''') <> ''95'' /*v1.2 added IFNULL for handling records with GAME_CD NULL*/
		AND IFNULL(RF.GAME_TYPE_CD, '''')<> ''''
		AND METADATA$ACTION = ''INSERT''
		AND EXISTS 
		(
			SELECT
				1
			FROM
				DAAS_CORE.TRIP_CONFIG TC
			WHERE
				TC.PROPERTY_CD = RF.PROPERTY_CD
				AND ACTIVE_FLG = ''Y''
				AND EXISTS 
				(
					SELECT
						1
					FROM
						DAAS_COMMON.PROPERTY_MARKET_LKP LKP
					WHERE
					TC.PROPERTY_CD = LKP.PROPERTY_CD 
				) 
		)
	`;
							 
	statement1 = snowflake.createStatement( {sqlText: my_sql_command_1 } );					
	proc_output = my_sql_command_1;
	statement1.execute(); 
	get_Source_Rec_Count = snowflake.execute( {sqlText: "SELECT	COUNT(1) FROM DAAS_TEMP.RATINGS_FACT_TMP" } );
	get_Source_Rec_Count.next();
	Source_Rec_Count = get_Source_Rec_Count.getColumnValue(1);

	my_sql_command_1_1 = `INSERT INTO DAAS_CORE.TRIP_FILTERED_TXNS(TRANSACTION_TABLE_SK, TRANSACTION_TYPE, BATCH_ID)
	SELECT DISTINCT
		RATINGS_FACT_SK,
		''RATINGS'' AS TRANSACTION_TYPE,
		` + BATCH_ID + ` AS BATCH_ID
	FROM
		DAAS_TEMP.RATINGS_FACT_TMP RFT
	WHERE
		GUEST_UNIQUE_ID = 0
		AND NOT EXISTS
		(
			SELECT
				1
			FROM
				DAAS_CORE.TRIP_FILTERED_TXNS TFT
			WHERE
				RFT.RATINGS_FACT_SK = TFT.TRANSACTION_TABLE_SK
				AND TFT.TRANSACTION_TYPE = ''RATINGS''
				AND TFT.DELETE_IND = ''N''
		)
	`;

	statement1_1 = snowflake.createStatement( {sqlText: my_sql_command_1_1 } );					
	proc_output = my_sql_command_1_1;
	statement1_1.execute(); 

	my_sql_command_1_2 = `DELETE FROM DAAS_TEMP.RATINGS_FACT_TMP WHERE GUEST_UNIQUE_ID = 0`;

	statement1_2 = snowflake.createStatement( {sqlText: my_sql_command_1_2 } );					
	proc_output = my_sql_command_1_2;
	statement1_2.execute(); 	


	/*
		 updating DELETE_FLG to Y from void and delete_ind records 
	*/

	my_sql_command_2 =`UPDATE DAAS_TEMP.RATINGS_FACT_TMP TMP
	SET
		TMP.DELETE_FLG = ''Y''
	FROM
	(
		SELECT
			A.*,
			IFF( CONTAINS(VD.VALUE, RATING_STATUS_CD) = 1 OR A.DELETE_IND = ''Y'', ''Y'', ''N'') DELETE_FLG
		FROM
			DAAS_TEMP.RATINGS_FACT_TMP A
		JOIN 
			TABLE(DAAS_COMMON.TRIP_CONFIG_UDF(''RATING_STATUS_CD'', ''TRIP_TRIGGER'', '''', '''', ''GAMING_VOID_TRANSACTION'', BUSINESS_DT::DATE)) VD
		WHERE
			(CONTAINS(VALUE,RATING_STATUS_CD) OR A.DELETE_IND = ''Y'') 
	)TBL
	WHERE
		NVL(TMP.TRANSACTION_NBR,'''') = NVL(TBL.TRANSACTION_NBR,'''')
		AND TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
		AND TMP.PROPERTY_CD = TBL.PROPERTY_CD
	`;

	statement2 = snowflake.createStatement( {sqlText: my_sql_command_2 } );
	proc_output = my_sql_command_2;
	statement2.execute();
								  
	/*IF SAME Origiinal record there in the same stream then we are updating those recoreds to  delete_flag=''Y'' */

	my_sql_command_2_1 =`UPDATE DAAS_TEMP.RATINGS_FACT_TMP TMP
	SET
		TMP.DELETE_FLG = ''Y''
	FROM
		DAAS_TEMP.RATINGS_FACT_TMP TBL
	WHERE
		TMP.GUEST_UNIQUE_ID = TBL.GUEST_UNIQUE_ID
		AND TMP.PROPERTY_CD = TBL.PROPERTY_CD
		AND (
				(
					NVL(TMP.START_TM,''0''::TIME) = NVL(TBL.START_TM,''0''::TIME)
					AND NVL(TMP.END_TM,''0''::TIME) = NVL(TBL.END_TM,''0''::TIME)
					AND NVL(TBL.SOURCE_SYSTEM_NM,'''') NOT IN (` + void_self_only_sources + `) /*DAASI-3914 a void from these source systems cancels only itself*/
				)
				OR NVL(TMP.TRANSACTION_NBR,'''') = NVL(TBL.TRANSACTION_NBR,'''')
			)
		AND TMP.RATING_STATUS_CD <> TBL.RATING_STATUS_CD
		AND TMP.BUSINESS_DT = TBL.BUSINESS_DT
		AND TBL.DELETE_FLG = ''Y''	
	`;

	statement2_1 = snowflake.createStatement( {sqlText: my_sql_command_2_1 } );
	proc_output = my_sql_command_2_1;
	statement2_1.execute();
								  
	/*For void/delete records Identify original record (if applicable)  */				
								  
	my_sql_command_3 =`INSERT INTO DAAS_TEMP.RATINGS_FACT_FINAL_TMP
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
			''Unmapped''
		FROM
			DAAS_TEMP.RATINGS_FACT_TMP RF_TEMP
		JOIN 
			TABLE(DAAS_COMMON.TRIP_CONFIG_UDF(''GAME_TYPE_CODE'', ''TRIP_TRIGGER'', '''', '''', ''GAMING_OPEN_TRANSACTION'', RF_TEMP.BUSINESS_DT::DATE)) TPT
		WHERE
			DELETE_FLG != ''Y''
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
			''Y'' DELETE_FLG,
			NEW.SOURCE_SYSTEM_NM, /*DAASI-3914*/
			''Unmapped''
		FROM
			DAAS_CORE.RATINGS_FACT NEW
		JOIN 
			DAAS_CORE_GAMING_VW.RATINGS_FACT_VW RFV 
		ON
			NEW.RATINGS_FACT_SK=RFV.RATINGS_FACT_SK
		JOIN
			TABLE(DAAS_COMMON.TRIP_CONFIG_UDF(''GAME_TYPE_CODE'',''TRIP_TRIGGER'','''','''',''GAMING_OPEN_TRANSACTION'',NEW.BUSINESS_DT::DATE)) TPT 					
		WHERE EXISTS
		(
			SELECT
				1
			FROM
				DAAS_TEMP.RATINGS_FACT_TMP RF_TEMP
			WHERE
				RATING_STATUS_CD IN (''V'')
				AND (
						(
							NVL(RF_TEMP.START_TM,''0''::TIME) = NVL(NEW.START_TM,''0''::TIME)
							AND NVL(RF_TEMP.END_TM,''0''::TIME) = NVL(NEW.END_TM,''0''::TIME)
							AND NVL(RF_TEMP.SOURCE_SYSTEM_NM,'''') NOT IN (` + void_self_only_sources + `) /*DAASI-3914 a void from these source systems cancels only itself*/
						)
						OR NVL(RF_TEMP.TRANSACTION_NBR,'''') = NVL(NEW.TRANSACTION_NBR,'''')
					)
					AND RF_TEMP.GUEST_UNIQUE_ID = RFV.GUEST_UNIQUE_ID
					AND RF_TEMP.PROPERTY_CD = NEW.PROPERTY_CD
					AND RF_TEMP.BUSINESS_DT = NEW.BUSINESS_DT
					AND RF_TEMP.DELETE_FLG = ''Y'' 
		)
		AND EXISTS 
		(
			SELECT
				1
			FROM
				DAAS_CORE.TRIP_DETAIL TD
			WHERE
				NEW.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK  
				AND TD.TRANSACTION_TYPE = ''RATINGS''
				AND TD.DELETE_IND = ''N''
		)
		AND NEW.RATING_STATUS_CD NOT IN (''V'')
		AND RFV.RATING_STATUS_CD NOT IN (''V'')
		AND LENGTH(RFV.GUEST_UNIQUE_ID) = 11
		AND CONTAINS(TPT.VALUE, NEW.GAME_TYPE_CD)
		AND CONTAINS(TPT.VALUE, RFV.GAME_TYPE_CD)
		AND EXISTS 
		(
			SELECT
				1
			FROM
				DAAS_TEMP.RATINGS_FACT_TMP TMP
			WHERE
				TMP.BUSINESS_DT = NEW.BUSINESS_DT
				AND TMP.GUEST_UNIQUE_ID = NEW.GUEST_UNIQUE_ID
				AND TMP.PROPERTY_CD = NEW.PROPERTY_CD 
		)
		
		UNION ALL
			
		SELECT
			RF_TEMP.*,
			''Unmapped''
		FROM
			DAAS_TEMP.RATINGS_FACT_TMP RF_TEMP
		JOIN 
			TABLE(DAAS_COMMON.TRIP_CONFIG_UDF(''GAME_TYPE_CODE'', ''TRIP_TRIGGER'', '''', '''', ''GAMING_OPEN_TRANSACTION'', RF_TEMP.BUSINESS_DT::DATE)) TPT
		WHERE
			DELETE_FLG = ''Y''
			AND CONTAINS(TPT.VALUE, RF_TEMP.GAME_TYPE_CD)
			AND (RF_TEMP.DELETE_IND = ''Y'' OR RF_TEMP.RATING_STATUS_CD = ''E'')
			AND (RF_TEMP.RATING_STATUS_CD NOT IN (''V'') OR NVL(RF_TEMP.SOURCE_SYSTEM_NM,'''') IN (` + void_self_only_sources + `)) /*DAASI-3914 a rating on a trip that is itself voided comes off its trip*/
			AND EXISTS 
			(
				SELECT
					1
				FROM
					DAAS_CORE.TRIP_DETAIL TD
				WHERE
					RF_TEMP.RATINGS_FACT_SK = TD.TRANSACTION_TABLE_SK  
					AND  TD.TRANSACTION_TYPE = ''RATINGS''
					AND TD.DELETE_IND = ''N''
			)
	)	
	`;

	statement3 = snowflake.createStatement( {sqlText: my_sql_command_3 } );				
	proc_output = my_sql_command_3;				
	statement3.execute();
						

	/*
	 Update Modified Date in trip detail record for the transaction_id(srg_key) 
	 
	*/
	 my_sql_command_4 =`
	UPDATE
		DAAS_CORE.TRIP_DETAIL TD
	SET
		TD.TRANSACTION_MODIFIED_DTTM = RFT.UPDATED_DTTM ,
		TD.UPDATED_DTTM = CURRENT_TIMESTAMP(),
		TD.UPDATED_BY = CURRENT_USER(),
		TD.BATCH_ID =` + BATCH_ID + `,
		TD.LAST_DML_CD = ''U''
	FROM
		DAAS_TEMP.RATINGS_FACT_FINAL_TMP RFT
	WHERE
		TRANSACTION_TABLE_SK = RFT.RATINGS_FACT_SK
		AND TD.TRANSACTION_TABLE = ''RATINGS_FACT''
		AND DELETE_FLG = ''N''
		AND TD.DELETE_IND = ''N''
	`;
					
	statement4 = snowflake.createStatement( {sqlText: my_sql_command_4 } );
	proc_output = my_sql_command_4;
	statement4.execute();
					
	my_sql_command_5 =` UPDATE
		DAAS_TEMP.RATINGS_FACT_FINAL_TMP RFT
	SET
		RFT.Mappin_Status = ''mapped''
	FROM
		DAAS_CORE.TRIP_DETAIL TD
	WHERE
		TRANSACTION_TABLE_SK = RFT.RATINGS_FACT_SK
		AND TD.TRANSACTION_TABLE = ''RATINGS_FACT''
		AND DELETE_FLG = ''N''
		AND TD.DELETE_IND = ''N''
	`;

	statement5 = snowflake.createStatement( {sqlText: my_sql_command_5 } );
	proc_output = my_sql_command_5;
	statement5.execute();

	/*
	  keeping all  DELETE_FLG Y recoreds to temp table 
	*/
				  
my_sql_command_6 =`INSERT INTO DAAS_TEMP.YET_TO_DELETE_TBL
(
TRIP_DETAIL_ID,
TRIP_MASTER_ID,
TRANSACTION_TABLE_SK,
TRANSACTION_TABLE,
TRANSACTION_TYPE,
TRANSACTION_SUB_TYPE,
TRANSACTION_START_DTTM,
TRANSACTION_END_DTTM,
BUSINESS_START_DT,
BUSINESS_END_DT,
TRANSACTION_MODIFIED_DTTM,
DELETE_IND,
CREATED_DTTM,
CREATED_BY,
UPDATED_DTTM,
UPDATED_BY,
BATCH_ID,
REPLAY_COUNTER,
LAST_DML_CD,
GUEST_UNIQUE_ID,
PROPERTY_CD
)
SELECT
TD.TRIP_DETAIL_ID,
TD.TRIP_MASTER_ID,
TD.TRANSACTION_TABLE_SK,
TD.TRANSACTION_TABLE,
TD.TRANSACTION_TYPE,
TD.TRANSACTION_SUB_TYPE,
TD.TRANSACTION_START_DTTM,
TD.TRANSACTION_END_DTTM,
TD.BUSINESS_START_DT,
TD.BUSINESS_END_DT,
TD.TRANSACTION_MODIFIED_DTTM,
TD.DELETE_IND,
TD.CREATED_DTTM,
TD.CREATED_BY,
TD.UPDATED_DTTM,
TD.UPDATED_BY,
TD.BATCH_ID,
TD.REPLAY_COUNTER,
TD.LAST_DML_CD,
GUEST_UNIQUE_ID,
FN.PROPERTY_CD		
	FROM
		DAAS_CORE.TRIP_DETAIL TD
	JOIN 
		DAAS_TEMP.RATINGS_FACT_FINAL_TMP FN 
	ON
		TD.TRANSACTION_TABLE_SK = FN.RATINGS_FACT_SK    
		AND  TD.TRANSACTION_TYPE = ''RATINGS''
		AND TD.DELETE_IND = ''N''
		/*AND FN.DELETE_FLG = ''Y''*/
		AND (FN.DELETE_FLG = ''Y'' or TD.TRANSACTION_START_DTTM ::DATE<>FN.BUSINESS_DT::DATE );`;	



	
					
	statement6 = snowflake.createStatement( {sqlText: my_sql_command_6 } );
	proc_output = my_sql_command_6;
	statement6.execute();
			
	/*
		 Soft delete trip detail record identified in  before step 
	*/	
				
	my_sql_command_7 =`UPDATE DAAS_CORE.TRIP_DETAIL TD
	SET
		DELETE_IND = ''Y'' ,
		/*TRANSACTION_SUB_TYPE = ''VOIDED'',*/
		TRANSACTION_SUB_TYPE = IFF(TD.TRANSACTION_START_DTTM ::DATE<>TBL.TRANSACTION_START_DTTM::DATE,''TRANSACTION DATE CHANGED'',''VOIDED''),
		TD.UPDATED_DTTM = CURRENT_TIMESTAMP(),
		TD.UPDATED_BY = CURRENT_USER(),
		TD.BATCH_ID =` + BATCH_ID + `,
		TD.LAST_DML_CD = ''U''
	FROM
		DAAS_TEMP.YET_TO_DELETE_TBL TBL
	WHERE
		TD.TRIP_DETAIL_ID = TBL.TRIP_DETAIL_ID
		AND TD.TRANSACTION_TABLE_SK = TBL.TRANSACTION_TABLE_SK  
		AND TD.TRANSACTION_TYPE=''RATINGS''
		AND TD.DELETE_IND = ''N''
	`;	
				
	statement7 = snowflake.createStatement( {sqlText: my_sql_command_7 } );
	proc_output = my_sql_command_7;
	statement7.execute();
						
	/*
		Identify if any other active trip detail records are present for the same  transaction_start_dt and inserting to trip_recalc_queue
	*/				
	my_sql_command_8 =`INSERT INTO DAAS_CORE.TRIP_RECALC_QUEUE 
	( 
		TRIP_MASTER_ID,
		STATUS,
		BATCH_ID,
		CREATED_DTTM,
		CREATED_BY,
		UPDATED_DTTM,
		UPDATED_BY
	)
	SELECT
		DISTINCT TRIP_MASTER_ID,
		''PENDING'',
		` + BATCH_ID + `,
		CURRENT_TIMESTAMP() CREATED_DTTM,
		CURRENT_USER() CREATED_BY,
		CURRENT_TIMESTAMP() UPDATED_DTTM,
		CURRENT_USER() UPDATED_BY
	FROM
		DAAS_TEMP.YET_TO_DELETE_TBL TBL
	WHERE
		NOT EXISTS
		(
			SELECT
				1
			FROM
				DAAS_CORE.TRIP_DETAIL TD
			WHERE
				TBL.TRANSACTION_START_DTTM = TD.TRANSACTION_START_DTTM
				AND TBL.TRIP_MASTER_ID = TD.TRIP_MASTER_ID 
				AND TD.TRANSACTION_TYPE=''RATINGS''
				AND TD.DELETE_IND = ''N''
		)		
	`;	
						  
	statement8 = snowflake.createStatement( {sqlText: my_sql_command_8 } );			
	proc_output = my_sql_command_8;
	statement8.execute();
						
						
	/*
		Updating  processed record to mapped status in temp table 
	*/			
						
	my_sql_command_8_1 =`UPDATE DAAS_TEMP.RATINGS_FACT_FINAL_TMP RFT SET RFT.MAPPIN_STATUS = ''mapped'' WHERE DELETE_FLG=''Y''`;	
						
	statement8_1 = snowflake.createStatement( {sqlText: my_sql_command_8_1 } );
	proc_output = my_sql_command_8_1;
	statement8_1.execute();
		
	/*
	  populate 2  more records ( market and enterprise ) for all unmapped status records 
	*/	
						
	my_sql_command_9 =`INSERT INTO DAAS_TEMP.TRIP_RESULT_TMP_0
	(GUEST_UNIQUE_ID,
	PROPERTY_CD,
	DETAIL_PROPERTY_CD,
	TRIP_TYPE,
	MARKET_CD,
	TRANSACTION_TABLE_SK,
	TRANSACTION_TABLE,
	TRANSACTION_TYPE,
	TRANSACTION_START_DTTM,
	TRANSACTION_END_DTTM,
	BUSINESS_START_DT,
	BUSINESS_END_DT,
	TRANSACTION_MODIFIED_DTTM)
	SELECT DISTINCT
		GUEST_UNIQUE_ID,
		IFF(COLUMN1 = ''PROPERTY'',PROPERTY_CD,''N/A'') PROPERTY_CD,
		PROPERTY_CD DETAIL_PROPERTY_CD,        	
		COLUMN1 AS TRIP_TYPE,
		IFF(COLUMN1 = ''MARKET'',MARKET_CD,''N/A'') MARKET_CD,
		RATINGS_FACT_SK AS TRANSACTION_TABLE_SK,
		''RATINGS_FACT'' AS TRANSACTION_TABLE,
		''RATINGS'' AS TRANSACTION_TYPE,
		BUSINESS_DT AS TRANSACTION_START_DTTM,
		BUSINESS_DT AS TRANSACTION_END_DTTM,
		BUSINESS_DT AS BUSINESS_START_DT,
		BUSINESS_DT AS BUSINESS_END_DT,
		UPDATED_DTTM AS TRANSACTION_MODIFIED_DTTM
	FROM
	(
		SELECT
			FIN.*,
			COLUMN1,
			''N/A'' AS MARKET_CD
		FROM
			DAAS_TEMP.RATINGS_FACT_FINAL_TMP FIN
		JOIN 
			(SELECT * FROM (VALUES(''PROPERTY''),(''ENTERPRISE''))) PME
		/*WHERE
			FIN.Mappin_Status = ''Unmapped'' */
		WHERE FIN.DELETE_IND =''N''
		UNION ALL
		SELECT
			FIN.*,
			''MARKET'' AS COLUMN1,
			MARKET_CD
		FROM
			DAAS_TEMP.RATINGS_FACT_FINAL_TMP FIN	
		LEFT JOIN 
			DAAS_COMMON.PROPERTY_MARKET_LKP 
		ON
			FIN.PROPERTY_CD = PROPERTY_MARKET_LKP.PROPERTY_CD
		/*WHERE
			FIN.Mappin_Status = ''Unmapped'' */
		WHERE FIN.DELETE_IND =''N''
	)
	`;	

	statement9 = snowflake.createStatement( {sqlText: my_sql_command_9 } );
	proc_output = my_sql_command_9;
	statement9.execute();	
			 
							  
	/*passing above step records to   to ITERATION 3 */			
			 

	my_sql_command_10 =`CALL DAAS_COMMON.TRIP_IDENTIFIER_PROC(` + BATCH_ID + `,''` + SHARD_NAME + `'',''DAAS_TEMP.TRIP_RESULT_TMP_0'',''DAAS_TEMP.TRIP_RESULT_TMP'',''RATINGS'')`; 
	statement10 = snowflake.createStatement( {sqlText: my_sql_command_10 } );
	proc_output = my_sql_command_10;	
	statment_trip_result=statement10.execute();	
	statment_trip_result.next(); 
	out=statment_trip_result.getColumnValue(1);
	if(out == "FAILURE") throw "FAILURE_FROM_TRIP_FUNCTION";			
						
	/*based on result from iteration 3  we are updating or inserting to trip tables */			

	my_sql_command_11 =`UPDATE DAAS_CORE.TRIP_MASTER TM
	SET
		TM.TRIP_END_DT = SPLIT_PART(TRIP_INDICATOR,''|'',3) ,
		TM.UPDATED_DTTM = CURRENT_TIMESTAMP(),
		TM.UPDATED_BY = CURRENT_USER(),
		TM.BATCH_ID =` + BATCH_ID + `,
		TM.LAST_DML_CD = ''U''
	FROM
	(
		SELECT 
			* 
		FROM 
		(
			SELECT  
				RT.GUEST_UNIQUE_ID,
				RT.PROPERTY_CD,
				RT.MARKET_CD,
				RT.TRIP_TYPE,
				RT.TRIP_INDICATOR,
				ROW_NUMBER() OVER (PARTITION BY SPLIT_PART(RT.TRIP_INDICATOR,''|'',2) ORDER BY SPLIT_PART(RT.TRIP_INDICATOR,''|'',3) DESC) RNUMBER 
			FROM 
				DAAS_TEMP.TRIP_RESULT_TMP RT
		)RT 
		WHERE 
			RNUMBER=1
	)RT
	WHERE
		SPLIT_PART(TRIP_INDICATOR,''|'', 1) = ''Y''
		AND TM.TRIP_MASTER_ID = IFF(LENGTH(SPLIT_PART(TRIP_INDICATOR,''|'', 2)) = 0, 0, SPLIT_PART(TRIP_INDICATOR,''|'',2))
		AND TM.DELETE_IND = ''N''
		AND LENGTH(SPLIT_PART(TRIP_INDICATOR, ''|'', 3)) > 0
	`; 
					  
	statement11 = snowflake.createStatement( {sqlText: my_sql_command_11 } );
	proc_output = my_sql_command_11;
	statement11.execute();	
					  
	my_sql_command_12 =` INSERT INTO DAAS_CORE.TRIP_DETAIL 
	( 
		TRIP_DETAIL_ID,
		TRIP_MASTER_ID,
		TRANSACTION_TABLE_SK,
		PROPERTY_CD,
		TRANSACTION_TABLE,
		TRANSACTION_TYPE,
		TRANSACTION_SUB_TYPE,
		TRANSACTION_START_DTTM,
		TRANSACTION_END_DTTM,
		BUSINESS_START_DT,
		BUSINESS_END_DT,
		TRANSACTION_MODIFIED_DTTM,
		DELETE_IND,
		CREATED_DTTM,
		CREATED_BY,
		UPDATED_DTTM,
		UPDATED_BY,
		BATCH_ID,
		LAST_DML_CD
	)
	SELECT
		DAAS_CORE.TRIP_DETAIL_SEQ.NEXTVAL AS TRIP_DETAIL_ID,
		TRIP_MASTER_ID TRIP_MASTER_ID,
		TRANSACTION_TABLE_SK,		
		DETAIL_PROPERTY_CD,
		TRANSACTION_TABLE,
		''RATINGS'' TRANSACTION_TYPE,
		''OPENED'' TRANSACTION_SUB_TYPE,
		TRANSACTION_START_DTTM,
		TRANSACTION_END_DTTM,
		BUSINESS_START_DT,
		BUSINESS_END_DT,
		TRANSACTION_MODIFIED_DTTM,
		''N'' DELETE_IND,
		CURRENT_TIMESTAMP AS CREATED_DTTM,
		CURRENT_USER AS CREATED_BY,
		CURRENT_TIMESTAMP AS UPDATED_DTTM,
		CURRENT_USER AS UPDATED_BY,
		` + BATCH_ID + ` BATCH_ID,
		''I''
	FROM
	(
		SELECT DISTINCT  
			RT.GUEST_UNIQUE_ID,
			RT.PROPERTY_CD,
			RT.DETAIL_PROPERTY_CD,
			RT.TRIP_TYPE,
			RT.MARKET_CD,
			RT.TRANSACTION_TABLE_SK,
			RT.TRANSACTION_TABLE,
			RT.TRANSACTION_TYPE,
			RT.TRANSACTION_START_DTTM,
			RT.TRANSACTION_END_DTTM,
			RT.BUSINESS_START_DT,
			RT.BUSINESS_END_DT,
			RT.TRANSACTION_MODIFIED_DTTM,
			TM.TRIP_MASTER_ID
		FROM
			DAAS_TEMP.TRIP_RESULT_TMP RT
		JOIN 
			DAAS_CORE.TRIP_MASTER TM 
		ON
			RT.GUEST_UNIQUE_ID = TM.GUEST_UNIQUE_ID
			AND TM.TRIP_TYPE = RT.TRIP_TYPE
			AND TM.PROPERTY_CD = RT.PROPERTY_CD
			AND TM.MARKET_CD = RT.MARKET_CD
			AND RT.BUSINESS_START_DT BETWEEN TM.TRIP_start_DT AND TM.TRIP_END_DT
			AND TM.DELETE_IND = ''N''
		WHERE 
			SPLIT_PART(TRIP_INDICATOR,''|'', 1) = ''Y'' 
			AND NOT EXISTS 
			(
				SELECT 
					1 
				FROM 
					DAAS_CORE.TRIP_DETAIL TD  
				WHERE 
					RT.TRANSACTION_TABLE_SK = TD.TRANSACTION_TABLE_SK 
					AND TM.TRIP_MASTER_ID = TD.TRIP_MASTER_ID  
					AND TD.TRANSACTION_TABLE = ''RATINGS_FACT'' 
					AND TD.DELETE_IND = ''N''
			)
	)
	`;		 
	 
	statement12 = snowflake.createStatement( {sqlText: my_sql_command_12} );					
	proc_output = my_sql_command_12;
	statement12.execute();	
			 
	/*
		Updating  processed record to mapped status in temp table 
	*/			
		
	my_sql_command_13 =` UPDATE DAAS_TEMP.RATINGS_FACT_FINAL_TMP RFT
	SET
		RFT.MAPPIN_STATUS = ''mapped''
	WHERE
		EXISTS 
	(
		SELECT
			1
		FROM
			DAAS_TEMP.TRIP_RESULT_TMP TMP
		WHERE
			TMP.TRANSACTION_TABLE_SK = RFT.RATINGS_FACT_SK
			AND SPLIT_PART(TRIP_INDICATOR,''|'', 1) = ''Y''
	)	
	`;				
				
	statement13 = snowflake.createStatement( {sqlText: my_sql_command_13} );				
	proc_output = my_sql_command_13;
	statement13.execute();		
						
	 /*passing unmapped record to ITERATION 4 SP */
	  
	my_sql_command_14 =`CALL DAAS_COMMON.TRIP_FIND_START_DATE_END_DATE_PROC(` + BATCH_ID + `,''` + SHARD_NAME + `'',''DAAS_TEMP.TRIP_RESULT_TMP'',''DAAS_TEMP.TRIP_RESULT_TEMP1'')`;	
			 
	statement14 = snowflake.createStatement( {sqlText: my_sql_command_14} );
	proc_output = my_sql_command_14;
	statment_trip_result1=statement14.execute();
	statment_trip_result1.next(); 
	out1=statment_trip_result1.getColumnValue(1);

	if(out1 == "FAILURE") throw "FAILURE_FROM_TRIP_FUNCTION";				
		
	/* based on  ITERATION 4 SP out put we are inserting new trip to trip tables */	

	my_sql_command_15 =`INSERT INTO DAAS_CORE.TRIP_MASTER 
	( 
		TRIP_MASTER_ID ,
		GUEST_UNIQUE_ID,
		PROPERTY_CD,
		MARKET_CD,
		TRIP_TYPE,
		TRIP_START_DT,
		TRIP_END_DT,
		DELETE_IND,
		CREATED_DTTM,
		CREATED_BY,
		UPDATED_DTTM,
		UPDATED_BY,
		BATCH_ID,
		LAST_DML_CD	
	)
	SELECT
		DAAS_CORE.TRIP_MASTER_SEQ.NEXTVAL AS TRIP_MASTER_ID ,
		GUEST_UNIQUE_ID GUEST_UNIQUE_ID,
		PROPERTY_CD,
		MARKET_CD,
		TRIP_TYPE,
		TRIP_START_DT,
		TRIP_END_DT,
		''N'' AS DELETE_IND ,
		CURRENT_TIMESTAMP AS CREATED_DTTM,
		CURRENT_USER AS CREATED_BY,
		CURRENT_TIMESTAMP AS UPDATED_DTTM,
		CURRENT_USER AS UPDATED_BY ,
		` + BATCH_ID + ` AS BATCH_ID,
		''I''
	FROM
	(
		SELECT
			DISTINCT GUEST_UNIQUE_ID,
			PROPERTY_CD,
			MARKET_CD,
			TRIP_TYPE,
			TRIP_START_DT,
			TRIP_END_DT
		FROM
			DAAS_TEMP.TRIP_RESULT_TEMP1
	)
	`; 

	statement15 = snowflake.createStatement( {sqlText: my_sql_command_15} );
	proc_output = my_sql_command_15;
	statement15.execute();	
						
	my_sql_command_16 =`INSERT INTO DAAS_CORE.TRIP_DETAIL 
	( 
		TRIP_DETAIL_ID,
		TRIP_MASTER_ID,
		TRANSACTION_TABLE_SK,
		PROPERTY_CD,
		TRANSACTION_TABLE,
		TRANSACTION_TYPE,
		TRANSACTION_SUB_TYPE,
		TRANSACTION_START_DTTM,
		TRANSACTION_END_DTTM,
		BUSINESS_START_DT,
		BUSINESS_END_DT,
		TRANSACTION_MODIFIED_DTTM,
		DELETE_IND,
		CREATED_DTTM,
		CREATED_BY,
		UPDATED_DTTM,
		UPDATED_BY,
		BATCH_ID,
		LAST_DML_CD
	)
	SELECT
		DAAS_CORE.TRIP_DETAIL_SEQ.NEXTVAL AS TRIP_DETAIL_ID,
		TRIP_MASTER_ID TRIP_MASTER_ID,
		TRANSACTION_TABLE_SK,
		DETAIL_PROPERTY_CD,
		TRANSACTION_TABLE,
		''RATINGS'' AS TRANSACTION_TYPE,
		''OPENED'' AS TRANSACTION_SUB_TYPE,
		TRANSACTION_START_DTTM,
		TRANSACTION_END_DTTM,
		BUSINESS_START_DT,
		BUSINESS_END_DT,
		TRANSACTION_MODIFIED_DTTM,
		''N'' AS DELETE_IND,
		CURRENT_TIMESTAMP AS CREATED_DTTM,
		CURRENT_USER AS CREATED_BY,
		CURRENT_TIMESTAMP AS UPDATED_DTTM,
		CURRENT_USER AS UPDATED_BY,
		` + BATCH_ID + ` AS BATCH_ID,
		''I''
	FROM
	(
		SELECT DISTINCT  
			RT.GUEST_UNIQUE_ID,
			RT.PROPERTY_CD,
			RT.DETAIL_PROPERTY_CD,
			RT.TRIP_TYPE,
			RT.MARKET_CD,
			RT.TRANSACTION_TABLE_SK,
			RT.TRANSACTION_TABLE,
			RT.TRANSACTION_TYPE,
			RT.TRANSACTION_START_DTTM,
			RT.TRANSACTION_END_DTTM,
			RT.BUSINESS_START_DT,
			RT.BUSINESS_END_DT,
			RT.TRANSACTION_MODIFIED_DTTM,
			RT.MAPPING_STATUS,
			RT.TRIP_START_DT,
			RT.TRIP_END_DT,
			TM.TRIP_MASTER_ID
		FROM
			DAAS_TEMP.TRIP_RESULT_TEMP1 RT
		JOIN 
			DAAS_CORE.TRIP_MASTER TM 
		ON
			RT.GUEST_UNIQUE_ID = TM.GUEST_UNIQUE_ID
			AND TM.TRIP_TYPE = RT.TRIP_TYPE
			AND TM.PROPERTY_CD = RT.PROPERTY_CD
			AND TM.MARKET_CD = RT.MARKET_CD
			AND RT.BUSINESS_START_DT BETWEEN TM.TRIP_start_DT AND TM.TRIP_END_DT
			AND TM.DELETE_IND = ''N''
	)
	`;		
			 
	statement16 = snowflake.createStatement( {sqlText: my_sql_command_16} );
	proc_output = my_sql_command_16;
	statement16.execute();	
	snowflake.execute( {sqlText: "COMMIT;" } ); 

			  
	/*Identify Core Record_Count based on batch_id, LAST_DML_CD*/
			
	get_Master_Count = snowflake.execute( {sqlText: "SELECT NVL(SUM(CASE WHEN LAST_DML_CD = ''U'' THEN 1 ELSE 0 END), 0) AS UPDATE_COUNT,  NVL(SUM(CASE WHEN LAST_DML_CD = ''I'' THEN 1 ELSE 0 END), 0) AS INSERT_COUNT FROM DAAS_CORE.TRIP_MASTER WHERE BATCH_ID = " + BATCH_ID + "" } );
	get_Master_Count.next();
	Master_Update_Count = get_Master_Count.getColumnValue(1);
	Master_Insert_Count = get_Master_Count.getColumnValue(2);

	get_Detail_Count = snowflake.execute( {sqlText: "SELECT NVL(SUM(CASE WHEN LAST_DML_CD = ''U'' THEN 1 ELSE 0 END), 0) AS UPDATE_COUNT,  NVL(SUM(CASE WHEN LAST_DML_CD = ''I'' THEN 1 ELSE 0 END), 0) AS INSERT_COUNT FROM DAAS_CORE.TRIP_DETAIL WHERE BATCH_ID = " + BATCH_ID + "" } );
	get_Detail_Count.next();
	Detail_Update_Count = get_Detail_Count.getColumnValue(1);
	Detail_Insert_Count = get_Detail_Count.getColumnValue(2);

			
	/*Call Update_Batch_Metrics for each inserting each count metrics*/
			
	call_source_rec_count = snowflake.execute({sqlText: "CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_METRICS_PROC(''" + BATCH_ID + "'' , ''" + SHARD_NAME + "'', ''Source_Rec_Count'', ''" + Source_Rec_Count + "'')" });
	call_master_insert_count = snowflake.execute({sqlText:"CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_METRICS_PROC(''" + BATCH_ID + "'' , ''" + SHARD_NAME + "'', ''Master_Insert_Count'' , ''" + Master_Insert_Count + "'')" });
	call_master_update_count = snowflake.execute({sqlText:"CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_METRICS_PROC(''" + BATCH_ID + "'' , ''" + SHARD_NAME + "'', ''Master_Update_Count'' , ''" + Master_Update_Count + "'')" });
	call_detail_insert_count = snowflake.execute({sqlText:"CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_METRICS_PROC(''" + BATCH_ID + "'' , ''" + SHARD_NAME + "'', ''Detail_Insert_Count'' , ''" + Detail_Insert_Count + "'')" });
	call_detail_update_count = snowflake.execute({sqlText:"CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_METRICS_PROC(''" + BATCH_ID + "'' , ''" + SHARD_NAME + "'', ''Detail_Update_Count'' , ''" + Detail_Update_Count + "'')" });

	call_source_rec_count.next();
	call_master_insert_count.next();
	call_master_update_count.next();
	call_detail_insert_count.next();
	call_detail_update_count.next();

	get_val_source_count = call_source_rec_count.getColumnValue(1);
	get_val_master_insert_count = call_master_insert_count.getColumnValue(1);
	get_val_master_update_count = call_master_update_count.getColumnValue(1);
	get_val_detail_insert_count = call_detail_insert_count.getColumnValue(1);
	get_val_detail_update_count = call_detail_update_count.getColumnValue(1);

	/*Error Handling if Metrics Update Failed*/
	if (get_val_source_count.includes("SUCCESS") != true || get_val_master_insert_count.includes("SUCCESS") != true || get_val_master_update_count.includes("SUCCESS") != true || get_val_detail_insert_count.includes("SUCCESS") != true || get_val_detail_update_count.includes("SUCCESS") != true) 
	{ 
		proc_output = "SOURCE COUNT METRIC STATUS: " + get_val_source_count + "\\nMASTER INSERT COUNT METRIC STATUS: " + get_val_master_insert_count + + "\\nMASTER UPDATE COUNT METRIC STATUS: " + get_val_master_update_count +"\\nDETAIL INSERT COUNT METRIC STATUS: " + get_val_detail_insert_count + "\\nDETAIL UPDATE COUNT METRIC STATUS: " + get_val_detail_update_count +"\\nFAILURE RETURNED FROM METRICS";
	}
	else
	{
		proc_output = "SUCCESS";
	}

	/*Commit the Update_Metrics Step */
	snowflake.execute( {sqlText: "COMMIT" } ); 

	proc_output = "SUCCESS";
}
catch (err) 
{  
	if(err.message=="FAILURE_FROM_TRIP_FUNCTION") 
	{	
		proc_output = "FAILURE_FROM_TRIP_FUNCTION";
	} 
	else 
	{
		proc_output = "FAILURE";
	}
	
	error_code = "Failed: Code: " + err.code + "  State: " + err.state;
	error_message = "\\n  Message: " + err.message + "\\nStack Trace:\\n" + err.stackTraceTxt;
	error_message = error_message.replace(/["''"]/g, "");
	
	if ( proc_step == "Data_Process")
	{
		/*CALL BATCH_CONTROL_UPDATE_BATCH_ERROR_LOG_PROC*/
					 
		my_sql_command_17 = "CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_ERROR_LOG_PROC (''" + BATCH_ID + "'',''" + SHARD_NAME + "'',''" + error_code + "'',''" + error_message + "'','''','''',''FATAL'',''" + tag + "_" + proc_step +"'')"	
	}
	else 
	{
		my_sql_command_17 = "CALL DAAS_COMMON.BATCH_CONTROL_UPDATE_BATCH_ERROR_LOG_PROC (''" + BATCH_ID + "'',''" + SHARD_NAME + "'',''" + error_code + "'',''" + error_message + "'','''','''',''INFORMATIONAL'',''" + tag + "_" + proc_step +"'')"
	}
	snowflake.execute( {sqlText: "ROLLBACK" } );
	snowflake.execute( {sqlText: my_sql_command_17});	
}
return proc_output ;
';
