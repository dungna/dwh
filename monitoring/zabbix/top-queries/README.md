# Zabbix monitor — F88 DWH Oracle Top 20 Queries

Theo dõi top 20 SQL chiếm tài nguyên nhất trong cửa sổ trượt 1 giờ trên Oracle DWH (`prod-dwh-02 / orcldwh1`). Cảnh báo sớm khi xuất hiện cursor contention, hard parse hoặc query "ăn" hết CPU.

## Tổng quan kiến trúc

```
                       ┌──────────────────────────┐
                       │  Oracle prod-dwh-02      │
                       │  user: ZABBIX_MON        │
                       │  V$ACTIVE_SESSION_HISTORY│
                       └──────────┬───────────────┘
                                  │ sqlplus (read-only)
                                  ▼
       ┌──────────────────────────────────────────────────┐
       │ Zabbix Agent host (run_query.py + python-oracledb)│
       │  UserParameter: oracle.top20.aggregate           │
       │  UserParameter: oracle.top20.raw                 │
       │  UserParameter: oracle.top20.discovery (LLD)     │
       └──────────────────┬───────────────────────────────┘
                          │ JSON
                          ▼
       ┌──────────────────────────────────────────────────┐
       │ Zabbix Server                                    │
       │  Master items + Dependent items + JSONPath       │
       │  LLD 20 rank → 10 item prototypes mỗi rank       │
       │  Triggers: top1 sessions, cursor pin S, hard par.│
       └──────────────────────────────────────────────────┘
```

Lý do chọn V$ASH thay vì V$SQL/V$SQLAREA:
- V$SQL có thể bị age out khỏi shared pool → metric mất tính liên tục.
- V$ASH sample mỗi giây, ổn định, cửa sổ trượt 1h luôn đầy đủ.
- Phù hợp với Diagnostic Pack license đã có (`control_management_pack_access = DIAGNOSTIC+TUNING`).

## File trong gói

| File | Vai trò |
|---|---|
| `01-master-query.sql` | Trả về 20 dòng top SQL — dùng làm raw master item |
| `02-aggregate-metrics.sql` | Trả về 1 dòng metric tổng hợp — dùng cho trigger |
| `run_query.py` | Wrapper python-oracledb (thin mode) → output JSON cho Zabbix Agent |
| `zabbix_agent_userparameters.conf` | UserParameter config cho Zabbix Agent |
| `zbx_template_oracle_top20.yaml` | Template Zabbix 6.0+ (import qua UI) — gồm items, triggers, dashboard built-in |
| `smoke-test.sh` | Test toàn bộ stack (Python, oracledb, credential, network, query, agent) |
| `DASHBOARD.md` | Hướng dẫn 3 cách build dashboard (built-in / manual / Grafana) |

## Cấu trúc metric

### Aggregate item (`oracle.top20.aggregate`) — 1 row, 10 cột

Dùng làm master item. 9 dependent items parse JSONPath từ đó.

| Trường | Kiểu | Ý nghĩa |
|---|---|---|
| `sample_count_1h` | int | Tổng samples ASH trong 1h |
| `total_db_time_sec_1h` | int | DB time của top 20 SQL (sum) |
| `top1_sql_id` | text | SQL_ID nóng nhất |
| `top1_username` | text | User chạy top1 |
| `top1_samples` | int | Samples top1 |
| `top1_db_time_sec` | int | DB time top1 (s) |
| `top1_distinct_sessions` | int | Số session khác nhau cùng kẹt vào top1 |
| `cursor_pin_wait_samples` | int | Samples đang đợi `cursor: pin S wait on X` |
| `library_lock_samples` | int | Samples đang đợi `library cache lock` |
| `hard_parse_signature_count` | int | Số signature có >5 SQL_ID khác nhau (thiếu bind) |

### Raw item (`oracle.top20.raw`) — 20 row JSON array

Master item cho LLD. Mỗi phần tử có 13 trường:

