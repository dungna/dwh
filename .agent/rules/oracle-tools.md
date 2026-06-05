# oracle-tools.md — MCP Oracle cheat sheet

Rule supplement: hướng dẫn ngắn gọn cách dùng MCP Oracle server hiệu quả.

## Tool ↔ use case

| Tool | Use case |
|---|---|
| `oracle_query` | SELECT/PLSQL tự do. Luôn dùng `:bind` thay vì literal. |
| `oracle_list_schemas` | Liệt kê 238 schema/user của instance. |
| `oracle_list_tables` | Tables theo schema. Default schema khi không truyền: `F88DWH`. |
| `oracle_describe_table` | Cột + datatype + nullable. |
| `oracle_show_create_table` | DDL từ DBMS_METADATA. |
| `oracle_list_indexes` / `oracle_index_usage` | Audit index, kiểm tra unused index. |
| `oracle_explain_plan` | EXPLAIN PLAN cho SQL cụ thể. |
| `oracle_query_optimize` | Combined: EXPLAIN + stats + index + anti-pattern detection. |
| `oracle_top_queries` | Top SQL theo `elapsed`/`cpu`/`buffer_gets`/`disk_reads`/`executions`. |
| `oracle_slow_queries` | V$SQL ordered by elapsed. |
| `oracle_server_info` | Version, instance, charset, uptime. |
| `oracle_server_parameters` | Init params (filter `like='%sga%'` etc). |
| `oracle_sga_status` | SGA components + dynamic memory. |
| `oracle_buffer_cache_analysis` | Buffer pool + hit ratio + advisory. |
| `oracle_session_pool_analysis` | Session/process usage breakdown. |
| `oracle_list_sessions` | V$SESSION (active_only mặc định True). |
| `oracle_audit_users` | dba_users tổng hợp (status, profile, last_login). |
| `oracle_audit_grants` | Roles + sys/object privs của 1 user. |
| `oracle_audit_active_sessions` | Sessions group theo user/program + resource. |
| `oracle_table_analyze` | Stats + segment size cho 1 table. |
| `oracle_table_fragmentation` | Tables vượt threshold % wasted space. |
| `oracle_table_comparison` | So sánh nhiều tables side-by-side. |
| `oracle_tuning_recommendations` | Phân tích SGA/PGA/cache + recommendations. |

## Best practices

### Query
- Luôn LIMIT: `FETCH FIRST n ROWS ONLY` hoặc `WHERE ROWNUM <= n`.
- Username/schema: `WHERE UPPER(username) = UPPER(:user)`.
- Tránh `SELECT *` trên bảng có CLOB/NCLOB lớn (ví dụ `W_DAG_MONITOR.QUERY`, `TABLE_METADATA`, `TAGS`).
- Date filter: `sample_time > SYSDATE - INTERVAL '1' HOUR` cho ASH.
- Khi lookup theo prefix user: `WHERE username LIKE 'QTRR\_%' ESCAPE '\'`.

### Audit thread
1. `oracle_audit_users` → snapshot 238 user.
2. Filter user OPEN có lastlogin > X ngày → orphan candidates.
3. `oracle_audit_grants` cho user nghi vấn → xem privileges.
4. Đối chiếu memory.md mục §4.

### Performance thread
1. `oracle_top_queries(sort_by='elapsed', limit=20)` → khái quát.
2. ASH 1h gần đây cho realtime: dùng `oracle_query` với SQL ở quick reference.
3. Gộp SQL_ID có cùng `force_matching_signature` hoặc cùng `plan_hash_value` → dấu hiệu thiếu bind.
4. Đối chiếu wait events với baseline `cursor: pin S wait on X` (đang là vấn đề tồn đọng).

### Bảng cụ thể
1. `oracle_describe_table` → cột.
2. `oracle_list_indexes` → index hiện có.
3. `oracle_table_analyze` → stats + size + last_analyzed.
4. Sample data (≤ 50 rows, không SELECT * nếu có LOB).
5. Nếu nghi ngờ fragment: `oracle_table_fragmentation`.

## Caveats về Oracle 12.1.0.2

- Một số V$ view của 19c không tồn tại (vd `DBA_HIST_ACTIVE_SESS_HISTORY` cần license Diagnostic Pack — kiểm tra trước khi query).
- `IDENTITY` columns có nhưng không dùng trong DWH F88.
- `DBMS_AUDIT_MGMT` API hơi khác bản 19c.
- Multitenant (PDB) **không dùng** — đây là non-CDB.
- Check before use: tránh dùng feature được giới thiệu trong 12.2/18c (vd `LISTAGG` với `ON OVERFLOW`, JSON_OBJECTAGG).

## Common SQL bind pattern

```sql
-- Dùng named bind
SELECT * FROM dba_users WHERE username = :user;

-- Date bind
SELECT sql_id, COUNT(*) FROM v$active_session_history
WHERE sample_time > :since
GROUP BY sql_id FETCH FIRST :n ROWS ONLY;

-- Multi schema lookup
SELECT owner, table_name, num_rows
FROM dba_tables
WHERE owner IN (:s1, :s2, :s3)
  AND num_rows > :min_rows;
```
