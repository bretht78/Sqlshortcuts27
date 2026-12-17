/* ---------------------------------------------------------------------------
   DAASI-2782: proof that the updated TABLE_GAME_SUM_VW will work in Prod.
   Prod dry run, all 20 properties. Version of 2026-12-17.
   Read-only: it creates nothing and changes nothing.

   What this proves
     This query runs the view's own SQL as a plain SELECT against the live
     Prod tables, so what it returns is what the view will return once it
     is deployed. For each property it then sets the six new fields beside
     the same dollars added up straight from the source table, CMPTST.
     DIFFERENCE is 0.00 on a row when every dollar for that property has
     landed in exactly one field.

   Where the view's SQL is
     Between the two marker lines further down. It is the view file in the
     pull request, from WITH CMPTS_RAW to its last line, with nothing
     changed. It reads each property's bucket names from the silver table
     DAAS_RAW_HETCMS.SYPCN_RAW.
     (A bucket is one of the numbered categories that table dollars such as
     match play, coupons and promo chips are booked to. Each property names
     four of them itself.)

   How to run it
     Select DAAS_PROD as the database and run the one statement.

   What it returns
     One row for each of the 20 properties whose bucket names were loaded,
     then one row that adds together every other property.
     Dates: May 1 through November 20, 2026. These are the dates of the dry
     run of 11/23, kept so the two results can be laid side by side. The
     validation run after the deploy uses the same dates.

     The six new fields come first, then:
     VIEW_DOLLARS     the five stored fields added together (MP_DB_PC_50
                      is left out, because it is half of MP_DB_PC_100)
     SOURCE_DOLLARS   the bucket amounts in CMPTST for the same property
                      and dates (latest version of each amount, deletes
                      left out)
     DIFFERENCE       SOURCE_DOLLARS minus VIEW_DOLLARS

     Blank means no bucket at that property feeds the field.
     0.00 means a bucket feeds it but holds no money.

   Expected
     21 rows, repeating the result of 11/23.
     Every row    DIFFERENCE is 0.00.
     LUS          MP_DB_PC_100 is 524,873.00 (its CHIPS bucket) and
                  COMP_VIGORI is blank.
     TAC          MP_DB_PC_100 is 1,784,425.00, which includes its
                  P CHIPS 50% dollars. COUPONS is blank.
     IBH          JACKPOT is 785,069.15 and PROGRESSIVE is blank.
     CCR, HNE     zero or blank: their amounts in these buckets add up to
                  zero for this period.
     Last row     zero or blank: no other property books to these buckets.

     If a property's dollars are a little off the 11/23 figures while its
     DIFFERENCE is still 0.00, the source amounts for those dates were
     corrected after 11/23. That is not a fault in the view.

   After the deploy
     Query 1 of DAASI_2782_PROD_VALIDATION_ALL_20.sql asks the deployed
     view the same question. Its 21 rows should match these row for row.
--------------------------------------------------------------------------- */
SELECT
    P.PROPERTY_CODE,
    V.MP_DB_PC_50,
    V.MP_DB_PC_100,
    V.PROGRESSIVE,
    V.COMP_VIGORI,
    V.COUPONS,
    V.JACKPOT,
    NVL(V.VIEW_DOLLARS, 0)                                   AS VIEW_DOLLARS,
    NVL(S.SOURCE_DOLLARS, 0)                                 AS SOURCE_DOLLARS,
    NVL(S.SOURCE_DOLLARS, 0) - NVL(V.VIEW_DOLLARS, 0)        AS DIFFERENCE
