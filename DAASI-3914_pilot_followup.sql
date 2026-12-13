-- =====================================================================================================
-- DAASI-3914  The pilot: one line to explain before the main batch              four read-only queries
-- Goes with DAASI-3914_replay_1209.sql. Nothing here writes. Run on a Large warehouse and send me all
-- four results before the main call.
--
-- Why. The pilot passed every check but one: 6a shows 1 rating on more than three trips. It lines up
-- with the one new 5-day ENTERPRISE trip in 6c. (A property trip covers WCL alone. An enterprise trip is
-- the same guest's trip across every property.) My reading: lengthening a trip by the replayed day made
-- two of that guest's enterprise trips touch, the pipeline merged them into a new one, and the rating
-- still carries a link to a trip that was retired in the merge. The daily view is right for that day at
-- all three kinds of trip (6d), so the theo is not counted twice there. These queries show whether that
-- reading is right and whether such a leftover link is normal in PROD.
--
-- A trip row with DELETE_IND = 'Y' is a retired trip. A link is a row of TRIP_DETAIL.
-- =====================================================================================================

-- F1. The pilot rating that is on more than three trips: every link it has, with the trip behind it.
--     A handful of lines. What I am looking for:
--       one line each for PROPERTY, MARKET and ENTERPRISE where TRIP_DELETE_IND and LINK_DELETE_IND are
--       both 'N'. Those are the three trips the rating belongs on.
--       any further line with LINK_DELETE_IND = 'N': is its TRIP_DELETE_IND 'Y' (a link left on a retired
--       trip) or 'N' (two live trips of one kind hold the rating)? The second would be the real problem.
WITH OVER_THREE AS (
    SELECT D.TRANSACTION_TABLE_SK                                   AS SK
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.DELETE_IND = 'N'
      AND D.CREATED_DTTM >= '2026-11-11'
      AND D.TRANSACTION_TABLE_SK IN (SELECT RATINGS_FACT_SK
                                     FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY
                                     WHERE BATCH_NBR = 0)
    GROUP BY 1
    HAVING COUNT(DISTINCT D.TRIP_MASTER_ID) > 3
)
SELECT B.RATINGS_FACT_SK,
       B.GUEST_UNIQUE_ID,
       B.BUSINESS_DT,
       B.THEO_WIN_AMT,
       M.TRIP_TYPE,
       D.TRIP_MASTER_ID,
       M.TRIP_START_DT,
       M.TRIP_END_DT,
       M.DELETE_IND                                                AS TRIP_DELETE_IND,
       M.CREATED_DTTM                                              AS TRIP_CREATED,
       M.UPDATED_DTTM                                              AS TRIP_UPDATED,
       M.LAST_DML_CD                                               AS TRIP_LAST_DML,
       D.DELETE_IND                                                AS LINK_DELETE_IND,
       D.CREATED_DTTM                                              AS LINK_CREATED,
       D.UPDATED_DTTM                                              AS LINK_UPDATED,
       D.LAST_DML_CD                                               AS LINK_LAST_DML,
       D.TRANSACTION_SUB_TYPE                                      AS LINK_SUB_TYPE
FROM OVER_THREE O
JOIN DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY B
  ON B.RATINGS_FACT_SK = O.SK
JOIN DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
  ON D.TRANSACTION_TABLE_SK = O.SK
 AND D.TRANSACTION_TYPE = 'RATINGS'
 AND D.CREATED_DTTM >= '2026-11-11'
LEFT JOIN DAAS_PROD.DAAS_CORE.TRIP_MASTER M
       ON M.TRIP_MASTER_ID = D.TRIP_MASTER_ID
ORDER BY B.RATINGS_FACT_SK, M.TRIP_TYPE, D.CREATED_DTTM, D.TRIP_MASTER_ID;

-- F2. 6a again, counting live trips only. One line per batch and landing. This is the reading to use
--     from now on, after the main batch too.
--       ON_ONE_LIVE_TRIP_OF_EACH_KIND   the rating is on exactly one live property trip, one live market
--                                       trip and one live enterprise trip. For batch 0 this should
--                                       equal RATINGS.
--       ON_TWO_LIVE_TRIPS_OF_ONE_KIND   should be 0. Above 0 is the real problem: stop.
--       MISSING_A_KIND                  on a trip, but not of all three kinds. Should be 0.
--       LINK_LEFT_ON_A_RETIRED_TRIP     the rating also has a live link to a retired trip. I expect 1
--                                       for batch 0: the rating F1 shows.
--       NOT_ON_A_TRIP                   0 for batch 0. Batches 1, 8 and 9 have not run.
WITH K AS (
    SELECT D.TRANSACTION_TABLE_SK                                                                        AS SK,
           COUNT(DISTINCT IFF(M.DELETE_IND = 'N' AND M.TRIP_TYPE = 'PROPERTY',   M.TRIP_MASTER_ID, NULL)) AS LIVE_PROPERTY,
           COUNT(DISTINCT IFF(M.DELETE_IND = 'N' AND M.TRIP_TYPE = 'MARKET',     M.TRIP_MASTER_ID, NULL)) AS LIVE_MARKET,
           COUNT(DISTINCT IFF(M.DELETE_IND = 'N' AND M.TRIP_TYPE = 'ENTERPRISE', M.TRIP_MASTER_ID, NULL)) AS LIVE_ENTERPRISE,
           COUNT(DISTINCT IFF(IFNULL(M.DELETE_IND, 'Y') <> 'N', D.TRIP_MASTER_ID, NULL))                  AS RETIRED_TRIPS
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    LEFT JOIN DAAS_PROD.DAAS_CORE.TRIP_MASTER M
           ON M.TRIP_MASTER_ID = D.TRIP_MASTER_ID
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.DELETE_IND = 'N'
      AND D.CREATED_DTTM >= '2026-11-11'
      AND D.TRANSACTION_TABLE_SK IN (SELECT RATINGS_FACT_SK FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY)
    GROUP BY 1
)
SELECT B.BATCH_NBR,
       B.LANDS,
       COUNT(*)                                                                          AS RATINGS,
       COUNT_IF(K.LIVE_PROPERTY = 1 AND K.LIVE_MARKET = 1 AND K.LIVE_ENTERPRISE = 1)     AS ON_ONE_LIVE_TRIP_OF_EACH_KIND,
       COUNT_IF(K.LIVE_PROPERTY > 1 OR K.LIVE_MARKET > 1 OR K.LIVE_ENTERPRISE > 1)       AS ON_TWO_LIVE_TRIPS_OF_ONE_KIND,
       COUNT_IF(K.LIVE_PROPERTY = 0 OR K.LIVE_MARKET = 0 OR K.LIVE_ENTERPRISE = 0)       AS MISSING_A_KIND,
       COUNT_IF(K.RETIRED_TRIPS > 0)                                                     AS LINK_LEFT_ON_A_RETIRED_TRIP,
       COUNT_IF(K.SK IS NULL)                                                            AS NOT_ON_A_TRIP
FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY B
LEFT JOIN K
       ON K.SK = B.RATINGS_FACT_SK
GROUP BY 1, 2
ORDER BY 1, 2;

-- F3. The same test on every WCL rating that is on a trip, not only the listed ones. One line. It says
--     how PROD looks today, so the pilot's one rating can be judged against it.
--       If LINK_LEFT_ON_A_RETIRED_TRIP is in the thousands, a leftover link is simply what a merge leaves
--       behind, and the pilot's one is ordinary.
--       If it is 1 or close to it, the pilot's rating is unusual and I want to look further.
--       ON_TWO_LIVE_TRIPS_OF_ONE_KIND is the same kind of yardstick for the real problem.
--     This one reads every WCL link written since 11/11, so give it a few minutes.
WITH K AS (
    SELECT D.TRANSACTION_TABLE_SK                                                                        AS SK,
           COUNT(DISTINCT IFF(M.DELETE_IND = 'N' AND M.TRIP_TYPE = 'PROPERTY',   M.TRIP_MASTER_ID, NULL)) AS LIVE_PROPERTY,
           COUNT(DISTINCT IFF(M.DELETE_IND = 'N' AND M.TRIP_TYPE = 'MARKET',     M.TRIP_MASTER_ID, NULL)) AS LIVE_MARKET,
           COUNT(DISTINCT IFF(M.DELETE_IND = 'N' AND M.TRIP_TYPE = 'ENTERPRISE', M.TRIP_MASTER_ID, NULL)) AS LIVE_ENTERPRISE,
           COUNT(DISTINCT IFF(IFNULL(M.DELETE_IND, 'Y') <> 'N', D.TRIP_MASTER_ID, NULL))                  AS RETIRED_TRIPS
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL D
    LEFT JOIN DAAS_PROD.DAAS_CORE.TRIP_MASTER M
           ON M.TRIP_MASTER_ID = D.TRIP_MASTER_ID
    WHERE D.TRANSACTION_TYPE = 'RATINGS'
      AND D.DELETE_IND = 'N'
      AND D.PROPERTY_CD = 'WCL'
      AND D.CREATED_DTTM >= '2026-11-11'
    GROUP BY 1
)
SELECT COUNT(*)                                                                          AS WCL_RATINGS_ON_A_TRIP,
       COUNT_IF(LIVE_PROPERTY = 1 AND LIVE_MARKET = 1 AND LIVE_ENTERPRISE = 1)           AS ON_ONE_LIVE_TRIP_OF_EACH_KIND,
       COUNT_IF(LIVE_PROPERTY > 1 OR LIVE_MARKET > 1 OR LIVE_ENTERPRISE > 1)             AS ON_TWO_LIVE_TRIPS_OF_ONE_KIND,
       COUNT_IF(LIVE_PROPERTY = 0 OR LIVE_MARKET = 0 OR LIVE_ENTERPRISE = 0)             AS MISSING_A_KIND,
       COUNT_IF(RETIRED_TRIPS > 0)                                                       AS LINK_LEFT_ON_A_RETIRED_TRIP
FROM K;

-- F4. The pilot guests' trips of two days or more that were built since the list was made, live or
--     retired. 6c counted two kinds I want to see by name: the new 5-day ENTERPRISE trip, and a new 2-day
--     trip of each kind that covers none of the listed days (I expect that one to be a pilot guest's own
--     play this week). A handful of lines.
SELECT M.TRIP_TYPE,
       M.GUEST_UNIQUE_ID,
       M.TRIP_MASTER_ID,
       M.PROPERTY_CD,
       M.MARKET_CD,
       M.TRIP_START_DT,
       M.TRIP_END_DT,
       DATEDIFF(day, M.TRIP_START_DT, M.TRIP_END_DT) + 1          AS TRIP_DAYS,
       M.DELETE_IND                                                AS TRIP_DELETE_IND,
       M.CREATED_DTTM                                              AS TRIP_CREATED,
       M.UPDATED_DTTM                                              AS TRIP_UPDATED,
       M.LAST_DML_CD                                               AS TRIP_LAST_DML
FROM DAAS_PROD.DAAS_CORE.TRIP_MASTER M
WHERE M.GUEST_UNIQUE_ID IN (SELECT GUEST_UNIQUE_ID
                            FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY
                            WHERE BATCH_NBR = 0)
  AND M.CREATED_DTTM >= (SELECT MIN(BUILT_AT) FROM DAAS_PROD.DAAS_TEMP_WORK.DAASI_3914_REPLAY)
  AND M.TRIP_END_DT > M.TRIP_START_DT
  AND ((M.TRIP_TYPE = 'PROPERTY' AND M.PROPERTY_CD = 'WCL')
       OR (M.TRIP_TYPE = 'MARKET' AND M.MARKET_CD = 'WCM')
       OR M.TRIP_TYPE = 'ENTERPRISE')
ORDER BY M.GUEST_UNIQUE_ID, M.TRIP_START_DT, M.TRIP_TYPE, M.TRIP_MASTER_ID;