| Trường | Ý nghĩa |
|---|---|
| `rank` | 1..20 |
| `sql_id` | Oracle SQL_ID |
| `username` | Owner schema gây ra |
| `samples` | Số samples ASH |
| `db_time_sec` | samples × 10s |
| `cpu_sec` | session_state = ON CPU |
| `wait_sec` | session_state = WAITING |
| `distinct_sessions` | session khác nhau |
| `top_machine` | Machine xuất hiện nhiều nhất |
| `top_event` | Wait event chính |
| `plan_count` | Số plan_hash khác nhau (>1 = plan flip) |
| `sql_text` | 200 ký tự đầu của SQL |

LLD discovery (`oracle.top20.discovery`) tạo cố định 20 rank 1..20 → mỗi rank có 10 item prototype.

## Triggers

| Tên | Severity | Điều kiện | Mặc định |
|---|---|---|---|
| Top1 SQL chiếm >N session đồng thời (HIGH) | HIGH | `top1_sessions ≥ {$F88.TOP20.HIGH.SESSIONS}` | 10 |
| Top1 SQL chiếm >N session đồng thời (WARN) | WARNING | `5 ≤ top1_sessions < 10` | 5 |
| Top1 SQL DB time >Ns/1h | HIGH | `top1_db_time_sec > {$F88.TOP20.CRIT.DBTIME}` | 3600 |
| cursor: pin S wait bùng phát | WARNING | `cursor_pin_wait > {$F88.TOP20.WARN.CURSORPIN}` | 50 |
| Nhiều signature thiếu bind | INFO | `hard_parse_count > {$F88.TOP20.WARN.HARDPARSE}` | 10 |

Tất cả ngưỡng đều configurable qua macro template.

## Hướng dẫn deploy

### 1. Trên Oracle DB — verify quyền ZABBIX_MON

ZABBIX_MON đã có sẵn (xác nhận `2026-06-04`):

```sql
-- Phải có: SELECT_CATALOG_ROLE + SELECT V_$ACTIVE_SESSION_HISTORY + SELECT DBA_USERS
SELECT privilege FROM dba_sys_privs WHERE grantee = 'ZABBIX_MON';
SELECT granted_role FROM dba_role_privs WHERE grantee = 'ZABBIX_MON';
SELECT table_name FROM dba_tab_privs
 WHERE grantee = 'ZABBIX_MON' AND table_name IN ('V_$ACTIVE_SESSION_HISTORY','DBA_USERS');
```

Nếu thiếu (script tham khảo, **chờ DBA xác nhận trước khi chạy**):
```sql
-- Optional, chỉ chạy khi missing:
GRANT SELECT ON V_$ACTIVE_SESSION_HISTORY TO ZABBIX_MON;
GRANT SELECT ON DBA_USERS TO ZABBIX_MON;
GRANT SELECT_CATALOG_ROLE TO ZABBIX_MON;  -- mở V$SQL/V$SQLAREA/V$SQLSTATS
```

License: yêu cầu Diagnostic Pack. Verify:
```sql
SHOW PARAMETER control_management_pack_access;  -- phải = DIAGNOSTIC+TUNING
```

### 2. Trên Zabbix Agent host (Oracle Linux 8.10)

