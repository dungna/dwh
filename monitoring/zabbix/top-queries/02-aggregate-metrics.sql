-- ============================================================================
-- F88 DWH — Zabbix Top 20 Queries — Aggregate Metrics (1 row trigger source)
-- ============================================================================
-- Mục đích: trả về 1 dòng metric tổng hợp để tạo trigger cảnh báo.
-- Output (10 cột):
--   sample_count_1h         : tổng samples ASH trong 1h (≈ activity tổng)
--   total_db_time_sec_1h    : tổng DB time của top 20
--   top1_db_time_sec        : DB time của SQL_ID nóng nhất
--   top1_sql_id             : SQL_ID của top 1
--   top1_username           : user gây ra top 1
--   top1_samples            : samples của top 1
--   top1_distinct_sessions  : số session cùng kẹt vào top 1 (signal cursor pin S)
--   cursor_pin_wait_samples : samples đang đứng trên cursor: pin S wait on X
--   library_lock_samples    : samples đang đứng trên library cache lock
--   hard_parse_signature_count : số signature có nhiều SQL_ID khác nhau (proxy thiếu bind)
-- ============================================================================

WITH ash AS (
  SELECT sql_id, session_state, event, session_id, user_id
    FROM v$active_session_history
   WHERE sample_time > SYSDATE - INTERVAL '1' HOUR
     AND sql_id IS NOT NULL
),
top20 AS (
  SELECT sql_id, COUNT(*) AS samples, COUNT(DISTINCT session_id) AS sess
    FROM ash
   GROUP BY sql_id
   ORDER BY samples DESC
   FETCH FIRST 20 ROWS ONLY
),
top1 AS (
  SELECT sql_id, samples, sess
    FROM top20
   WHERE ROWNUM = 1
),
hard_parse AS (
  SELECT COUNT(*) AS sig_count
    FROM (
      SELECT force_matching_signature
        FROM v$sql
       WHERE force_matching_signature <> 0
         AND last_active_time > SYSDATE - INTERVAL '1' HOUR
       GROUP BY force_matching_signature
      HAVING COUNT(DISTINCT sql_id) > 5
    )
)
SELECT
  (SELECT COUNT(*) FROM ash)                                   AS sample_count_1h,
  (SELECT NVL(SUM(samples) * 10, 0) FROM top20)                AS total_db_time_sec_1h,
  (SELECT NVL(samples * 10, 0) FROM top1)                      AS top1_db_time_sec,
  (SELECT sql_id FROM top1)                                    AS top1_sql_id,
  (SELECT NVL(MAX(du.username), 'UNKNOWN')
     FROM dba_users du
     JOIN ash a ON a.user_id = du.user_id
    WHERE a.sql_id = (SELECT sql_id FROM top1))                AS top1_username,
  (SELECT NVL(samples, 0) FROM top1)                           AS top1_samples,
  (SELECT NVL(sess, 0)    FROM top1)                           AS top1_distinct_sessions,
  (SELECT COUNT(*) FROM ash WHERE event = 'cursor: pin S wait on X') AS cursor_pin_wait_samples,
  (SELECT COUNT(*) FROM ash WHERE event = 'library cache lock')      AS library_lock_samples,
  (SELECT sig_count FROM hard_parse)                           AS hard_parse_signature_count
FROM dual
