# === Finding Report: Top Resource-Intensive Queries (2026-06-04) ===

## 🔴 Kết quả Audit Hiệu năng
Đã thực hiện phân tích các truy vấn tiêu thụ tài nguyên cao nhất bằng `oracle_top_queries` (sort by elapsed).

**Top 5 Queries (Theo tổng thời gian thực thi):**
1. **SQL\_ID:** `81c5uu7wuz1dv` (Schema: DEBEZIUM)
   * **Ngữ cảnh:** Process CDC/LogMiner (`V$LOGMNR_CONTENTS`).
   * **Nhận xét:** Tải cao và liên tục, cần xác nhận phạm vi log cần đọc để tối ưu hóa điều kiện lọc.
2. **SQL\_ID:** `b6usrg82hwsa3` (Schema: SYS)
   * **Ngữ cảnh:** Thống kê Database (`dbms_stats`).
   * **Nhận xét:** Tác vụ định kỳ, cần tối ưu hóa phạm vi thống kê nếu có thể.
3. **SQL\_ID:** `fhf8upax5cxsz` (Schema: SYS)
   * **Ngữ cảnh:** Báo cáo hệ thống.
4. **SQL\_ID:** `0w26sk6t6gq98` (Schema: SYS)
   * **Ngữ cảnh:** Báo cáo hệ thống.
5. **SQL\_ID:** `20s7t9j03mfxp` (Schema: F88DWH)
   * **Ngữ cảnh:** Stored Procedure nghiệp vụ: `F88DWH.PROC_W_QTRR_RISK_LOAN_DAILY()`.
   * **🔴 PHÂN TÍCH TRỌNG TÂM:** Đây là luồng nghiệp vụ của DWH, cần được ưu tiên tối ưu.

## ✅ Khuyến Nghị Hành Động Tiếp Theo
1. **Ưu tiên 1:** Yêu cầu user cung cấp source code của `F88DWH.PROC_W_QTRR_RISK_LOAN_DAILY()`.
2. **Hành động:** Sau khi có code, sẽ tiến hành dùng `oracle_explain_plan` và `oracle_query_optimize` để tìm điểm nghẽn thực sự.

---
*Ngày ghi nhận: 2026-06-04*
*Người ghi nhận: Agent (Hệ thống)*


---

## Zabbix monitoring stack (2026-06-04)

### Top 20 resource-intensive queries
- **Path:** `monitoring/zabbix/top-queries/`
- **Stack:** python-oracledb thin mode (KHÔNG dùng sqlplus / Instant Client — repo OL8.10 đã bỏ `oracle-instantclient19.8-*`)
- **Files:**
  - `01-master-query.sql` — top 20 SQL theo DB time (V$ASH 1h sliding)
  - `02-aggregate-metrics.sql` — 10 metric tổng hợp cho trigger
  - `run_query.py` — wrapper Python (timeout 15s, output JSON)
  - `zbx_template_oracle_top20.yaml` — Zabbix 6.0+ template (28 UUIDv4 hợp lệ)
  - `zabbix_agent_userparameters.conf` — 3 UserParameter
  - `smoke-test.sh` — verify prerequisites trước khi import
- **Triggers:** 5 trigger ngưỡng configurable qua macro
- **Window:** 60s polling, 1h sliding ASH
- **Status:** ⏳ chưa deploy lên prod Zabbix (chờ user)

### Lessons learned
- Oracle 12.1 không có `JSON_ARRAYAGG` → dùng row output thay vì JSON build trong SQL.
- python-oracledb thin mode hỗ trợ Oracle 12.1+, không cần Instant Client.
- Zabbix 6.0+ strict UUIDv4 (version bit + variant bit). Generate bằng `uuid.uuid4()`.
- `triggers` ở root `zabbix_export`, KHÔNG nested trong `templates[]`.
- Item type Zabbix Agent passive = `ZABBIX_PASSIVE` trong YAML.
- Wrapper Python preferred hơn bash + sqlplus + awk: dễ debug, robust JSON output, không phụ thuộc Instant Client.


---

## Production deployment Zabbix (2026-06-04)
- **Zabbix server:** `nms.f88.co/zabbix/` (Zabbix 6.4.20)
- **Host monitored:** `prod-dwh-02` (hostid `11090`)
- **Template:** `F88 DWH Oracle Top 20 Resource-Intensive Queries` (templateid `11233`)
- **Dashboard:** `F88 DWH - Oracle Top 20 Queries` (dashboardid `346`)
- **Items production:**
  - `oracle.top20.text_table` itemid 139554/139576 — top 20 detail
  - `oracle.top20.text_top10` itemid 139788/139789 — top 10 user-query
- **Bug fix preprocessing JS:** raw JSON dùng field `sql_text_preview`, fallback `r.sql_text || r.sql_text_preview`. Ký tự `…` đổi `..` tránh encoding.
- **Layout dashboard 346:**
  - y=0 h=3: 4 number widget (top1 SQL_ID/user/DBtime/sessions)
  - y=3 h=5: 3 SVG graph trend
  - y=8 h=8: Top 20 queries (left w=12) + Top 10 user-query (right w=12)
  - y=16 h=5: Active alerts full-width
