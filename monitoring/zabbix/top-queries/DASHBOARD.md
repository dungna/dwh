# Dashboard guide — F88 DWH Oracle Top 20 Queries

Hướng dẫn 3 cách hiển thị data Top 20 trên Zabbix.

> **Tại sao không nhúng dashboard vào template YAML?**
> Schema YAML cho `dashboards` của Zabbix 6.0 rất kén version (vd `display_period` lúc int lúc string, threshold color/value reject INTEGER ở bản này lại cần STRING ở bản khác). Dùng API ổn định hơn, debug dễ hơn, lại idempotent — chạy lại update dashboard cũ thay vì duplicate.

## 3 cách triển khai

| Cách | Khi dùng | File hỗ trợ |
|---|---|---|
| **API script (khuyến nghị)** | Build nhanh, idempotent, debug dễ | `create_dashboard.py` |
| **Manual UI** | Customize chi tiết, không cần Python | (trong tài liệu này) |
| **Grafana** | Cross-host, alert multi-channel | (trong tài liệu này) |


## Cách 1: Python API script (khuyến nghị)

### Bước 1: Đảm bảo template đã link host

```
Configuration → Hosts → prod-dwh-02 → Templates → Link "F88 DWH Oracle Top 20 Queries"
```

Đợi 2 phút cho data pull về (Latest data → host → có giá trị).

### Bước 2: Tạo API token

```
User Settings → API tokens → Create API token
Name: dashboard-builder
Expires at: <không expire hoặc 1 năm>
→ Copy token
```

### Bước 3: Chạy script

```bash
pip install requests

export ZBX_URL='https://zabbix.f88.local'
export ZBX_TOKEN='<paste-token>'
export ZBX_HOST='prod-dwh-02'
python3 create_dashboard.py
```

Output kỳ vọng:
```
Login to https://zabbix.f88.local ...
Fetching items for host prod-dwh-02 ...
  found 211 items
Creating dashboard F88 DWH - Oracle Top 20 Queries ...
Done. Dashboard ID: 42
View: https://zabbix.f88.local/zabbix.php?action=dashboard.view&dashboardid=42
```

Click link để mở. Chạy lại script sẽ **update** dashboard (idempotent), không tạo bản trùng.


### Layout mặc định (24-col grid)

```
Hàng 1 (h=3): 4 number widgets - mỗi widget rộng 6 col
  ┌──────────┬──────────┬──────────┬──────────┐
  │ Top1     │ Top1     │ Top1     │ Top1     │
  │ SQL_ID   │ user     │ DBtime   │ sessions │
  └──────────┴──────────┴──────────┴──────────┘

Hàng 2 (h=5): 3 SVG graphs - mỗi graph rộng 8 col
  ┌────────────┬────────────┬────────────┐
  │ DBtime     │ cursor:    │ Hard parse │
  │ trend      │ pin S +    │ signatures │
  │            │ lib lock   │            │
  └────────────┴────────────┴────────────┘

Hàng 3 (h=8): text table + problems
  ┌────────────────────────────┬──────────┐
  │                            │ Active   │
  │ Top 20 queries text table  │ alerts   │
  │                            │          │
  └────────────────────────────┴──────────┘
```

### Customize layout

Mở `create_dashboard.py`, sửa hàm `build_widgets()`. Mỗi widget gồm:
- `type`: `item`, `svggraph`, `problems`, `clock`, `plaintext`, `graph`, ...
- `x, y`: vị trí grid 0-23
- `width, height`: kích thước (min 1×2)
- `fields`: tham số widget-specific

Chạy lại script → dashboard auto update.


## Cách 2: Manual UI build

Nếu không thích Python, build qua UI cũng OK.

### Tạo dashboard

```
Dashboards → All dashboards → Create dashboard
Name: F88 DWH - Top 20 (manual)
Display period: 60 seconds
Owner: <user của bạn>
Sharing: Public (để team xem được)
Save
```

### Widget A: Top 20 text table

```
Add widget → Type: Item value
Show: Value
Item: prod-dwh-02 → oracle.top20.text_table
Refresh: 60s
Advanced configuration:
  - Description: tắt
  - Time: tắt
  - Change indicator: tắt
  - Value font size: 14% (compact, đủ chỗ 20 row)
Width: 18 cols, Height: 10 rows
```

Output sẽ trông như:
```
#  SQL_ID         USER              DB_TIME  SESS  EVENT                            SQL
------------------------------------------------------------------------------------------
1  5ppt2690pz46j  PT_HANHHTM3       6710s    17    library cache lock               INSERT INTO PT_HANHHTM3.INC_TY_LE_THU...
2  c081mvdg2r5cw  VH_DATNM          6580s    1     db file parallel read            --- TEST tối ưu code CIMB...
```


### Widget B: Top1 number widgets (4 cái)

```
Add widget → Type: Item value
Show: Value
Item: prod-dwh-02 → oracle.top20.aggregate.top1_db_time
Thresholds:
  - 0     → green  (4caf50)
  - 900   → yellow (ffaa00)
  - 3600  → red    (e57373)
Width: 6 cols, Height: 3 rows
```