FROM
(
    SELECT COLUMN1 AS PROPERTY_CODE, COLUMN2 AS SORT_ORDER
    FROM VALUES ('ATL',  1), ('CAC',  2), ('CCR',  3), ('CHE',  4), ('CLV',  5),
                ('CVR',  6), ('HHP',  7), ('HNE',  8), ('IBE',  9), ('IBH', 10),
                ('IBV', 11), ('ILC', 12), ('IWA', 13), ('LUS', 14), ('NKC', 15),
                ('NOR', 16), ('TAC', 17), ('UEL', 18), ('UHA', 19), ('UIN', 20),
                ('ALL OTHER PROPERTIES', 21)
) P
LEFT JOIN
(
    SELECT
        IFF(TRIM(X.PROPERTY_CD) IN ('ATL', 'CAC', 'CCR', 'CHE', 'CLV', 'CVR', 'HHP', 'HNE', 'IBE', 'IBH',
                                    'IBV', 'ILC', 'IWA', 'LUS', 'NKC', 'NOR', 'TAC', 'UEL', 'UHA', 'UIN'),
            TRIM(X.PROPERTY_CD), 'ALL OTHER PROPERTIES')
                                 AS PROPERTY_CODE,
        SUM(X.MP_DB_PC_50)       AS MP_DB_PC_50,
        SUM(X.MP_DB_PC_100)      AS MP_DB_PC_100,
        SUM(X.PROGRESSIVE)       AS PROGRESSIVE,
        SUM(X.COMP_VIGORI)       AS COMP_VIGORI,
        SUM(X.COUPONS)           AS COUPONS,
        SUM(X.JACKPOT)           AS JACKPOT,
        SUM(  NVL(X.MP_DB_PC_100, 0)
            + NVL(X.PROGRESSIVE, 0)
            + NVL(X.COMP_VIGORI, 0)
            + NVL(X.COUPONS, 0)
            + NVL(X.JACKPOT, 0)) AS VIEW_DOLLARS
    FROM
    (
/* ===== the updated view's SQL, unchanged, starts here ===== */
WITH CMPTS_RAW AS
(
    SELECT
	PROPERTY_CODE,
	RCODTS,
	CMPYTS,
	CLUBTS,
	OPNRTS,
	TABLTS,
	GAMETS,
	SHHDTS,
	SPITTS,
	SHFTTS,
	"PIT#TS",
	"FC@#TS",
	"FC@$TS",
    "FI@#TS",
    "FI@$TS",
    "CC@#TS",
    "CC@$TS",
    "CI@#TS",
    "CI@$TS",
    "MKC#TS",
    "MKC$TS",
    "MKI#TS",
    "MKI$TS",
    "MKR#TS",
    "MKR$TS",
    "SKC#TS",
    "SKC$TS",
    "SKI#TS",
    "SKI$TS",
    "CLOSTS",
    "FGN$TS",
    "CON$TS",
    "DRP#TS",
    "DRP$TS",
    "PKR$TS",
    "WIN$TS",
    "WPCTTS",
	"DAY#TS",
	OPERATION_TYPE
    FROM DAAS_RAW_HETCMS.CMPTS_RAW
    QUALIFY ROW_NUMBER () OVER (PARTITION BY PROPERTY_CODE, "PIT#TS", TABLTS, GAMETS, SHHDTS,"DAY#TS"
                                    ORDER BY OPERATION_DATE DESC, OPERATION_SEQUENCE_NBR DESC, CREATED_DATE DESC) = 1
),
TABLE_INFO AS                                                           
(
    /* Each property's latest TABLEINFO record: the names it gave its buckets */
    SELECT
        PROPERTY_CODE,
        UPPER(TRIM(CDD1CN))             AS NAME_1,
        UPPER(TRIM(CDD2CN))             AS NAME_2,
        UPPER(TRIM(CDD3CN))             AS NAME_3,
        UPPER(TRIM(CDD4CN))             AS NAME_4
    FROM DAAS_RAW_HETCMS.SYPCN_RAW
    WHERE TRIM(MDLECN) = 'TABLEINFO'
      AND TRIM(MTYPCN) = 'CTL'
      AND MSEQCN = 0
    QUALIFY ROW_NUMBER () OVER (PARTITION BY PROPERTY_CODE
                                    ORDER BY CREATED_DATE DESC NULLS LAST, OPERATION_DATE DESC NULLS LAST, OPERATION_SEQUENCE_NBR DESC NULLS LAST) = 1
),
BUCKET_NAMES AS                                                         
(
    /* The report program ties each name slot to a fixed bucket number */
    SELECT PROPERTY_CODE, '04' AS TYPTST, NAME_1 AS BUCKET_NAME FROM TABLE_INFO
    UNION ALL
    SELECT PROPERTY_CODE, '01' AS TYPTST, NAME_2 AS BUCKET_NAME FROM TABLE_INFO
    UNION ALL
    SELECT PROPERTY_CODE, '03' AS TYPTST, NAME_3 AS BUCKET_NAME FROM TABLE_INFO
    UNION ALL
    SELECT PROPERTY_CODE, '05' AS TYPTST, NAME_4 AS BUCKET_NAME FROM TABLE_INFO
),
CMPTST_LATEST AS                                                        
(
    /* Latest version of every bucket amount (same pattern as CMPTS_RAW above) */
    SELECT
        PROPERTY_CODE,
        CMPTST,
        CLBTST,
        PITTST,
        SPITST,
        GAMTST,
        TBLTST,
        SHHTST,
        SHFTST,
        TYPTST,
        TAMTST,
        OPERATION_TYPE
    FROM DAAS_RAW_HETCMS.CMPTST_RAW
    WHERE TYPTST IN ('01', '03', '04', '05', '06', '07', '08')
    QUALIFY ROW_NUMBER () OVER (PARTITION BY PROPERTY_CODE, CMPTST, CLBTST, PITTST, SPITST, GAMTST, TBLTST, SHHTST, SHFTST, TYPTST
                                    ORDER BY OPERATION_DATE DESC, OPERATION_SEQUENCE_NBR DESC, CREATED_DATE DESC) = 1
),
CMPTST_FIELD AS                                                         
(
    /* Each amount picks its column from the property's own name for that bucket */
    SELECT
        A.PROPERTY_CODE,
        A.CMPTST,
        A.CLBTST,
        A.PITTST,
        A.SPITST,
        A.GAMTST,
        A.TBLTST,
        A.SHHTST,
        A.SHFTST,
        A.TAMTST,
        CASE WHEN N.BUCKET_NAME LIKE '%JACKPOT%' THEN 'JACKPOT'
             WHEN N.BUCKET_NAME LIKE '%PROMO%'
               OR N.BUCKET_NAME LIKE '%MATCH%'
               OR N.BUCKET_NAME LIKE '%CHIP%'
               OR N.BUCKET_NAME LIKE 'MP/%'      THEN 'MP_DB_PC'
             WHEN A.TYPTST = '04'                THEN 'COMP_VIGORI'
             WHEN A.TYPTST = '03'                THEN 'PROGRESSIVE'
             WHEN A.TYPTST = '05'                THEN 'COUPONS'
             ELSE                                     'MP_DB_PC'
        END                             AS FIELD
    FROM CMPTST_LATEST  A
    LEFT JOIN BUCKET_NAMES  N
           ON  N.PROPERTY_CODE = A.PROPERTY_CODE
           AND N.TYPTST        = A.TYPTST
    WHERE NVL(A.OPERATION_TYPE, -1) NOT IN (0,5,8)      /* skip rows whose latest version is a delete */
),
CMPTST_PVT AS                                                           
(
    /* One row per table and shift, with the fields side by side */
    SELECT
        PROPERTY_CODE,
        CMPTST,
        CLBTST,
        PITTST,
        SPITST,
        GAMTST,
        TBLTST,
        SHHTST,
        SHFTST,
        SUM(CASE WHEN FIELD = 'MP_DB_PC'    THEN TAMTST END) AS MP_DB_PC_100,
        SUM(CASE WHEN FIELD = 'PROGRESSIVE' THEN TAMTST END) AS PROGRESSIVE,
        SUM(CASE WHEN FIELD = 'COMP_VIGORI' THEN TAMTST END) AS COMP_VIGORI,
        SUM(CASE WHEN FIELD = 'COUPONS'     THEN TAMTST END) AS COUPONS,
        SUM(CASE WHEN FIELD = 'JACKPOT'     THEN TAMTST END) AS JACKPOT
    FROM CMPTST_FIELD
    GROUP BY
        PROPERTY_CODE,
        CMPTST,
        CLBTST,
        PITTST,
        SPITST,
        GAMTST,
        TBLTST,
        SHHTST,
        SHFTST
),
TABLE_GAME_SUM AS
(
SELECT
      K.PROPERTY_CODE                   AS PROPERTY_CD,
      K.RCODTS                          AS RECORD_CD ,
      CAST(K.CMPYTS AS CHAR(2))         AS COMPANY,
      CAST(K.CLUBTS AS CHAR(1))         AS CLUB,
      CAST(K."PIT#TS" AS CHAR(2))       AS PIT_NBR ,
      K.SPITTS                          AS SUB_PIT_NBR ,
      CAST(K.GAMETS AS CHAR(2))         AS PROP_GAME_CD,
      CAST(K.TABLTS AS CHAR(3))         AS TABLE_NBR  ,
      CAST(K."DAY#TS" AS CHAR(1))       AS TABLE_DAY_NBR,
      K.SHHDTS                          AS GAMING_HYD ,
     (K.SHHDTS + DATE'1900-01-01' - 1)  AS GAMING_DT ,
      CAST(K.SHFTTS AS CHAR(1))         AS SHIFT ,
      K.OPNRTS                          AS TABLE_OPENER,
      K."FC@#TS"                        AS FILLS_COMP_CNT,
      K."FC@$TS"                        AS FILLS_COMP,
      K."FI@#TS"                        AS FILLS_ISSUED_CNT,
      K."FI@$TS"                        AS FILLS_ISSUED,
      K."CC@#TS"                        AS CREDITS_COMP_CNT,
      K."CC@$TS"                        AS CREDITS_COMP,
      K."CI@#TS"                        AS CREDITS_ISSUED_CNT,
      K."CI@$TS"                        AS CREDITS_ISSUED,
      K."MKC#TS"                        AS MARKERS_COMP_CNT,
      K."MKC$TS"                        AS MARKERS_COMP,
      K."MKI#TS"                        AS MARKERS_ISSUED_CNT,
      K."MKI$TS"                        AS MARKERS_ISSUED,
      K."MKR#TS"                        AS MARKERS_REDEEM_CNT,
      K."MKR$TS"                        AS MARKERS_REDEEM,
      K."SKC#TS"                        AS SFK_COMP_CNT,
      K."SKC$TS"                        AS SFK_COMP,
      K."SKI#TS"                        AS SFK_ISSUED_CNT,
      K."SKI$TS"                        AS SFK_ISSUED,
      K."CLOSTS"                        AS TABLE_CLOSER,
      K."FGN$TS"                        AS FOREIGN_HOUSE_CHECKS,
      K."CON$TS"                        AS COIN_AMT,
      K."DRP#TS"                        AS DROP_CNT,
      K."DRP$TS"                        AS F_DROP,
      K."PKR$TS"                        AS POKER_RT,
      K."WIN$TS"                        AS WIN,
      K.WPCTTS                          AS WIN_PCT  ,
	 CASE WHEN (K.OPERATION_TYPE in (0,5,8))  THEN 'Y' ELSE 'N' END AS DELETE_IND,
      NULL                             AS QUALITY_CD ,
     to_timestamp_ntz(CURRENT_TIMESTAMP)                 AS D_TIMESTAMP,
      ROUND(P.MP_DB_PC_100 * 0.5, 2)    AS MP_DB_PC_50,                 
      P.MP_DB_PC_100                    AS MP_DB_PC_100,                
      P.PROGRESSIVE                     AS PROGRESSIVE,                 
      P.COMP_VIGORI                     AS COMP_VIGORI,                 
      P.COUPONS                         AS COUPONS,                     
      P.JACKPOT                         AS JACKPOT                      
    FROM
        CMPTS_RAW  K
        LEFT JOIN CMPTST_PVT  P                                         
               ON  P.PROPERTY_CODE = K.PROPERTY_CODE                    
               AND P.CMPTST        = K.CMPYTS                           
               AND P.CLBTST        = K.CLUBTS                           
               AND P.PITTST        = K."PIT#TS"                         
               AND P.SPITST        = K.SPITTS                           
               AND P.GAMTST        = K.GAMETS                           
               AND P.TBLTST        = K.TABLTS                           
               AND P.SHHTST        = K.SHHDTS                           
               AND P.SHFTST        = K.SHFTTS                           

UNION ALL
SELECT
	C_PROP_CD              AS PROPERTY_CD,
	C_RECORD_CD            AS RECORD_CD ,
	C_COMPANY              AS COMPANY,
	C_CLUB                 AS CLUB ,
	C_PIT_NUM              AS PIT_NBR ,
	C_SUB_PIT              AS SUB_PIT_NBR ,
	C_PROP_GAME_CD         AS PROP_GAME_CD  ,
	C_TABLE_NUM            AS TABLE_NBR  ,
	C_TABLE_DAY_NUM        AS TABLE_DAY_NBR  ,
	I_GAMING_HYD           AS GAMING_HYD   ,
	D_GAMING_DATE          AS GAMING_DT ,
	C_SHIFT                AS SHIFT  ,
	F_TABLE_OPENER         AS TABLE_OPENER  ,
	I_FILLS_COMP_CNT       AS FILLS_COMP_CNT ,
	F_FILLS_COMP           AS FILLS_COMP,
	I_FILLS_ISSUED_CNT     AS FILLS_ISSUED_CNT,
	F_FILLS_ISSUED         AS FILLS_ISSUED,
	I_CREDITS_COMP_CNT     AS CREDITS_COMP_CNT,
	F_CREDITS_COMP         AS CREDITS_COMP,
	I_CREDITS_ISSUED_CNT   AS CREDITS_ISSUED_CNT,
	F_CREDITS_ISSUED       AS CREDITS_ISSUED,
	I_MARKERS_COMP_CNT     AS MARKERS_COMP_CNT,
	F_MARKERS_COMP         AS MARKERS_COMP,
	I_MARKERS_ISSUED_CNT   AS MARKERS_ISSUED_CNT,
	F_MARKERS_ISSUED       AS MARKERS_ISSUED,
	I_MARKERS_REDEEM_CNT   AS MARKERS_REDEEM_CNT,
	F_MARKERS_REDEEM       AS MARKERS_REDEEM,
	I_SFK_COMP_CNT         AS SFK_COMP_CNT,
	F_SFK_COMP             AS SFK_COMP,
	I_SFK_ISSUED_CNT       AS SFK_ISSUED_CNT,
	F_SFK_ISSUED           AS SFK_ISSUED,
	F_TABLE_CLOSER         AS TABLE_CLOSER,
	F_FOREIGN_HOUSE_CHECKS AS FOREIGN_HOUSE_CHECKS,
	F_COIN_AMOUNT          AS COIN_AMT,
	I_DROP_CNT             AS DROP_CNT,
	F_DROP                 AS F_DROP,
	F_POKER_RATE           AS POKER_RT,
	F_WIN                  AS WIN,
	F_WIN_PCT              AS WIN_PCT  ,
	'N'                    AS DELETE_IND,
	C_QUALITY_CD           AS QUALITY_CD ,
	D_TIMESTAMP            AS D_TIMESTAMP,
	NULL                   AS MP_DB_PC_50,                              
	NULL                   AS MP_DB_PC_100,                             
	NULL                   AS PROGRESSIVE,                              
	NULL                   AS COMP_VIGORI,                              
	NULL                   AS COUPONS,                                  
	NULL                   AS JACKPOT                                   

FROM DAAS_TERADATA_RAW.TABLE_GAME_SUM_RAW
)
SELECT
PROPERTY_CD,
RECORD_CD,
COMPANY,
CLUB,
PIT_NBR,
SUB_PIT_NBR,
PROP_GAME_CD,
TABLE_NBR,
TABLE_DAY_NBR,
GAMING_HYD,
GAMING_DT,
SHIFT,
TABLE_OPENER,
FILLS_COMP_CNT,
FILLS_COMP,
FILLS_ISSUED_CNT,
FILLS_ISSUED,
CREDITS_COMP_CNT,
CREDITS_COMP,
CREDITS_ISSUED_CNT,
CREDITS_ISSUED,
MARKERS_COMP_CNT,
MARKERS_COMP,
MARKERS_ISSUED_CNT,
MARKERS_ISSUED,
MARKERS_REDEEM_CNT,
MARKERS_REDEEM,
SFK_COMP_CNT,
SFK_COMP,
SFK_ISSUED_CNT,
SFK_ISSUED,
TABLE_CLOSER,
FOREIGN_HOUSE_CHECKS,
COIN_AMT,
DROP_CNT,
F_DROP,
POKER_RT,
WIN,
WIN_PCT,
QUALITY_CD,
D_TIMESTAMP,
MP_DB_PC_50,                            
MP_DB_PC_100,                           
PROGRESSIVE,                            
COMP_VIGORI,                            
COUPONS,                                
JACKPOT                                 
FROM TABLE_GAME_SUM
QUALIFY ROW_NUMBER() OVER (PARTITION BY TRIM(PROPERTY_CD),TRIM(PIT_NBR),TRIM(TABLE_NBR), TRIM(PROP_GAME_CD),TRIM(GAMING_HYD),TRIM(TABLE_DAY_NBR) ORDER BY D_TIMESTAMP DESC) = 1
/* ===== the updated view's SQL, unchanged, ends here ===== */
    ) X
    WHERE X.GAMING_DT BETWEEN DATE '2026-05-01' AND DATE '2026-11-20'
    GROUP BY 1
) V
  ON V.PROPERTY_CODE = P.PROPERTY_CODE
