# MEMORY.md — Kho ghi nhớ chi tiết F88 DWH

> Cập nhật lần cuối: 2026-06-03
> Nguồn: hội thoại audit Oracle ORCLDWH1 ngày 2026-06-03. Khi có thay đổi, cập nhật mục tương ứng + đánh dấu ngày. Đồng bộ với `.agent/rules/memory.md`.

---

## 1. Database Instance

| Mục | Giá trị |
|---|---|
| Version | Oracle 12.1.0.2.0 EE (64-bit Linux) — **End of Support** |
| DB name | `ORCLDWH1` (DB unique: `orcldwh2`) |
| Instance / Host | `orcldwh2` / `prod-dwh-02` |
| Status | OPEN, READ WRITE, PRIMARY, ACTIVE |
| Log mode | ARCHIVELOG |
| CDB | NO (non-CDB legacy) |
| Created | 2018-08-22 |
| Startup | 2025-11-19 (uptime ~6.5 tháng tính tới 2026-06-03) |
| Charset | AL32UTF8 / AL16UTF16 |
| NLS | AMERICAN / AMERICA |

### Cấu hình memory
- `sga_target = sga_max_size = 30 GB`
- `pga_aggregate_target = 6 GB`, `pga_aggregate_limit = 13 GB`
- `memory_target = 0` (không AMM)
- `lock_sga = TRUE`, `pre_page_sga = TRUE`
- `inmemory_size = 0` (không dùng IMC)
- Buffer cache hiện tại: ~10 GB (DEFAULT pool, 8K)

### Sessions
- `processes = 2000` (đang dùng ~421)
- `sessions = 3040` (đang dùng ~290; 54 active, 236 inactive)
- `db_writer_processes = 4`
- `job_queue_processes = 1000`

### Top consumer session theo user (snapshot 2026-06-03)
| User | Sessions |
|---|---|
| DEBEZIUM | 27 |
| DBSNMP | 26 |
| ODIDEV_ODI_REPO | 26 |
| ODIPROD_ODI_REPO | 19 |
| DUONGHA | 15 |
| TRANH2 | 13 |
| LUONGCT | 12 |

---

## 2. Hiệu năng — vấn đề cần theo dõi

### Metrics chính
- **Buffer cache hit ratio: 82.43%** (thấp, chuẩn ≥ 90%)
- **PGA cache hit: 78.75%** (thấp)
- Library cache pin hit: 98.42%
- PGA over-allocation: 0
- Blocked sessions: 0

### Wait events (toàn cục từ startup)
| Event | Avg wait (cs) | Ý nghĩa |
|---|---|---|
| `cursor: pin S wait on X` | **484.87** ⚠️ | Hard parsing nặng, shared pool contention |
| `direct path read` | 0.46 | Full table scan DWH (bình thường) |
| `db file sequential read` | 0.04 | Index lookup |
| `db file parallel read` | 0.74 | I/O song song |

### Buffer cache advisory
| Cache size | Physical reads (relative) |
|---|---|
| 10 GB (hiện tại) | 1.00x |
| 14 GB | 0.66x |
| 16 GB | 0.56x |
| 20 GB | 0.44x |

→ Tăng `sga_target` lên 40-48 GB sẽ giảm 30-50% physical reads.

### Top SQL nặng tài nguyên (1h, 2026-06-03 15:13–16:13)

