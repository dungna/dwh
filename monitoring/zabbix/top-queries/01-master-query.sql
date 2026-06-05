-- ============================================================================
-- F88 DWH — Zabbix Top 20 Resource-Intensive Queries (master query)
-- ============================================================================
-- Mục đích: Lấy top 20 SQL theo DB time trong cửa sổ trượt 1h gần nhất.
-- Run as : ZABBIX_MON
-- Window : 1 hour sliding (V$ACTIVE_SESSION_HISTORY)
-- Output : 20 row, mỗi row 1 SQL_ID — Zabbix dùng làm "Database monitor" item
--          theo phương án LLD (low-level discovery) hoặc dependent items.
-- Polling: khuyến nghị 60s (delay 1m). Tương đương 1 lần/phút, đủ để quan sát
--          xu hướng mà không tải DB (query này tốn ~50–200ms).
--
-- Quyền yêu cầu (ZABBIX_MON đã có sẵn, không cần grant thêm):
--   GRANT SELECT ON V_$ACTIVE_SESSION_HISTORY TO ZABBIX_MON;  -- ✓
--   GRANT SELECT_CATALOG_ROLE                  TO ZABBIX_MON; -- ✓ (V$SQL, V$SQLSTATS)
--   GRANT SELECT ON DBA_USERS                  TO ZABBIX_MON; -- ✓
-- License: yêu cầu Diagnostic Pack (control_management_pack_access đã = DIAGNOSTIC+TUNING).
--
-- Lưu ý Oracle 12.1.0.2:
-- - Không dùng JSON_ARRAYAGG (không có trong 12.1) → trả về dạng row.
-- - Dùng INTERVAL literal cho window 1h.
-- ============================================================================

WITH ash_top AS (
  SELECT a.sql_id,
         COUNT(*)                                                       AS samples,
         SUM(CASE WHEN a.session_state = 'ON CPU'  THEN 1 ELSE 0 END)   AS cpu_samples,
         SUM(CASE WHEN a.session_state = 'WAITING' THEN 1 ELSE 0 END)   AS wait_samples,
         COUNT(DISTINCT a.session_id)                                   AS distinct_sessions,
         MAX(a.user_id)                                                 AS last_user_id
    FROM v$active_session_history a
   WHERE a.sample_time > SYSDATE - INTERVAL '1' HOUR
     AND a.sql_id IS NOT NULL
   GROUP BY a.sql_id
),
ranked AS (
  SELECT t.*,
         ROW_NUMBER() OVER (ORDER BY samples DESC, sql_id) AS rnk
    FROM ash_top t
)
SELECT r.rnk                                  AS rank,
       r.sql_id                               AS sql_id,
       NVL(du.username, 'UNKNOWN')            AS username,
       r.samples                              AS samples,
       r.samples * 10                         AS db_time_sec,    -- ASH sample 10s/sample
       r.cpu_samples * 10                     AS cpu_sec,
       r.wait_samples * 10                    AS wait_sec,
       r.distinct_sessions                    AS distinct_sessions,
       (SELECT machine FROM (
          SELECT machine, COUNT(*) c
            FROM v$active_session_history
           WHERE sql_id = r.sql_id
             AND sample_time > SYSDATE - INTERVAL '1' HOUR
           GROUP BY machine
           ORDER BY c DESC
        ) WHERE ROWNUM = 1)                   AS top_machine,
       (SELECT NVL(event,'ON CPU') FROM (
          SELECT event, COUNT(*) c
            FROM v$active_session_history
           WHERE sql_id = r.sql_id
             AND sample_time > SYSDATE - INTERVAL '1' HOUR
           GROUP BY event
           ORDER BY c DESC
        ) WHERE ROWNUM = 1)                   AS top_event,
       (SELECT COUNT(DISTINCT plan_hash_value)
          FROM v$sql s WHERE s.sql_id = r.sql_id) AS plan_count,
       (SELECT SUBSTR(REPLACE(REPLACE(sql_text, CHR(10),' '), CHR(13),' '), 1, 200)
          FROM v$sql s WHERE s.sql_id = r.sql_id AND ROWNUM = 1) AS sql_text_preview
  FROM ranked r
  LEFT JOIN dba_users du ON du.user_id = r.last_user_id
 WHERE r.rnk <= 20
 ORDER BY r.rnk
