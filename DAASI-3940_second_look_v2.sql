/* ==========================================================================================
   DAASI-3940  RATINGS_FACT_VW variances - second look, version 2              2026-12-04

   This replaces DAASI-3940_second_look.sql. That one was never run and should not be.

   Eleven checks. Every one only reads. Nothing is created or changed.
   Run each on its own in PROD (a Large warehouse is plenty) and send the results back as text.
   If one stops on a name it cannot find, send me the error and go on to the next.
   If time is short, the four that matter most are A2, A4, B6 and B2.
   There are no guest numbers and no dollar figures written in this file.

   WORDS USED
     Actual         what the casino really won or lost on a guest's play (WIN_LOSS_AMT).
     Theo           what the game's math says the casino should win on that much play
                    (THEO_WIN_AMT).
     Jackpot row    a separate line the casino system writes for a jackpot paid by hand. It
                    lowers Actual by the amount paid and carries no theo. Its USER_INITIAL is
                    JACKPOT, JPADJ (a jackpot adjustment) or JACKPOT - MANUAL.
     Ordinary play  every other line: a guest's session at a machine or a table.
     Late           loaded on or after 10/31 and more than 30 days after its business day.

   WHERE THINGS STAND
     1. The view is not the cause. Its text has not changed since 9/3/2024, it filters
        nothing out and it repeats no rows.
     2. The gap is jackpot rows that were loaded in November onto business days in August.
        At CAC their total comes within half a percent of the reporter's gap for the month,
        and matches it to the dollar on the one day she sampled.
     3. The reporter's workbook shows the same thing at nearly every property, in slot
        Actual only, with theo unchanged.
     4. Before those rows arrived, August looked like every other month, and the August days
        they landed on looked like the same weekdays in the other weeks. With them, CAC
        shows its slot floor losing money on a Friday and on the Saturday after it.
     So the working reading is that the August numbers already took account of those
     jackpots before November, and the November rows count them a second time.

   WHAT IS NOT KNOWN, AND WHAT THESE CHECKS ARE FOR
     A. In what form did August already hold those jackpots?                      A1 to A5
        (The first look found no older row for the same guest at the same time.)
     B. What wrote the November rows, where, and is it still going on?            B1 to B6

   Part A stays on CAC, the reporter's example. There the rows landed on Aug 10 to 20.
   ========================================================================================== */


-- ==========================================================================================
-- PART A.  CAC: HOW AUGUST HELD ITS JACKPOTS
-- ==========================================================================================