| SQL_ID | DB time (s) | User | Mô tả |
|---|---|---|---|
| `81c5uu7wuz1dv` | 454 | DEBEZIUM | LogMiner CDC (chạy mãi mãi, bình thường) |
| `3w8p788vf4mu0` | 161 | F88DWH | `CREATE TABLE test_PTDT_OBJECT AS SELECT...` (ad-hoc dev) |
| `9p9qqg5bjry8s` | 43 | DEBEZIUM | Snapshot `W_LOAN_SCH_DTL_F` |
| `d2p22umnz0suv` | 86 | PTSP_NGOCDH3 | "ELIGIBLE BASE" trên `W_LOAN_DTL_F` + `VW_W_PAWN_F` (3 plan_hash → optimizer flip) |
| 6 SQL_ID khác (cùng plan 3553238110) | 138 tổng | DUONGHA | "Khoản vay B0" — hard parse do literal |
| 3 SQL_ID (cùng plan 2822345043) | ~22 | LUONGCT | Pawn DWH report — chỉ khác `TO_DATE(...)` |
| `cdsxpjbz5krrd` | 5 (×26 lần) | F88DWH | Tableau "Custom SQL Query" |
| `772s25v1y0x8k` | 16 | SYS | Zabbix/EM poll `v$shared_pool_advice` 560k lần |

→ **Vấn đề bind variable** rõ rệt ở DUONGHA, LUONGCT, PTSP_NGOCDH3.

---

## 3. Schemas / Users (238 user tổng)

### Phân loại
| Nhóm | Số lượng | Mô tả |
|---|---|---|
| Hệ thống Oracle | ~30 | SYS, SYSTEM, DBSNMP, AUDSYS, XDB, ... |
| Sample schemas | 7 | HR, OE, PM, IX, SH, BI, SCOTT (đều LOCKED) |
| DWH environments | 6 | DEVDWH, UATDWH, PRODDWH, STGDWH, STGPROD, F88DWH |
| ODI repository | 21 | ODIDEV_*, ODIPROD_*, ODI_EXPDP |
| Phòng ban (prefix) | ~120 | CLKD_*, CNTT_*, KTNB_*, KT_*, PT_*, QLNV_*, QLTS_*, QLT_*, QTDL_*, QTNNL_*, QTRR_* (~28, lớn nhất), TCQT_*, VHIT_*, VH_*, S1_*, HV_*, BTL_*, CDS_*, KHDL_*, QRTT_*, NVQT_* |
| Service / app | 10 | DEBEZIUM, MOBILE_APP, PT_CHAT_BOT, METADATA_USER, DS_U, AUDIT_U, EXT_SYSONE, ZABBIX_MON, TAICHINH, USER_TEST |
| Cá nhân khác | ~30 | ANHDT10, BACHPX, DUONGHA, LUONGCT, TRANH2, ... |

### Trạng thái
| Trạng thái | Số lượng |
|---|---|
| OPEN | 132 |
| LOCKED | 69 |
| EXPIRED & LOCKED | 37 |

### Profile
- Toàn bộ user dùng `PROFILE = DEFAULT` với:
  - `PASSWORD_LIFE_TIME = UNLIMITED`
  - `FAILED_LOGIN_ATTEMPTS = UNLIMITED`
  - `PASSWORD_REUSE_TIME = UNLIMITED`

### Service account đáng lưu ý
- **`ZABBIX_MON`**: Zabbix Oracle ODBC monitoring, role `CONNECT` + `SELECT_CATALOG_ROLE`, chỉ SELECT trên V$DATABASE/V$INSTANCE/V$SESSION/... Tạo 2025-07-10. Đặc biệt: chưa từng login dù tạo gần 1 năm → cần xác minh Zabbix có thực sự dùng không.
- **`DEBEZIUM`**: CDC streaming qua LogMiner, 27 sessions, SQL_ID `81c5uu7wuz1dv` chạy liên tục.
- **`DBSNMP`**: OEM agent, 26 sessions, login mỗi 30s, có quyền `SELECT ANY DICTIONARY`.

---

## 4. Bảo mật — finding hiện tại (2026-06-03)