Lặp tương tự cho:
- `top1_sql_id` (chỉ Show value, không threshold)
- `top1_username` (chỉ Show value)
- `top1_sessions` (threshold 0/5/10)

### Widget C: Trend graphs (3 cái)

```
Add widget → Type: Graph
Data set:
  - Host: prod-dwh-02
  - Items: oracle.top20.aggregate.top1_db_time
  - Color: #e57373
Time period: 1h
Width: 8 cols, Height: 5 rows
```

Lặp cho:
- `cursor_pin_wait` + `library_lock` (2 series cùng graph, màu cam + đỏ)
- `hard_parse_count` (1 series màu tím)

### Widget D: Active problems

```
Add widget → Type: Problems
Show: Recent problems
Host groups: Templates/Databases (hoặc filter theo tag)
Severity: Warning, Average, High, Disaster
Show lines: 25
Sort: Severity (desc)
Width: 6 cols, Height: 8 rows
```

Click-drag để move/resize widget. Save dashboard giữ layout.


## Cách 3: Grafana với Zabbix datasource

Grafana flexible hơn cho cross-host comparison + alerting đa kênh (Slack, PagerDuty, JIRA).

### Setup

```bash
# Trên Grafana host
grafana-cli plugins install alexanderzobnin-zabbix-app
systemctl restart grafana-server
```

### Add data source

```
Configuration → Data sources → Add → Zabbix
URL:           https://zabbix.f88.local/api_jsonrpc.php
Auth:          Skip TLS verify (nếu self-signed)
Zabbix API:
  Username:    grafana_readonly
  Password:    <pwd>
  Trends:      Enable
```

### Panel ý tưởng

| Panel | Type | Query |
|---|---|---|
| Top1 DB time | Stat | host=$host, item=`oracle.top20.aggregate.top1_db_time` |
| Top1 SQL_ID | Stat (text) | host=$host, item=`oracle.top20.aggregate.top1_sql_id` |
| DB time top 5 trend | Time series | items pattern `oracle.top20.rank.db_time[*]`, regex 1-5 |
| Top 20 table | Table | pattern `oracle.top20.rank.*[*]`, transform: pivot rows by rank |
| Cursor pin S vs Lib lock | Time series | 2 items overlay |
| Hard parse trend | Time series | `oracle.top20.aggregate.hard_parse_count` |

### Variable templating

```
Variable: $host
Type: Query
Query: groups=['Databases'], hostFilter='/.*DWH.*/'
```

User chọn host từ dropdown → panel auto refresh.

### Alert rule ví dụ

```
Alert rule: Top1 SQL chiếm hơn 10 session
Condition:  avg() OF query(A, 5m, now) IS ABOVE 10
For:        2m
Notification: Slack #dba-alerts, PagerDuty
```


## Customize threshold theo môi trường

Macros template có default cho prod. Nếu DWH thường xuyên busy, raise threshold để giảm noise:

| Host | WARN.SESSIONS | HIGH.SESSIONS | CRIT.DBTIME |
|---|---|---|---|
| prod-dwh-02 (default) | 5 | 10 | 3600 |
| dev/uat | 3 | 5 | 1800 |
| stg | 4 | 8 | 2700 |

Override ở: **Hosts → host_name → Macros → Add → `{$F88.TOP20.HIGH.SESSIONS}` = 15**.

## Khắc phục dashboard không hiển thị

| Vấn đề | Nguyên nhân | Xử lý |
|---|---|---|
| Script báo "Items missing" | Template chưa link host hoặc data chưa pull về | Configuration → Hosts → host → Templates → Link, đợi 2 phút |
| Widget "No data" | Item chưa có history | Latest data → Execute now, hoặc đợi 60s |
| Text table empty | Item `oracle.top20.text_table` chưa có | Re-import YAML version mới có thêm item này |
| API trả 401 | Token sai/expired | Tạo lại token trong User Settings |
| API trả 403 | User không có quyền dashboard | Grant role permission "Manage dashboards" |
| LLD chưa tạo prototypes | Discovery chưa chạy | Configuration → Discovery rules → Execute now |

## Best practice

- **Dùng macro template thay vì hardcode threshold trong widget** — đổi 1 chỗ áp dụng mọi nơi.
- **Đặt dashboard refresh = poll interval (60s)** — tránh request thừa.
- **Public dashboard cho team đọc, private cho ngữ cảnh debug riêng.**
- **Export dashboard JSON sau khi tweak xong làm backup**: `Dashboard → ⋮ → Export`.
- **Chia sẻ link dashboard vào Slack** khi alert fire để team xem cùng context.

## Mở rộng sau khi production stable

1. Thêm widget per-user breakdown (top 5 user theo DB time).
2. Tích hợp với JIRA — alert auto tạo ticket gán DBA.
3. Forecast — dùng `forecast()` function dự đoán DB time 1h tới.
4. So sánh ngày-trên-ngày qua AWR snapshot extract.