-- ------------------------------------------------------------------------------------------
-- A1. THE LEDGER: which kinds of row hold jackpots, on the days that moved and the days
--     that did not
--     Every CAC row for August, with Nov 10 to 20 beside it for comparison, sorted into
--     ordinary play and each kind of jackpot row.
--       "2 other August days" were never touched. Those lines show how a normal day holds
--         its jackpots: which kinds of row, how many a day, live or deleted.
--       "1 Aug 10 to 20" loaded "1 at the time" should look the same per day if those days
--         were complete. If there are next to none, A2 shows whether ordinary play on those
--         days already had the jackpots taken out.
--       "1 Aug 10 to 20" loaded "2 late" are the November rows.
--       "3 Nov 10 to 20" is the same picture for days that only ever came through OpenFlow.
--       TIME_ZONE tells the feed: HVR tagged its rows Pacific, OpenFlow tags rows with a
--         place name such as America/New_York.
--       NUMBER_FROM and NUMBER_TO are the casino system's own rating numbers. Late rows
--         with numbers in the November range are records the casino system made in
--         November. Late rows with numbers in the August range are August records that
--         reached us late.
--       ROWS_WITH_A_JACKPOT_AMT on the ordinary play lines shows whether ordinary ratings
--         carry jackpot money of their own.
--       COIN_IN and COIN_OUT are as the table stores them. They show two things. One is
--         whether every kind of jackpot row keeps its jackpot in coin out the same way: the
--         view takes it back out, and a report that works from coin in, coin out and
--         jackpot depends on that being even. The other is whether ordinary slot play paid
--         back a larger share of coin in on Aug 10 to 20 than on the other days, which is
--         what jackpots hidden inside ordinary play would look like.
--       CHANGED_SINCE_OCT31 counts older rows that were updated after 10/30.
-- ------------------------------------------------------------------------------------------
SELECT CASE WHEN BUSINESS_DT BETWEEN '2026-08-10' AND '2026-08-20' THEN '1 Aug 10 to 20'
            WHEN BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31' THEN '2 other August days'
            ELSE '3 Nov 10 to 20' END                                                             AS DAYS,
       CASE WHEN USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%' THEN TRIM(USER_INITIAL)
            WHEN GAME_TYPE_CD = 'P' THEN 'ordinary table play'
            ELSE 'ordinary slot play' END                                                         AS ROW_KIND,
       IFF(CREATED_DTTM >= '2026-10-31' AND DATEDIFF('day', BUSINESS_DT, CREATED_DTTM) > 30,
           '2 late', '1 at the time')                                                             AS LOADED,
       DELETE_IND,
       TIME_ZONE,
       COUNT(*)                                                                  AS ROW_CNT,
       COUNT(DISTINCT BUSINESS_DT)                                               AS DAYS_WITH_ROWS,
       COUNT(DISTINCT GUEST_UNIQUE_ID)                                           AS GUESTS,
       SUM(WIN_LOSS_AMT)                                                         AS ACTUAL,
       SUM(JACKPOT_AMT)                                                          AS JACKPOT_AMT,
       COUNT_IF(JACKPOT_AMT <> 0)                                                AS ROWS_WITH_A_JACKPOT_AMT,
       SUM(SLOT_COIN_IN_AMT)                                                     AS COIN_IN,
       SUM(SLOT_COIN_OUT_AMT)                                                    AS COIN_OUT,
       COUNT_IF(START_TM = END_TM)                                               AS ZERO_LENGTH_ROWS,
       COUNT_IF(CREATED_DTTM < '2026-10-31' AND UPDATED_DTTM >= '2026-10-31')    AS CHANGED_SINCE_OCT31,
       MIN(TRANSACTION_NBR)                                                      AS NUMBER_FROM,
       MAX(TRANSACTION_NBR)                                                      AS NUMBER_TO
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD = 'CAC'
  AND (BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31' OR BUSINESS_DT BETWEEN '2026-11-10' AND '2026-11-20')
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, 2, 3, 4, 5;


-- ------------------------------------------------------------------------------------------
-- A2. THE YARDSTICK, DAY BY DAY
--     Slot play only, deleted rows left out. One line for each day of August, and one line
--     each for June, July, September, October and November to measure against.
--     On one bet anything can happen. Over thousands of bets, what the casino really wins
--     stays close to a steady share of theo, so each ratio below should sit in about the
--     same place from line to line.
--       PLAY_TO_THEO     ordinary play alone, before any jackpot row is counted.
--       BEFORE_TO_THEO   with the jackpot rows we had before November.
--       TODAY_TO_THEO    with the late rows too.
--     How to read the days of Aug 10 to 20 against the other lines:
--       BEFORE_TO_THEO in line and TODAY_TO_THEO far below = the late rows count jackpots a
--         second time. Then one of these shows how:
--           JACKPOT_ROWS_BEFORE about normal = the jackpots were already there as rows.
--           JACKPOT_ROWS_BEFORE near zero and PLAY_TO_THEO well below the other lines = the
--             jackpots were already taken out inside the ordinary play rows.
--       BEFORE_TO_THEO far above the other lines and TODAY_TO_THEO in line = the jackpots
--         really were missing and today's number is the right one.
--     JACKPOTS_ADDED by day is also what to set beside the reporter's day-by-day sheet.
-- ------------------------------------------------------------------------------------------
WITH R AS (
    SELECT BUSINESS_DT,
           IFF(BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31',
               TO_CHAR(BUSINESS_DT, 'YYYY-MM-DD DY'),
               TO_CHAR(BUSINESS_DT, 'YYYY-MM') || ' whole month')                                     AS SLICE,
           IFF(USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%', 1, 0)                     AS IS_JACKPOT,
           IFF(CREATED_DTTM >= '2026-10-31' AND DATEDIFF('day', BUSINESS_DT, CREATED_DTTM) > 30, 1, 0)  AS IS_LATE,
           WIN_LOSS_AMT,
           THEO_WIN_AMT
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE PROPERTY_CD = 'CAC'
      AND BUSINESS_DT BETWEEN '2026-06-01' AND '2026-11-30'
      AND GAME_TYPE_CD = 'S'
      AND COALESCE(DELETE_IND, 'N') <> 'Y'
),
S AS (
    SELECT SLICE,
           COUNT(DISTINCT BUSINESS_DT)                                 AS DAYS,
           SUM(THEO_WIN_AMT)                                           AS THEO,
           SUM((1 - IS_JACKPOT) * (1 - IS_LATE) * WIN_LOSS_AMT)        AS PLAY_ACTUAL,
           SUM(IS_JACKPOT * (1 - IS_LATE))                             AS JACKPOT_ROWS_BEFORE,
           SUM(IS_JACKPOT * (1 - IS_LATE) * WIN_LOSS_AMT)              AS JACKPOTS_BEFORE,
           SUM(IS_JACKPOT * IS_LATE)                                   AS JACKPOT_ROWS_ADDED,
           SUM(IS_JACKPOT * IS_LATE * WIN_LOSS_AMT)                    AS JACKPOTS_ADDED,
           SUM((1 - IS_JACKPOT) * IS_LATE * WIN_LOSS_AMT)              AS OTHER_ADDED
    FROM R
    GROUP BY SLICE
)
SELECT SLICE,
       DAYS,
       THEO,
       PLAY_ACTUAL,
       JACKPOT_ROWS_BEFORE,
       JACKPOTS_BEFORE,
       JACKPOT_ROWS_ADDED,
       JACKPOTS_ADDED,
       OTHER_ADDED,
       PLAY_ACTUAL + JACKPOTS_BEFORE                                                             AS ACTUAL_BEFORE,
       PLAY_ACTUAL + JACKPOTS_BEFORE + JACKPOTS_ADDED + OTHER_ADDED                              AS ACTUAL_TODAY,
       ROUND(PLAY_ACTUAL / NULLIF(THEO, 0), 3)                                                   AS PLAY_TO_THEO,
       ROUND((PLAY_ACTUAL + JACKPOTS_BEFORE) / NULLIF(THEO, 0), 3)                               AS BEFORE_TO_THEO,
       ROUND((PLAY_ACTUAL + JACKPOTS_BEFORE + JACKPOTS_ADDED + OTHER_ADDED) / NULLIF(THEO, 0), 3) AS TODAY_TO_THEO
FROM S
ORDER BY SLICE;


-- ------------------------------------------------------------------------------------------
-- A3. WHO WROTE THE ADDED AND THE CHANGED ROWS, AND HOW LONG AFTER THE DAY
--     Every CAC August row that was created or updated since 10/31.
--       LAST_DML_CD       the load's own note of what it last did to the row.
--       JOB_NAME          the job whose batch last wrote the row.
--       NIGHTS_WRITTEN    a handful = bursts. Many = something that runs every night.
--       DAYS_LATE_...     days between the business day and the write. If the middle value
--                         is about the same on the ADDED and the CHANGED lines, one routine
--                         that works a fixed distance back did both.
--       CLOCK_FROM, CLOCK_TO   the time of day of the writes, on the clock CREATED_DTTM
--                         is kept in.
-- ------------------------------------------------------------------------------------------
WITH TOUCHED AS (
    SELECT IFF(CREATED_DTTM >= '2026-10-31', '1 ADDED', '2 CHANGED')          AS WHAT_HAPPENED,
           IFF(CREATED_DTTM >= '2026-10-31', CREATED_DTTM, UPDATED_DTTM)      AS WRITTEN_AT,
           BUSINESS_DT,
           IFF(USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%',
               TRIM(USER_INITIAL), 'ordinary play')                           AS ROW_KIND,
           TIME_ZONE,
           LAST_DML_CD,
           DELETE_IND,
           BATCH_ID,
           WIN_LOSS_AMT
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE PROPERTY_CD = 'CAC'
      AND BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
      AND (CREATED_DTTM >= '2026-10-31' OR UPDATED_DTTM >= '2026-10-31')
),
BATCH_JOB AS (
    SELECT B.BATCH_ID,
           MAX(J.JOB_NAME)    AS JOB_NAME
    FROM DAAS_PROD.DAAS_COMMON.BATCH_S02 B
    LEFT JOIN DAAS_PROD.DAAS_COMMON.JOB J
           ON J.JOB_ID = B.JOB_ID
    WHERE B.BATCH_ID IN (SELECT BATCH_ID FROM TOUCHED)
    GROUP BY B.BATCH_ID
)
SELECT T.WHAT_HAPPENED,
       T.ROW_KIND,
       T.TIME_ZONE,
       T.LAST_DML_CD,
       T.DELETE_IND,
       BJ.JOB_NAME,
       COUNT(*)                                                    AS ROW_CNT,
       SUM(T.WIN_LOSS_AMT)                                         AS ACTUAL,
       COUNT(DISTINCT T.BUSINESS_DT)                               AS BUSINESS_DAYS,
       COUNT(DISTINCT T.WRITTEN_AT::DATE)                          AS NIGHTS_WRITTEN,
       COUNT(DISTINCT T.BATCH_ID)                                  AS BATCHES,
       MIN(T.WRITTEN_AT)                                           AS FIRST_WRITTEN,
       MAX(T.WRITTEN_AT)                                           AS LAST_WRITTEN,
       MIN(DATEDIFF('day', T.BUSINESS_DT, T.WRITTEN_AT))           AS DAYS_LATE_LEAST,
       MEDIAN(DATEDIFF('day', T.BUSINESS_DT, T.WRITTEN_AT))        AS DAYS_LATE_MIDDLE,
       MAX(DATEDIFF('day', T.BUSINESS_DT, T.WRITTEN_AT))           AS DAYS_LATE_MOST,
       MIN(TO_CHAR(T.WRITTEN_AT, 'HH24:MI'))                       AS CLOCK_FROM,
       MAX(TO_CHAR(T.WRITTEN_AT, 'HH24:MI'))                       AS CLOCK_TO
FROM TOUCHED T
LEFT JOIN BATCH_JOB BJ
       ON BJ.BATCH_ID = T.BATCH_ID
GROUP BY 1, 2, 3, 4, 5, 6
ORDER BY 1, ROW_CNT DESC;


-- ------------------------------------------------------------------------------------------
-- A4. IS THERE AN OLDER ROW FOR THE SAME JACKPOT, UNDER ANY GUEST?
--     The first look compared guest and time and found no older twin. A copy can sit under
--     another guest number or another time, so this goes by the amount: for each late
--     jackpot row it looks for an older row on the same business day, or the day either
--     side, that holds the same amount to the dollar, whatever guest it is under.
--     Round amounts repeat by chance, so the second set of lines is a control: jackpot rows
--     loaded at the time on the other August days, put through the same test. Those rows
--     are not copies of anything, so the share of them that finds a match is the share
--     that chance alone gives.
--       OLDER_ROW_KIND   what the matching older row is. "none" = no older row holds that
--                        amount.
--       SAME_GUEST, SAME_MACHINE, SAME_TIME   how close the older row is.
--       OLDER_ONE_STILL_LIVE   yes = both rows count today.
--     Late rows matching far more often than the control, above all on the same machine,
--     means a second copy. A JPADJ row matching an older JACKPOT row is to be expected: an
--     adjustment answers an earlier jackpot.
-- ------------------------------------------------------------------------------------------
WITH JP AS (
    SELECT RATINGS_FACT_SK,
           GUEST_UNIQUE_ID,
           BUSINESS_DT,
           START_TM,
           SLOT_MACHINE_NBR,
           DELETE_IND,
           CREATED_DTTM,
           WIN_LOSS_AMT,
           JACKPOT_AMT,
           IFF(USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%',
               TRIM(USER_INITIAL), 'ordinary play')                               AS ROW_KIND,
           ROUND(ABS(IFF(JACKPOT_AMT <> 0, JACKPOT_AMT, WIN_LOSS_AMT)))           AS WHOLE_DOLLARS
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE PROPERTY_CD = 'CAC'
      AND BUSINESS_DT BETWEEN '2026-07-31' AND '2026-09-01'
      AND (JACKPOT_AMT <> 0 OR USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%')
),
SUBJECT AS (
    SELECT JP.*,
           IFF(CREATED_DTTM >= '2026-10-31', '1 late rows', '2 control: other August days')   AS TESTED
    FROM JP
    WHERE BUSINESS_DT BETWEEN '2026-08-01' AND '2026-08-31'
      AND COALESCE(DELETE_IND, 'N') <> 'Y'
      AND ROW_KIND <> 'ordinary play'
      AND WHOLE_DOLLARS > 0
      AND (CREATED_DTTM >= '2026-10-31' OR BUSINESS_DT NOT BETWEEN '2026-08-10' AND '2026-08-20')
),
BEST AS (
    SELECT S.RATINGS_FACT_SK,
           O.ROW_KIND                                                  AS OLDER_ROW_KIND,
           IFF(O.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID, 'yes', 'no')     AS SAME_GUEST,
           IFF(O.SLOT_MACHINE_NBR = S.SLOT_MACHINE_NBR, 'yes', 'no')   AS SAME_MACHINE,
           IFF(O.START_TM = S.START_TM, 'yes', 'no')                   AS SAME_TIME,
           IFF(O.DELETE_IND = 'Y', 'no', 'yes')                        AS OLDER_ONE_STILL_LIVE
    FROM SUBJECT S
    JOIN JP O
      ON O.WHOLE_DOLLARS = S.WHOLE_DOLLARS
     AND O.RATINGS_FACT_SK <> S.RATINGS_FACT_SK
     AND O.CREATED_DTTM < '2026-10-31'
     AND O.BUSINESS_DT BETWEEN DATEADD('day', -1, S.BUSINESS_DT) AND DATEADD('day', 1, S.BUSINESS_DT)
    QUALIFY ROW_NUMBER() OVER (PARTITION BY S.RATINGS_FACT_SK
                               ORDER BY IFF(O.SLOT_MACHINE_NBR = S.SLOT_MACHINE_NBR, 0, 1),
                                        IFF(O.GUEST_UNIQUE_ID = S.GUEST_UNIQUE_ID, 0, 1),
                                        IFF(O.START_TM = S.START_TM, 0, 1),
                                        IFF(O.DELETE_IND = 'Y', 1, 0),
                                        O.RATINGS_FACT_SK) = 1
)
SELECT S.TESTED,
       S.ROW_KIND                               AS TESTED_ROW_KIND,
       COALESCE(B.OLDER_ROW_KIND, 'none')       AS OLDER_ROW_KIND,
       COALESCE(B.SAME_GUEST, '-')              AS SAME_GUEST,
       COALESCE(B.SAME_MACHINE, '-')            AS SAME_MACHINE,
       COALESCE(B.SAME_TIME, '-')               AS SAME_TIME,
       COALESCE(B.OLDER_ONE_STILL_LIVE, '-')    AS OLDER_ONE_STILL_LIVE,
       COUNT(*)                                 AS ROW_CNT,
       SUM(S.JACKPOT_AMT)                       AS JACKPOT_AMT,
       SUM(S.WIN_LOSS_AMT)                      AS ACTUAL
FROM SUBJECT S
LEFT JOIN BEST B
       ON B.RATINGS_FACT_SK = S.RATINGS_FACT_SK
GROUP BY 1, 2, 3, 4, 5, 6, 7
ORDER BY 1, ROW_CNT DESC;


-- ------------------------------------------------------------------------------------------
-- A5. THE THREE GUESTS WITH THE MOST LATE JACKPOT MONEY ON 8/14: their three days in summary
--     On the reporter's sample day most of the late money belongs to a few very heavy
--     players. For each of the top three this sums the guest's rows on 8/13, 8/14 and 8/15
--     by kind. The guests are numbered 1, 2 and 3. No guest number is shown.
--     A player who is paid that much by hand has bet a great deal, so if nothing was taken
--     out for those jackpots at the time, the ordinary play lines would show the casino
--     winning far more than theo.
--       Ordinary play ACTUAL many times its THEO, and no jackpot rows loaded at the time =
--         the jackpots were not counted before November.
--       Ordinary play ACTUAL near or below its THEO = the jackpots were already inside the
--         ordinary play, and the late rows count them again.
--       Jackpot rows loaded at the time for the same guest = they were already there as rows.
--     COIN_IN and COIN_OUT are as the table stores them. The view takes the jackpot back
--     out of coin out on jackpot rows, so on those rows the table's coin out is expected
--     to include it.
-- ------------------------------------------------------------------------------------------
WITH TOP3 AS (
    SELECT GUEST_UNIQUE_ID,
           GUEST_RANK
    FROM (
        SELECT GUEST_UNIQUE_ID,
               ROW_NUMBER() OVER (ORDER BY SUM(JACKPOT_AMT) DESC, GUEST_UNIQUE_ID)    AS GUEST_RANK
        FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
        WHERE PROPERTY_CD = 'CAC'
          AND BUSINESS_DT = '2026-08-14'
          AND CREATED_DTTM >= '2026-10-31'
          AND COALESCE(DELETE_IND, 'N') <> 'Y'
          AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%')
        GROUP BY GUEST_UNIQUE_ID
    ) RANKED
    WHERE GUEST_RANK <= 3
)
SELECT T.GUEST_RANK,
       F.BUSINESS_DT,
       IFF(F.USER_INITIAL ILIKE '%JACKPOT%' OR F.USER_INITIAL ILIKE 'JPADJ%',
           TRIM(F.USER_INITIAL), 'ordinary play')                    AS ROW_KIND,
       IFF(F.CREATED_DTTM >= '2026-10-31', '2 late', '1 at the time') AS LOADED,
       F.DELETE_IND,
       COUNT(*)                                AS ROW_CNT,
       COUNT(DISTINCT F.SLOT_MACHINE_NBR)      AS MACHINES,
       SUM(F.SLOT_COIN_IN_AMT)                 AS COIN_IN,
       SUM(F.SLOT_COIN_OUT_AMT)                AS COIN_OUT,
       SUM(F.JACKPOT_AMT)                      AS JACKPOT_AMT,
       SUM(F.WIN_LOSS_AMT)                     AS ACTUAL,
       SUM(F.THEO_WIN_AMT)                     AS THEO,
       MIN(F.START_TM)                         AS FIRST_START,
       MAX(F.END_TM)                           AS LAST_END
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT F
JOIN TOP3 T
  ON T.GUEST_UNIQUE_ID = F.GUEST_UNIQUE_ID
WHERE F.PROPERTY_CD = 'CAC'
  AND F.BUSINESS_DT BETWEEN '2026-08-13' AND '2026-08-15'
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, 2, 3, 4, 5;


-- ==========================================================================================
-- PART B.  WHAT WROTE THE NOVEMBER ROWS, AND WHERE
-- ==========================================================================================

-- ------------------------------------------------------------------------------------------
-- B1. IS THERE A ROUTINE THAT GOES BACK TO OLD JACKPOT ROWS?
--     CAC jackpot rows for the business months March to October, by month.
--     The first look showed some 2,400 older CAC August rows with no theo, which is what
--     jackpot rows look like, touched between 11/2 and 12/3. The sample day's late rows
--     landed about three months after the day itself. That looks like something that goes
--     back to jackpots a fixed time later.
--       TOUCHED_LATE      rows loaded at the time and last updated more than 30 days after
--                         the business day. In every month, with the same middle distance =
--                         a standing routine that was there under HVR too. Only from one
--                         month on = something new.
--       LOADED_LATE       rows first loaded more than 30 days after the business day. This
--                         shows whether any month besides August got late rows.
--       TAGGED_PACIFIC and TAGGED_OTHER   which feed last wrote the row.
-- ------------------------------------------------------------------------------------------
WITH J AS (
    SELECT TO_CHAR(DATE_TRUNC('MONTH', BUSINESS_DT), 'YYYY-MM')       AS BUSINESS_MONTH,
           DATEDIFF('day', BUSINESS_DT, CREATED_DTTM)                 AS LOADED_AFTER_DAYS,
           DATEDIFF('day', BUSINESS_DT, UPDATED_DTTM)                 AS TOUCHED_AFTER_DAYS,
           CREATED_DTTM,
           UPDATED_DTTM,
           TIME_ZONE,
           DELETE_IND,
           WIN_LOSS_AMT
    FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
    WHERE PROPERTY_CD = 'CAC'
      AND BUSINESS_DT BETWEEN '2026-03-01' AND '2026-10-31'
      AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%')
)
SELECT BUSINESS_MONTH,
       COUNT(*)                                                                                   AS JACKPOT_ROWS,
       COUNT_IF(LOADED_AFTER_DAYS > 30)                                                           AS LOADED_LATE,
       SUM(IFF(LOADED_AFTER_DAYS > 30 AND COALESCE(DELETE_IND, 'N') <> 'Y', WIN_LOSS_AMT, 0))     AS ACTUAL_LOADED_LATE,
       MIN(IFF(LOADED_AFTER_DAYS > 30, CREATED_DTTM, NULL))                                       AS FIRST_LATE_LOAD,
       MAX(IFF(LOADED_AFTER_DAYS > 30, CREATED_DTTM, NULL))                                       AS LAST_LATE_LOAD,
       COUNT_IF(LOADED_AFTER_DAYS <= 30 AND TOUCHED_AFTER_DAYS > 30)                              AS TOUCHED_LATE,
       MIN(IFF(LOADED_AFTER_DAYS <= 30 AND TOUCHED_AFTER_DAYS > 30, TOUCHED_AFTER_DAYS, NULL))    AS TOUCHED_DAYS_LEAST,
       MEDIAN(IFF(LOADED_AFTER_DAYS <= 30 AND TOUCHED_AFTER_DAYS > 30, TOUCHED_AFTER_DAYS, NULL)) AS TOUCHED_DAYS_MIDDLE,
       MAX(IFF(LOADED_AFTER_DAYS <= 30 AND TOUCHED_AFTER_DAYS > 30, TOUCHED_AFTER_DAYS, NULL))    AS TOUCHED_DAYS_MOST,
       MIN(IFF(LOADED_AFTER_DAYS <= 30 AND TOUCHED_AFTER_DAYS > 30, UPDATED_DTTM, NULL))          AS FIRST_LATE_TOUCH,
       MAX(IFF(LOADED_AFTER_DAYS <= 30 AND TOUCHED_AFTER_DAYS > 30, UPDATED_DTTM, NULL))          AS LAST_LATE_TOUCH,
       COUNT_IF(TIME_ZONE = 'Pacific')                                                            AS TAGGED_PACIFIC,
       COUNT_IF(TIME_ZONE <> 'Pacific')                                                           AS TAGGED_OTHER
FROM J
GROUP BY BUSINESS_MONTH
ORDER BY BUSINESS_MONTH;


-- ------------------------------------------------------------------------------------------
-- B2. THE LOADER: which procedures write these rows, and when did their code change?
--     Every version of any PROD procedure that mentions RATINGS_FACT together with JP11RD
--     (the raw jackpot field), JPADJ or the words JACKPOT - MANUAL. A procedure that is
--     redeployed leaves its old version behind as a row with a DELETED time.
--       A version created in August or since late October = the load's code changed at a
--       time that matters here.
--     PROCEDURE_TEXT is filled in for the versions in use now and for any replaced since
--     8/1. If the text makes the paste too big, send the other columns and I will ask for
--     the one I need.
-- ------------------------------------------------------------------------------------------
SELECT PROCEDURE_SCHEMA,
       PROCEDURE_NAME,
       ARGUMENT_SIGNATURE,
       CREATED,
       LAST_ALTERED,
       DELETED,
       LENGTH(PROCEDURE_DEFINITION)                                                    AS TEXT_LENGTH,
       MD5(REGEXP_REPLACE(PROCEDURE_DEFINITION, '\\s+', ''))                           AS TEXT_FINGERPRINT,
       IFF(DELETED IS NULL OR DELETED >= '2026-08-01', PROCEDURE_DEFINITION, NULL)     AS PROCEDURE_TEXT
FROM SNOWFLAKE.ACCOUNT_USAGE.PROCEDURES
WHERE PROCEDURE_CATALOG = 'DAAS_PROD'
  AND PROCEDURE_DEFINITION ILIKE '%RATINGS_FACT%'
  AND (PROCEDURE_DEFINITION ILIKE '%JP11RD%'
    OR PROCEDURE_DEFINITION ILIKE '%JPADJ%'
    OR PROCEDURE_DEFINITION ILIKE '%JACKPOT - MANUAL%')
ORDER BY PROCEDURE_NAME, CREATED DESC;


-- ------------------------------------------------------------------------------------------
-- B3. REPLAYS SINCE LATE JULY
--     Every call to the replay procedure, on any table, summed by day, ticket and table. A
--     replay of raw CMS records makes the load process them again, which can show up in
--     RATINGS_FACT as rows written by SYSTEM. The window starts in late July so that
--     anything done around Aug 10 to 20 shows as well.
-- ------------------------------------------------------------------------------------------
SELECT CREATED_DTTM::DATE                                                  AS REPLAY_DAY,
       CREATED_BY,
       TICKET_ID,
       SCHEMA_NAME,
       TABLE_NAME,
       COUNT(*)                                                            AS CALLS,
       SUM(ROWS_UPDATED)                                                   AS ROWS_UPDATED,
       MIN(CREATED_DTTM)                                                   AS FIRST_CALL,
       MAX(CREATED_DTTM)                                                   AS LAST_CALL,
       MIN(LEFT(REGEXP_REPLACE(CONDITIONS, '\\s+', ' '), 200))             AS ONE_CONDITION
FROM DAAS_PROD.DAAS_COMMON.DATA_REPLAY_LOG
WHERE CREATED_DTTM >= '2026-07-25'
GROUP BY 1, 2, 3, 4, 5
ORDER BY 1, FIRST_CALL;


-- ------------------------------------------------------------------------------------------
-- B4. WHEN EACH PROPERTY SWITCHED FEEDS
--     The list that says which properties have moved from HVR to OpenFlow, with every
--     column it has. To set beside B6: did each property's late rows start landing right
--     after its switch?
-- ------------------------------------------------------------------------------------------
SELECT *
FROM OPENFLOW_INGESTION.OPENFLOW_CONFIG.DB2_PROPERTY_CUTOVER
ORDER BY 1, 2;


-- ------------------------------------------------------------------------------------------
-- B5. WHERE THE RAW RECORDS LIVE
--     The fact carries a few raw CMS field names (JP11RD, STTMRD, ENTMRD). This finds the
--     raw tables that hold them, on the HVR side and on the OpenFlow side, and shows which
--     of the columns that say how a record arrived each one has. The next step is to pull
--     one late jackpot's raw records and read how and when it came in.
-- ------------------------------------------------------------------------------------------
SELECT TABLE_SCHEMA,
       TABLE_NAME,
       LISTAGG(COLUMN_NAME, ', ') WITHIN GROUP (ORDER BY COLUMN_NAME)      AS COLUMNS_FOUND
FROM DAAS_PROD.INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_SCHEMA IN ('DAAS_RAW_HETCMS', 'DAAS_RAW_HETCMS_OPENFLOW')
  AND COLUMN_NAME IN ('JP11RD', 'STTMRD', 'ENTMRD', 'JOB_NAME', 'PROGRAM_NAME', 'OPERATION_DATE', 'OPERATION_TYPE',
                      'OPERATION_SEQUENCE_NBR', 'CREATED_DATE', 'REPLAY_COUNTER', 'PROPERTY_CODE', 'TIME_ZONE')
GROUP BY TABLE_SCHEMA, TABLE_NAME
HAVING COUNT_IF(COLUMN_NAME IN ('JP11RD', 'STTMRD', 'ENTMRD')) > 0
ORDER BY TABLE_SCHEMA, TABLE_NAME;


-- ------------------------------------------------------------------------------------------
-- B6. EVERY PROPERTY: which days got late rows, and when did they land?
--     Rows loaded since 10/31 onto August and September 2026 business days at every
--     property, and onto February 2024 at PLV and BLV, which the workbook also shows
--     moving. WCL is left out: its history was loaded in one piece on 11/11 under
--     DAASI-3914, which is a different matter.
--       ACTUAL_ADDED            to set beside the workbook's gap for each property.
--       FIRST_DAY, LAST_DAY, BUSIEST_DAY   the business days hit. The same days at every
--                               property = one event. Different days by property, each
--                               near that property's switch in B4 = the switch itself.
--       FIRST_LANDED, LAST_LANDED, NIGHTS   when the rows were written. LAST_LANDED in the
--                               last few days, or any September line = it is still going on.
--       DAYS_LATE_LEAST, DAYS_LATE_MOST   days between the business day and the write.
--       CLOCK_FROM, CLOCK_TO    the time of day of the writes. The same clock time at every
--                               property = a job on our side. A time that moves with each
--                               property's own time zone = a job at the casino system.
-- ------------------------------------------------------------------------------------------
SELECT PROPERTY_CD,
       TO_CHAR(DATE_TRUNC('MONTH', BUSINESS_DT), 'YYYY-MM')                                      AS BUSINESS_MONTH,
       COUNT(*)                                                                                  AS ROWS_ADDED,
       COUNT_IF(USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%')                   AS JACKPOT_ROWS_ADDED,
       SUM(IFF(COALESCE(DELETE_IND, 'N') <> 'Y', WIN_LOSS_AMT, 0))                               AS ACTUAL_ADDED,
       SUM(IFF(COALESCE(DELETE_IND, 'N') <> 'Y'
               AND (USER_INITIAL ILIKE '%JACKPOT%' OR USER_INITIAL ILIKE 'JPADJ%'),
               WIN_LOSS_AMT, 0))                                                                 AS JACKPOTS_ADDED,
       MIN(BUSINESS_DT)                                                                          AS FIRST_DAY,
       MAX(BUSINESS_DT)                                                                          AS LAST_DAY,
       MODE(BUSINESS_DT)                                                                         AS BUSIEST_DAY,
       COUNT(DISTINCT BUSINESS_DT)                                                               AS DAYS_HIT,
       MIN(CREATED_DTTM)                                                                         AS FIRST_LANDED,
       MAX(CREATED_DTTM)                                                                         AS LAST_LANDED,
       COUNT(DISTINCT CREATED_DTTM::DATE)                                                        AS NIGHTS,
       MIN(DATEDIFF('day', BUSINESS_DT, CREATED_DTTM))                                           AS DAYS_LATE_LEAST,
       MAX(DATEDIFF('day', BUSINESS_DT, CREATED_DTTM))                                           AS DAYS_LATE_MOST,
       MIN(TO_CHAR(CREATED_DTTM, 'HH24:MI'))                                                     AS CLOCK_FROM,
       MAX(TO_CHAR(CREATED_DTTM, 'HH24:MI'))                                                     AS CLOCK_TO,
       MIN(TIME_ZONE)                                                                            AS TIME_ZONE_FROM,
       MAX(TIME_ZONE)                                                                            AS TIME_ZONE_TO,
       MIN(CREATED_BY)                                                                           AS CREATED_BY_FROM,
       MAX(CREATED_BY)                                                                           AS CREATED_BY_TO
FROM DAAS_PROD.DAAS_CORE.RATINGS_FACT
WHERE PROPERTY_CD <> 'WCL'
  AND (    BUSINESS_DT BETWEEN '2026-08-01' AND '2026-09-30'
       OR (PROPERTY_CD IN ('PLV', 'BLV') AND BUSINESS_DT BETWEEN '2024-02-01' AND '2024-02-29'))
  AND CREATED_DTTM >= '2026-10-31'
GROUP BY 1, 2
ORDER BY ACTUAL_ADDED;