### 🔴 CRITICAL
1. **`KHIEMPS`** (LOCKED 2026-05-05) và **`PT_HIEUMX2`** (LOCKED 2025-12-12) còn DBA-equivalent privs: `ALTER SYSTEM`, `ALTER USER`, `BECOME USER`, `GRANT ANY PRIVILEGE`, `GRANT ANY ROLE`, `SELECT/INSERT/UPDATE/DELETE ANY TABLE`, `EXECUTE ANY PROCEDURE`, `CREATE ANY PROCEDURE/TRIGGER`, `DROP USER`, `UNLIMITED TABLESPACE`. Không có `EXPIRY_DATE`. → Backdoor accounts.
2. **`F88DWH`** (OPEN, login hàng ngày) có toàn bộ DBA-grade privs với **`ADMIN OPTION = YES`** → app credential nếu lộ = DBA.
3. Oracle 12.1.0.2 hết support — không nhận patch security.
4. User cá nhân có `SELECT ANY TABLE`: `HANHDTM`, `PT_TUANGA` (+`INSERT/UPDATE ANY TABLE`), `METADATA_USER`, `EXT_SYSONE`, 6 user `VHIT_*`, `VH_CNTT`, `CNTT_TAMNV2`, `CNTT_THANHNT8`, `DUCPD` (locked nhưng còn quyền). 11 user có `SELECT ANY DICTIONARY` (đọc password hash).

### 🟠 HIGH
- Profile DEFAULT yếu (UNLIMITED everywhere) cho tất cả 132 user OPEN.
- Hash 10G/11G còn tồn tại, có thể crack offline → cần `SQLNET.ALLOWED_LOGON_VERSION_SERVER=12`.
- `SYSTEM` đang dùng (login hôm nay) — nên đổi sang named DBA account.
- `DBSNMP` có khả năng vẫn dùng default password.
- `ODI_EXPDP` OPEN, có `DATAPUMP_EXP_FULL_DATABASE` + `DATAPUMP_IMP_FULL_DATABASE`, không login từ 2022-12-13.
- 14 user OPEN chưa từng login (orphan accounts): NVQT_QUANTV, VHIT_HUYVQ7, VHIT_NINHDH, QRTT_LOCLT, KTNB_DIEPTTN, KTNB_QUYNHTTH, KTNB_GIANGPTH2, CNTT_HIEUDG, CNTT_TAMPT, ZABBIX_MON, ODIDEV_IAU_VIEWER, ODIDEV_IAU_APPEND, ODIDEV_UMS, ODIDEV_WLS_RUNTIME.
- 30+ user OPEN không login >90 ngày (STGPROD, STGDWH, UATDWH, ODIDEV_*, EXT_SYSONE, ...).

### 🟡 MEDIUM
- `EXT_SYSONE`: tài khoản đối tác System One, last login 2025-07-10, có `SELECT ANY TABLE`.
- DEVDWH có 1 db_link, SYS có 2 db_link → audit destination + connection user.
- `DEVDWH` có quyền production-level (CREATE/EXECUTE ANY PROCEDURE, ANY TABLE DML).
- `DUCPD` LOCKED nhưng vẫn giữ `SELECT ANY TABLE`.

### 🟢 LOW
- Sample schemas HR/OE/PM/IX/SH/BI/SCOTT vẫn tồn tại với UNLIMITED TABLESPACE.
- Username trùng lặp / typo: `QTRR_LOCLT` vs `QRTT_LOCLT`.
- Chưa thấy Unified Audit / FGA cho schema F88DWH (W_LOAN_*, W_PAWN_F).

---

## 5. ETL — Bảng `F88DWH.W_DAG_MONITOR`

Đây là **Airflow DAG registry** của F88.

### Metadata
- 251 dòng, 22 cột, 0 PK, 0 index, segment 512 KB.
- Avg row length 1638 bytes. Stats analyze 2026-05-20.
- `DAG_ID` distinct 251/251 → khóa logic.

