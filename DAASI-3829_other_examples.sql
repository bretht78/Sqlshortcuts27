-- =====================================================================================
-- DAASI-3829 · Offer Proofing · ARE THERE OTHER EXAMPLES?
-- Read-only. Runs against DAAS_PROD. Two queries. Run alongside the closing-evidence
-- file.
--
-- Everything so far checks the ten guests and two offers named in the ticket. These two
-- queries check everything else:
--   A   right now: is any recently sent offer missing from Offer Proofing?
--   B   looking back: did any other send date take as long as Oct 19 did?
--
-- B covers the same ground as query 4 in the closing-evidence file, over a longer
-- window. If you run B, skip query 4 there.
-- =====================================================================================


-- -------------------------------------------------------------------------------------
-- A. EVERY OFFER SENT IN THE LAST 14 DAYS, CHECKED AGAINST OFFER PROOFING.
--    One row per date. Each offer is counted on the date of its most recent send.
--      OFFERS_NOT_IN_PROOFING   offers with no rows at all in Offer Proofing. This is
--                               the ticket's symptom.
--      OFFERS_SHORT_OF_ROWS     offers that are there, but with fewer rows than were sent
--      ROWS_MISSING             how many rows short, in total
--      EXAMPLES                 up to five offer IDs with the biggest shortfall
--    How to read it:
--      The newest two or three dates can show missing rows. Those sends are still on
--      their way, because Offer Proofing is rebuilt about every 14 hours.
--      Any date three or more days old should show 0 in ROWS_MISSING. A number there
--      is another example, and EXAMPLES says where to look.
--    "Sent" follows the rules Offer Proofing itself uses: current, not deleted, and in
--    status M, P or S.
--    This compares the ledger with the 4-billion-row Offer Proofing table. Expect
--    several minutes.
-- -------------------------------------------------------------------------------------
WITH sent AS (
    SELECT OFFER_ID,
           MAX(OFFER_SENT_DT)::DATE AS last_sent,
           COUNT(*)                 AS rows_sent
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_LEDGER_FACT_VW
    WHERE OFFER_SENT_DT >= CURRENT_DATE() - 14
      AND OFFER_SENT_DT <  CURRENT_DATE() + 1
      AND TRIM(OFFER_STATUS_CD) IN ('M', 'P', 'S')
    GROUP BY OFFER_ID
),
shown AS (
    SELECT OFFER_ID,
           COUNT(*) AS rows_in_proofing
    FROM DAAS_PROD.DAAS_CORE_MARKETING_VW.OFFER_PROOFING_INACTIVE_PROPERTY_FACT_VW
    WHERE OFFER_ID IN (SELECT OFFER_ID FROM sent)
    GROUP BY OFFER_ID
),
compared AS (
    SELECT s.OFFER_ID,
           s.last_sent,
           s.rows_sent,
           COALESCE(p.rows_in_proofing, 0)                            AS rows_in_proofing,
           GREATEST(s.rows_sent - COALESCE(p.rows_in_proofing, 0), 0) AS rows_missing
    FROM sent s
    LEFT JOIN shown p
           ON p.OFFER_ID = s.OFFER_ID
)
SELECT last_sent,
       DAYNAME(last_sent)                                  AS weekday,
       COUNT(*)                                            AS offers_sent,
       SUM(rows_sent)                                      AS rows_sent,
       COUNT_IF(rows_in_proofing = 0)                      AS offers_not_in_proofing,
       COUNT_IF(rows_in_proofing > 0 AND rows_missing > 0) AS offers_short_of_rows,
       SUM(rows_missing)                                   AS rows_missing,
       ARRAY_TO_STRING(
           ARRAY_SLICE(
               ARRAY_AGG(IFF(rows_missing > 0, OFFER_ID, NULL))
                   WITHIN GROUP (ORDER BY rows_missing DESC),
               0, 5),
           ', ')                                           AS examples
FROM compared
GROUP BY last_sent
ORDER BY last_sent;


-- -------------------------------------------------------------------------------------
-- B. EVERY SEND DATE SINCE OCT 1: HOW LONG DID SENDS TAKE TO REACH OUR LEDGER?
--    One row per send date. For every offer first sent that day: the hours between the
--    start of the send date and the offer first landing in our offer ledger.
--    How to read it:
--      Find Oct 19. That is the day in the ticket.
--      Read down the HOURS columns. Any other date with a number as large as Oct 19's
--      is another example of the same delay. If Oct 19 looks like every other day,
--      then nothing unusual happened and this is simply how long a send takes.
--    (Two HOURS columns because I do not know yet whether the ledger inserts a new row
--     when an offer is mailed or updates an existing one. One of the two is the
--     meaningful one, and query 3 in the closing-evidence file tells me which.)
--    SLOWEST_OFFER_HOURS is the worst single offer that day.
--    This reads two months of the base ledger table. Give it a few minutes. If the base
--    table is refused for your role, skip it and tell me.
-- -------------------------------------------------------------------------------------
WITH per_offer AS (
    SELECT OFFER_ID,
           MIN(OFFER_SENT_DT)::DATE AS sent_date,
           MIN(CREATED_DTTM)        AS first_loaded,
           MIN(UPDATED_DTTM)        AS first_updated,
           COUNT(*)                 AS ledger_rows
    FROM DAAS_PROD.DAAS_CORE.OFFER_LEDGER_FACT
    WHERE OFFER_SENT_DT >= '2026-10-01'
      AND OFFER_SENT_DT <  CURRENT_DATE() + 1
      AND CURRENT_STATUS_IND = 'Y'
      AND DELETE_IND = 'N'
      AND TRIM(OFFER_STATUS_CD) = 'M'
    GROUP BY OFFER_ID
)
SELECT sent_date,
       DAYNAME(sent_date)                               AS weekday,
       COUNT(*)                                         AS offers_sent,
       SUM(ledger_rows)                                 AS ledger_rows,
       MEDIAN(DATEDIFF(hour, sent_date, first_loaded))  AS hours_to_first_load,
       MEDIAN(DATEDIFF(hour, sent_date, first_updated)) AS hours_to_first_update,
       MAX(DATEDIFF(hour, sent_date, first_loaded))     AS slowest_offer_hours
FROM per_offer
GROUP BY sent_date
ORDER BY sent_date;