LEFT JOIN
(
    SELECT
        IFF(TRIM(L.PROPERTY_CODE) IN ('ATL', 'CAC', 'CCR', 'CHE', 'CLV', 'CVR', 'HHP', 'HNE', 'IBE', 'IBH',
                                      'IBV', 'ILC', 'IWA', 'LUS', 'NKC', 'NOR', 'TAC', 'UEL', 'UHA', 'UIN'),
            TRIM(L.PROPERTY_CODE), 'ALL OTHER PROPERTIES')
                                 AS PROPERTY_CODE,
        SUM(L.TAMTST)            AS SOURCE_DOLLARS
    FROM
    (
        SELECT PROPERTY_CODE, TAMTST, OPERATION_TYPE
        FROM DAAS_PROD.DAAS_RAW_HETCMS.CMPTST_RAW
        WHERE TYPTST IN ('01', '03', '04', '05', '06', '07', '08')
          AND SHHTST BETWEEN DATEDIFF(DAY, DATE '1899-12-31', DATE '2026-05-01')
                         AND DATEDIFF(DAY, DATE '1899-12-31', DATE '2026-11-20')
        QUALIFY ROW_NUMBER () OVER (PARTITION BY PROPERTY_CODE, CMPTST, CLBTST, PITTST, SPITST, GAMTST, TBLTST, SHHTST, SHFTST, TYPTST
                                        ORDER BY OPERATION_DATE DESC, OPERATION_SEQUENCE_NBR DESC, CREATED_DATE DESC) = 1
    ) L
    WHERE NVL(L.OPERATION_TYPE, -1) NOT IN (0, 5, 8)
    GROUP BY 1
) S
  ON S.PROPERTY_CODE = P.PROPERTY_CODE
ORDER BY P.SORT_ORDER;