### Cột chính
| Cột | Kiểu | Vai trò |
|---|---|---|
| `MAIN_DAG_ID` | VARCHAR2(50) | DAG cha (gom nhóm), 65 distinct |
| `DAG_ID` | VARCHAR2(200) | DAG con — UNIQUE |
| `SOURCE_CONN_ID` | VARCHAR2(50) | `oracle_f88_dwh` / `sharepoint_f88_data` |
| `DESTINATION_CONN_ID` | VARCHAR2(50) | DWH / SharePoint / `presign_url_f88_api` |
| `QUERY` | CLOB | SQL query |
| `SAVE_FOLDER`, `FILE_NAME` | VARCHAR2 | Folder/file đích |
| `REPORT_NAME` | VARCHAR2(250) | Tên báo cáo |
| `OVERWRITE` | NUMBER(1) | 0/1 |
| `FREQ` | VARCHAR2(50) | daily/monthly/weekly/yearly/annually/adhoc/root |
| `DEPARTMENT`, `REQUESTOR` | VARCHAR2 | Phòng ban + người yêu cầu |
| `TYPE` | VARCHAR2(50) | Mô tả pipeline |
| `STATUS` | NUMBER(1) | 0/1 (tắt/bật) |
| `PATTERN_TYPE` | VARCHAR2(100) | `DWH2SHAREPOINT` / `DWH2S3` / `SHAREPOINT2DWH` |
| `TABLE_METADATA` | NCLOB | Schema metadata cho ingest |
| `SCHEDULE_INTERVAL` | VARCHAR2(30) | Cron (NULL ở 76/91 active DWH→SP DAG) |
| `START_DATE`, `CREATED_DT` | DATE | |
| `TAGS` | CLOB | Airflow tags |
| `REASON` | VARCHAR2(1000) | Lịch sử update |
| `DESCRIPTION` | VARCHAR2(1000) | Mô tả nghiệp vụ |

### Phân bố
| PATTERN_TYPE | Tổng | STATUS=1 |
|---|---|---|
| DWH2SHAREPOINT | 191 | 91 |
| SHAREPOINT2DWH | 41 | — |
| DWH2S3 | 19 | — |

| Phòng ban | Số DAG |
|---|---|
| Vận hành | 26 |
| PTKD | 20 |
| HR | 15 |
| TNKH, PTĐT | 13 mỗi |
| (NULL) | 20 |

- Requestor `tranh2` = 24/91 DAG active (>26%).
- Có DAG `DAILY_*` nhưng `freq=monthly/yearly` → tên không khớp lịch chạy thật.
- 76/91 DAG active có `SCHEDULE_INTERVAL = NULL` → lịch ở Airflow hoặc MAIN DAG cha.

### Khuyến nghị
- Thêm UNIQUE INDEX/PK trên `DAG_ID`.
- `SAVE_FOLDER` chỉ 1 giá trị `Downloaded` → có thể bỏ hoặc DEFAULT.
- `SELECT *` query trên bảng này nặng vì kéo CLOB/NCLOB.

---

## 6. ODI (Oracle Data Integrator)

### Server hợp lệ
- **`prod-odi-oem.f88.local`**: ODI Studio + Agent + OEM. OS user `oracle`. 27 sessions.
  - Schemas: `ODIPROD_ODI_REPO` (4), `ODIPROD_OPSS` (2), `ODIPROD_IAU_APPEND` (2), `ODIPROD_IAU_VIEWER` (2), `DBSNMP` (17).
  - WebLogic schemas (`ODIPROD_WLS`, `ODIPROD_WLS_RUNTIME`, `ODIPROD_MDS`, `ODIPROD_UMS`) last login 2026-01-08 → WebLogic chưa restart 5 tháng.

### Kết nối phụ (đáng nghi)
- **`prod-data-job`** (Airflow worker): 26 sessions `ODIDEV_ODI_REPO` + 9 `ODIPROD_ODI_REPO` + 3 F88DWH. OS user cá nhân `tuanga`. Connection leak: idle 16+ ngày, 1.4M giây.
- **`prod-jump-cntt-01`** (jump server): 5 sessions `ODIPROD_ODI_REPO`, OS user `hoangnm` (cá nhân, không service).

