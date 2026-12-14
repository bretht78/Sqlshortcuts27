-- =====================================================================================================
-- DAASI-3914  Missing WCL theo in DAILY_ACTIVITY_SUMMARY_VW                     the catch-up update
-- DRAFT FOR REVIEW. Nothing in this file has been run.
-- For the day of the PROD deployment of TRIP_RATING_DOMAIN_PIPELINE_PROC v1.6, and only after it.
--
-- What it is for. The replay before the deployment leaves some WCL ratings for afterwards, on purpose.
-- This one statement sends them through trips under the new rule. It does not go by dates. It picks
-- every WCL rating (play from 2/25 on) that is in the wrong place at the moment it runs:
--   group 1  a live rating that trips should hold and that is on no trip. Trips puts it on.
--            That covers the ratings loaded since the list was built, the last few days of play the list
--            left out, and batch 8 (the days where a voided rating is still on the trip).
--   group 2  a voided rating that is still on a trip. Trips takes it off. Only the new rule can do that,
--            which is why this group has waited. About 2,300 of them on 12/2.
-- (A void is a rating the property cancelled. Theo is the casino's expected win on a guest's play.)
-- Both groups go in the same run, so on a batch 8 day the voided rating comes off and its replacement
-- goes on together, and minutes played and buy-in are counted once.
-- Play before 2/25 stays out, as before: that is batch 9, the test play from before go-live.
--
-- What the statement writes: REPLAY_COUNTER + 1, UPDATED_DTTM and UPDATED_BY on the picked rows of
-- DAAS_CORE.RATINGS_FACT. That is what DATA_REPLAY_PROC writes. The trips stream then shows those rows
-- as changed and the next trips run handles them. It leaves no line in DATA_REPLAY_LOG: the stamp in
-- UPDATED_BY, which ends in DAASI-3914, is the record of it.
-- It needs a role that can update DAAS_CORE.RATINGS_FACT. U0 only reads.
--
-- Size. If the main replay has run before the deployment, expect roughly 15,000 ratings in group 1 and
-- 3,000 to 3,500 in group 2. U0 gives the real figures.
-- The guard. U1 updates nothing if it would touch more than 60,000 rows. So if the main replay has
-- NOT run, U1 cannot do that whole job by accident (it would be about 210,000 rows). To do it on
-- purpose, change the one number in U1.
--
-- When to run it.
--   1. After the deployment, and after the first trips run on the new code shows
--      TRIP_RATING_DOMAIN_PIPELINE = SUCCESS (Part 0 of the replay file).
--   2. While trips is idle. Best not in the hour after a Hexlite load (they land at about 4:04 and
--      10:04, AM and PM Central): the statement would also pick the ratings that load just brought,
--      which the next run handles anyway. Touching them does no harm, it is only needless.
--   3. Run U0, then U1, then U0 again once the next trips run has finished.
-- It can be run again at any time. It only picks what is still in the wrong place.
-- Do not run it before the deployment. Under the old rule group 2 would not move, and the batch 8
-- ratings would be set aside again beside it.
-- =====================================================================================================

-- U0. What U1 would touch right now. Reads only. One line per group. Whoever runs U1 should run this
--     first, under the same role, so the two counts can be compared.
--       Before U1: the sizes above. Send me this result before U1 if a figure looks far off.
--       After U1 and the next trips run: both lines gone, or down to a handful of ratings that were
--       loaded or voided in between.
--     NEWEST_LOADED is when the newest rating on the line was loaded (Pacific time).
SELECT IFF(R.RATING_STATUS_CD = 'V',
           '2 voided, still on a trip: comes off',
           '1 live, on no trip: goes on')                          AS WHAT,
       COUNT(DISTINCT R.RATINGS_FACT_SK)                           AS RATINGS,
       COUNT(DISTINCT R.GUEST_UNIQUE_ID)                           AS GUESTS,
       ROUND(SUM(R.THEO_WIN_AMT))                                  AS THEO,
       MIN(R.BUSINESS_DT)                                          AS FIRST_PLAY_DAY,
       MAX(R.BUSINESS_DT)                                          AS LAST_PLAY_DAY,
       MAX(R.CREATED_DTTM)                                         AS NEWEST_LOADED
FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
LEFT JOIN (
    SELECT DISTINCT TRANSACTION_TABLE_SK AS SK
    FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL
    WHERE TRANSACTION_TYPE = 'RATINGS'
      AND DELETE_IND = 'N'
      AND CREATED_DTTM >= '2026-11-11'
) L
       ON L.SK = R.RATINGS_FACT_SK
WHERE R.PROPERTY_CD = 'WCL'
  AND R.CREATED_DTTM >= '2026-11-11'
  AND R.BUSINESS_DT >= '2026-02-25'
  AND (
        /* group 1: a live rating that trips should hold, on no trip */
        (     R.DELETE_IND = 'N'
          AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E')
          AND R.GUEST_UNIQUE_ID <> 0
          AND IFNULL(R.GAME_CD, '') <> '95'
          AND CONTAINS('S,O,P', R.GAME_TYPE_CD)
          AND L.SK IS NULL )
        OR
        /* group 2: a voided rating that is still on a trip */
        (     R.RATING_STATUS_CD = 'V'
          AND L.SK IS NOT NULL )
      )
GROUP BY 1
ORDER BY 1;

-- U1. The catch-up. WRITES TO PROD.
--     The answer is the number of rows updated. It should equal the two RATINGS figures of U0 added
--     together. An answer of 0 when U0 showed rows means the guard stopped it: more than 60,000.
UPDATE DAAS_PROD.DAAS_CORE.RATINGS_FACT T
   SET REPLAY_COUNTER = IFNULL(T.REPLAY_COUNTER, 0) + 1,
       UPDATED_DTTM   = CURRENT_TIMESTAMP(),
       UPDATED_BY     = CURRENT_USER() || '_DAASI-3914'
  FROM (
        SELECT R.RATINGS_FACT_SK
        FROM DAAS_PROD.DAAS_CORE_GAMING_VW.RATINGS_FACT_VW R
        LEFT JOIN (
            SELECT DISTINCT TRANSACTION_TABLE_SK AS SK
            FROM DAAS_PROD.DAAS_CORE.TRIP_DETAIL
            WHERE TRANSACTION_TYPE = 'RATINGS'
              AND DELETE_IND = 'N'
              AND CREATED_DTTM >= '2026-11-11'
        ) L
               ON L.SK = R.RATINGS_FACT_SK
        WHERE R.PROPERTY_CD = 'WCL'
          AND R.CREATED_DTTM >= '2026-11-11'
          AND R.BUSINESS_DT >= '2026-02-25'
          AND (
                /* group 1: a live rating that trips should hold, on no trip */
                (     R.DELETE_IND = 'N'
                  AND IFNULL(R.RATING_STATUS_CD, '') NOT IN ('V', 'E')
                  AND R.GUEST_UNIQUE_ID <> 0
                  AND IFNULL(R.GAME_CD, '') <> '95'
                  AND CONTAINS('S,O,P', R.GAME_TYPE_CD)
                  AND L.SK IS NULL )
                OR
                /* group 2: a voided rating that is still on a trip */
                (     R.RATING_STATUS_CD = 'V'
                  AND L.SK IS NOT NULL )
              )
        GROUP BY R.RATINGS_FACT_SK
        /* the guard: if the list is longer than 60,000 ratings, it comes back empty and nothing is updated */
        QUALIFY COUNT(*) OVER () <= 60000
       ) S
 WHERE T.RATINGS_FACT_SK = S.RATINGS_FACT_SK;

-- After U1. When Part 0 shows the next trips run has finished:
--   - U0 again: see its note.
--   - 1a from the replay file: TABLE_THEO_MISSING near 0 for every month, apart from about 19,000 in
--     February (batch 9) and whatever the current day has not caught up with yet.
--   - F2 from the pilot follow-up file does not cover these ratings (it reads the 12/9 list). If you want
--     the same check here, tell me and I will write it against the UPDATED_BY stamp.