```bash
# 2.1 Cài Python 3.11 + python-oracledb (KHÔNG cần Oracle Instant Client)
sudo dnf install -y python3.11 python3.11-pip
sudo python3.11 -m pip install oracledb

# 2.2 Test connect nhanh trước khi cấu hình Zabbix
python3.11 -c "import oracledb; c=oracledb.connect(user='ZABBIX_MON', password='<pwd>', dsn='prod-dwh-02:1521/orcldwh1'); print(c.version)"
# Kỳ vọng: 12.1.0.2.0

# 2.3 Tạo thư mục script
sudo mkdir -p /etc/zabbix/scripts/oracle
sudo chown zabbix:zabbix /etc/zabbix/scripts/oracle

# 2.4 Copy file
sudo cp 01-master-query.sql      /etc/zabbix/scripts/oracle/
sudo cp 02-aggregate-metrics.sql /etc/zabbix/scripts/oracle/
sudo cp run_query.py             /etc/zabbix/scripts/oracle/
sudo chmod 0750 /etc/zabbix/scripts/oracle/run_query.py
sudo chown zabbix:zabbix /etc/zabbix/scripts/oracle/*

# 2.5 Credential (KHÔNG commit file này!)
sudo tee /etc/zabbix/scripts/oracle/.netrc > /dev/null <<'EOF'
TNS=prod-dwh-02:1521/orcldwh1
USER=ZABBIX_MON
PASS=__REPLACE_ME__
EOF
sudo chmod 0600 /etc/zabbix/scripts/oracle/.netrc
sudo chown zabbix:zabbix /etc/zabbix/scripts/oracle/.netrc

# 2.6 UserParameters
sudo cp zabbix_agent_userparameters.conf /etc/zabbix/zabbix_agentd.d/oracle_top20.conf
sudo systemctl restart zabbix-agent

# 2.7 Test thủ công với user zabbix
sudo -u zabbix python3.11 /etc/zabbix/scripts/oracle/run_query.py /etc/zabbix/scripts/oracle/02-aggregate-metrics.sql
sudo -u zabbix python3.11 /etc/zabbix/scripts/oracle/run_query.py /etc/zabbix/scripts/oracle/01-master-query.sql

# 2.8 Smoke test toàn bộ stack (chạy script này TRƯỚC khi import template)
sudo cp smoke-test.sh /etc/zabbix/scripts/oracle/
sudo chmod 0750 /etc/zabbix/scripts/oracle/smoke-test.sh
sudo bash /etc/zabbix/scripts/oracle/smoke-test.sh
# Phải thấy: "Passed: N | Failed: 0" trước khi sang bước 3.

# 2.9 Test qua Zabbix Agent
zabbix_agentd -t oracle.top20.aggregate
zabbix_agentd -t oracle.top20.raw
zabbix_agentd -t oracle.top20.discovery
```

### 3. Trên Zabbix Server UI

1. **Configuration → Templates → Import** → chọn `zbx_template_oracle_top20.yaml`.
2. **Configuration → Hosts** → chọn host Zabbix Agent đang giám sát Oracle → tab **Templates** → Link template `F88 DWH Oracle Top 20 Queries`.
3. Tuỳ chỉnh macros nếu cần (tab **Macros** của host).
4. Sau ~2 phút Zabbix sẽ:
   - Pull `oracle.top20.aggregate` + 9 dependent metrics.
   - LLD discover 20 rank → tạo 200 item prototype (10 metric × 20 rank).
   - Bật 5 trigger.

### 4. Dashboard

Template đã có sẵn dashboard built-in 9 widget (4 number + 3 graph + 1 table + 1 problems). Sau khi link template, vào **Hosts → host_name → Dashboards tab** để xem.

Hướng dẫn chi tiết: 3 cách tạo dashboard (built-in / manual UI / Grafana) trong file riêng — xem **`DASHBOARD.md`**.

## Bảo mật

- Không commit file `.netrc` chứa password lên git. Đề xuất dùng **Zabbix vault** (HashiCorp Vault, CyberArk) nếu workspace hỗ trợ — thay vì file flat.
- ZABBIX_MON đang dùng PROFILE = DEFAULT (`PASSWORD_LIFE_TIME = UNLIMITED`). Theo finding `.agent/rules/security.md`, nên áp dụng `F88_SERVICE_PROFILE` cho user này.
- Wrapper `run_sqlplus.sh` không log password ra stdout/stderr. Nếu cần debug, tạm thời dùng env var `set -x` rồi xoá.
- File quyền: `.netrc` 0600 zabbix:zabbix, script 0750 zabbix:zabbix.

## Hiệu năng & blast radius

- Master query (~1100 ASH samples/h) chạy hết **~50–200ms** trên DB.
- Polling 60s × 2 query = 2 lần execute/phút từ ZABBIX_MON. So với DBSNMP đang chạy 26 session/poll mỗi 30s — đây là tải rất nhỏ.
- Không tăng số connection: sqlplus tạo session ngắn rồi disconnect.
- Không bao giờ chạy DDL/DML trên Oracle.

## Mở rộng

Sau khi production stable, có thể bổ sung:

| Bước | Metric | Trigger gợi ý |
|---|---|---|
| 2 | `top20.aggregate.sample_count_1h` | warn nếu giảm đột ngột >50% (DB rảnh bất thường) |
| 3 | Per-user breakdown (LLD theo username thay vì rank) | top user theo db_time |
| 4 | Materialized view AWR snapshot | so sánh ngày-trên-ngày |
| 5 | Forecast — Zabbix `forecast()` trên top1_db_time | dự báo 1h tới |

## Troubleshooting

### Lỗi "Preprocessing failed: No row returned" / "Empty output from agent"

Nguyên nhân thường gặp:

| Triệu chứng | Cách kiểm tra | Cách sửa |
|---|---|---|
| Agent chưa chạy được Python | `zabbix_agentd -t oracle.top20.aggregate` | Cài `python3.11 -m pip install oracledb` cho user zabbix |
| File credential chưa đúng | `sudo -u zabbix cat /etc/zabbix/scripts/oracle/.netrc` | Sửa `TNS=host:port/service` (không có `//` trước!) |
| ZABBIX_MON không connect được | `sudo -u zabbix python3.11 /etc/zabbix/scripts/oracle/run_query.py /etc/zabbix/scripts/oracle/02-aggregate-metrics.sql` | Verify password, firewall 1521, listener |
| V$ASH thiếu quyền | Chạy SQL trên DB: `SELECT COUNT(*) FROM V$ACTIVE_SESSION_HISTORY WHERE ROWNUM=1;` với ZABBIX_MON | Grant: `GRANT SELECT ON V_$ACTIVE_SESSION_HISTORY TO ZABBIX_MON;` |
| Agent timeout (15s) | `tail /var/log/zabbix/zabbix_agentd.log` | Tăng `Timeout=30` trong zabbix_agentd.conf |
| Kết quả 0 row | `sample_count_1h = 0` thật sự (DB rảnh) | Đợi tải hoặc giảm filter trong SQL |

### Output mong đợi khi chạy thủ công

```bash
$ sudo -u zabbix python3.11 /etc/zabbix/scripts/oracle/run_query.py /etc/zabbix/scripts/oracle/02-aggregate-metrics.sql
[{"sample_count_1h":1161,"total_db_time_sec_1h":10780,"top1_db_time_sec":6710,"top1_sql_id":"5ppt2690pz46j",...}]
```

Phải là **JSON array `[...]`** (1 phần tử cho aggregate, 20 phần tử cho raw). Nếu output là `ZBX_NOTSUPPORTED:` ở stderr → script lỗi, đọc message để debug.

### Lỗi "ORA-01017: invalid username/password"

ZABBIX_MON đang dùng PROFILE DEFAULT với `PASSWORD_LIFE_TIME=UNLIMITED` nên không hết hạn, nhưng có thể bị lock sau khi nhập sai nhiều lần:
```sql
SELECT account_status FROM dba_users WHERE username='ZABBIX_MON';
-- Nếu LOCKED:
ALTER USER ZABBIX_MON ACCOUNT UNLOCK;
```

### Lỗi "DPY-3010: connections to this database server version are not supported"

python-oracledb thin mode hỗ trợ Oracle 12.1+. Bạn đang chạy 12.1.0.2.0 → OK. Nếu DB cũ hơn (11g), cần fallback sang thick mode (`oracledb.init_oracle_client()` + Instant Client).



Tại thời điểm tạo template (2026-06-04), aggregate metric thật trả về:

| Metric | Giá trị | Trigger? |
|---|---|---|
| top1_sql_id | `5ppt2690pz46j` | — |
| top1_username | `PT_HANHHTM3` | — |
| top1_distinct_sessions | **17** | 🔴 HIGH (>10) |
| top1_db_time_sec | 6710 | 🔴 HIGH (>3600) |
| cursor_pin_wait_samples | 125 | 🟠 WARN (>50) |
| library_lock_samples | 291 | — (chưa có trigger) |
| hard_parse_signature_count | 14 | 🟡 INFO (>10) |

→ Tất cả trigger sẽ FIRE ngay khi deploy. Đây chính là vấn đề `5ppt2690pz46j` (PT_HANHHTM3 INSERT INC_TY_LE_THU treo 17 session) đã thấy ở phiên trước. Khi user fix xong, alert tự clear.