### Status repository
- ODI Prod repo (`ODIPROD_ODI_REPO`): 740 objects, last DDL 2026-05-14 (active).
- ODI Dev repo (`ODIDEV_ODI_REPO`): last DDL 2026-01-12 → **5 tháng không deploy code** nhưng vẫn bị `prod-data-job` kết nối thường xuyên.

### Khuyến nghị
- Tách credential: tạo `AIRFLOW_ODI_READER` riêng cho `prod-data-job`.
- Set `IDLE_TIME = 60` (phút) ở profile cho ODI users.
- Force kill session idle >7 ngày.
- `hoangnm` ở jump server nên dùng `CNTT_HOANGNM` cá nhân, không phải service account.
- Audit xem `ODIDEV_*` còn cần thiết không.

---

## 7. Hành động đề xuất (cập nhật khi user thực hiện)

| TT | Hành động | Trạng thái |
|---|---|---|
| 1 | Revoke DBA-grade privs khỏi `KHIEMPS`, `PT_HIEUMX2` | ⏳ chưa làm |
| 2 | Revoke ADMIN OPTION + tách F88DWH thành owner + ETL user | ⏳ |
| 3 | Revoke `*ANY TABLE` khỏi user cá nhân | ⏳ |
| 4 | Tạo profile password mới + áp dụng cho user thật | ⏳ |
| 5 | Đổi password `SYSTEM`, `DBSNMP`, kiểm tra default | ⏳ |
| 6 | DROP orphan accounts (>180 ngày không login) | ⏳ |
| 7 | Lập kế hoạch nâng cấp 12.1 → 19c | ⏳ |
| 8 | Set `SQLNET.ALLOWED_LOGON_VERSION_SERVER=12` | ⏳ |
| 9 | DROP sample schemas | ⏳ |
| 10 | Bật Unified Audit cho F88DWH | ⏳ |
| 11 | Sửa SQL của DUONGHA, LUONGCT dùng bind variable | ⏳ |
| 12 | Materialized view cho query Tableau `cdsxpjbz5krrd` | ⏳ |
| 13 | Force kill ODI zombie sessions ở `prod-data-job` | ⏳ |
| 14 | Đặt `IDLE_TIME = 60` cho profile ODI | ⏳ |

---

## 8. Quick reference SQL

### Tìm SQL hard parse (thiếu bind)
```sql
SELECT force_matching_signature, COUNT(DISTINCT sql_id) AS variants,
       SUM(executions) AS total_exec, SUM(elapsed_time)/1e6 AS total_sec
FROM v$sql
WHERE force_matching_signature <> 0
GROUP BY force_matching_signature
HAVING COUNT(DISTINCT sql_id) > 5
ORDER BY total_sec DESC FETCH FIRST 20 ROWS ONLY;
```

### Tìm session idle lâu
```sql
SELECT username, machine, osuser, sid, serial#, last_call_et/3600 AS idle_hours,
       logon_time, status
FROM v$session
WHERE type = 'USER' AND status = 'INACTIVE' AND last_call_et > 86400
ORDER BY last_call_et DESC;
```

### Audit user có quyền nguy hiểm
```sql
SELECT grantee, privilege, admin_option
FROM dba_sys_privs
WHERE privilege IN (
  'SELECT ANY TABLE','INSERT ANY TABLE','UPDATE ANY TABLE','DELETE ANY TABLE',
  'GRANT ANY PRIVILEGE','GRANT ANY ROLE','BECOME USER','ALTER SYSTEM',
  'ALTER USER','DROP USER','EXECUTE ANY PROCEDURE','SELECT ANY DICTIONARY'
)
AND grantee NOT IN ('SYS','SYSTEM','DBA','IMP_FULL_DATABASE','EXP_FULL_DATABASE',
                    'DATAPUMP_EXP_FULL_DATABASE','DATAPUMP_IMP_FULL_DATABASE')
ORDER BY grantee, privilege;
```

### Top SQL 1h gần đây từ ASH
```sql
SELECT sql_id, COUNT(*) AS samples,
       COUNT(*) * 10 AS db_time_sec
FROM v$active_session_history
WHERE sample_time > SYSDATE - INTERVAL '1' HOUR
  AND sql_id IS NOT NULL
GROUP BY sql_id
ORDER BY samples DESC FETCH FIRST 25 ROWS ONLY;
```


---

## 9. Zabbix monitoring stack

### Top 20 resource-intensive queries
- **Path:** `monitoring/zabbix/top-queries/`
- **Stack:** python-oracledb thin mode (KHÔNG dùng sqlplus / Instant Client — repo OL8.10 đã bỏ `oracle-instantclient19.8-*`)
- **Files:**
  - `01-master-query.sql` — top 20 SQL theo DB time (V$ASH 1h sliding)
  - `02-aggregate-metrics.sql` — 10 metric tổng hợp cho trigger
  - `run_query.py` — wrapper Python (timeout 15s, output JSON)
  - `zbx_template_oracle_top20.yaml` — Zabbix 6.0+ template (28 UUIDv4)
  - `zabbix_agent_userparameters.conf` — 3 UserParameter
  - `smoke-test.sh` — verify prerequisites trước khi import
- **Triggers:** 5 trigger ngưỡng configurable qua macro (`{$F88.TOP20.HIGH.SESSIONS}`, `{$F88.TOP20.CRIT.DBTIME}`, ...)
- **Window:** 60s polling, 1h sliding ASH
- **Performance:** ~50–200ms/query, 2 query/phút (negligible vs DBSNMP)
- **Status:** ⏳ chưa deploy lên prod Zabbix (chờ user)

### Lessons learned khi build (2026-06-04)
- Oracle 12.1 không có `JSON_ARRAYAGG` → dùng row output thay vì JSON build trong SQL.
- python-oracledb thin mode hỗ trợ Oracle 12.1+, không cần Instant Client.
- Zabbix 6.0+ strict UUIDv4 (version bit + variant bit), không nhận hex 32 ký tự bất kỳ. Generate bằng `uuid.uuid4()`.
- `triggers` ở root `zabbix_export`, KHÔNG nested trong `templates[]`.
- Item type Zabbix Agent passive = `ZABBIX_PASSIVE` trong YAML (không phải `ZABBIX_AGENT`).
- Wrapper Python preferred hơn bash + sqlplus + awk: dễ debug, robust JSON output, không phụ thuộc Instant Client.


### Production deployment (2026-06-04)
- **Zabbix server:** `nms.f88.co/zabbix/` (Zabbix 6.4.20)
- **Host monitored:** `prod-dwh-02` (hostid `11090`)
- **Template:** `F88 DWH Oracle Top 20 Resource-Intensive Queries` (templateid `11233`)
- **Dashboard:** `F88 DWH - Oracle Top 20 Queries` (dashboardid `346`, public, display 60s)
- **Items added vs spec gốc:**
  - `oracle.top20.text_table` (top 20 view) — itemid template `139554`, host `139576`
  - `oracle.top20.text_top10` (top 10 user-query view) — itemid template `139788`, host `139789`
- **Bug fix preprocessing JS:**
  - JSON master item dùng field `sql_text_preview` chứ không phải `sql_text` → fallback `r.sql_text || r.sql_text_preview`
  - Ký tự `…` (ellipsis) trong pad function thay bằng `..` để tránh encoding issue
- **Layout dashboard 346 cuối cùng:**
  - Hàng 1 (y=0, h=3): 4 number widget — top1 SQL_ID/user/DBtime/sessions
  - Hàng 2 (y=3, h=5): 3 SVG graph trend
  - Hàng 3 (y=8, h=8): Top 20 queries (left, w=12) + Top 10 user-query (right, w=12)
  - Hàng 4 (y=16, h=5): Active alerts (full-width)
