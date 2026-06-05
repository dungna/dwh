# F88 Data Warehouse — Oracle DBA / DWH Workspace

Workspace dùng để phân tích, audit và vận hành Oracle Data Warehouse của F88. Mục đích chính là làm việc với AI agent (Claude/Kiro/Antigravity/Cursor) thông qua MCP Oracle để rà soát cấu hình, hiệu năng, bảo mật, ETL pipelines và ODI metadata.

## Bối cảnh nhanh

- **Database:** Oracle 12.1.0.2 EE, instance `orcldwh2` trên host `prod-dwh-02`, DB name `ORCLDWH1`.
- **Charset:** AL32UTF8 / AL16UTF16 (Unicode đầy đủ).
- **Mode:** ARCHIVELOG, non-CDB, PRIMARY, OPEN READ WRITE.
- **Schema chính:** `F88DWH` (DWH production), `DEVDWH` / `UATDWH` / `PRODDWH` / `STGDWH` (môi trường), `ODIDEV_*` / `ODIPROD_*` (Oracle Data Integrator), `DEBEZIUM` (CDC).
- **ETL:** Airflow đọc bảng `F88DWH.W_DAG_MONITOR` (251 dòng) để định nghĩa pipeline DWH ↔ SharePoint ↔ S3.
- **ODI Server:** `prod-odi-oem.f88.local` (chính), kết nối phụ từ `prod-data-job` (Airflow) và `prod-jump-cntt-01`.

## Cấu trúc thư mục (multi-tool)

```
.
├── README.md                                       <- file này (overview)
├── AGENTS.md                                       <- cross-tool rules (Antigravity v1.20.3+, Cursor, Claude Code)
├── GEMINI.md                                       <- Antigravity-specific overrides
├── .agent/
│   └── rules/
│       ├── memory.md                               <- knowledge base (Antigravity load qua .agent/rules/)
│       ├── security.md                             <- workflow audit user/privilege
│       └── oracle-tools.md                         <- MCP Oracle cheat sheet
└── .claude/
    ├── CLAUDE.md                                   <- hướng dẫn cho Claude Code/Kiro
    └── MEMORY.md                                   <- knowledge base (đồng bộ với .agent/rules/memory.md)
```

### Quy tắc load context theo từng tool

| Tool | File được auto-load | Ghi chú |
|---|---|---|
| **Antigravity** (v1.20.3+) | `AGENTS.md` + `GEMINI.md` + `.agent/rules/*.md` | GEMINI.md > AGENTS.md khi conflict |
| **Cursor** | `AGENTS.md` | + `.cursor/rules/` nếu cần override |
| **Claude Code** | `CLAUDE.md` (native) hoặc `AGENTS.md` (pending) | Hiện auto-load `CLAUDE.md` |
| **Kiro** (current IDE) | `.claude/CLAUDE.md`, `.claude/MEMORY.md` | Workspace context |

### Đồng bộ memory

`.claude/MEMORY.md` và `.agent/rules/memory.md` chứa **cùng nội dung**. Khi cập nhật một file, sync sang file còn lại để mọi tool đều thấy thông tin nhất quán.

## Các vấn đề đã xác định (cần theo dõi)

### 🔴 Bảo mật
- `KHIEMPS`, `PT_HIEUMX2`: locked nhưng còn DBA-equivalent privileges (GRANT ANY PRIVILEGE, BECOME USER, ...)
- `F88DWH`: có DBA-grade priv với `ADMIN OPTION = YES`
- 8 user cá nhân có `SELECT ANY TABLE`; `PT_TUANGA` còn cả `INSERT/UPDATE ANY TABLE`
- Profile DEFAULT: `PASSWORD_LIFE_TIME = UNLIMITED`, `FAILED_LOGIN_ATTEMPTS = UNLIMITED`
- Oracle 12.1.0.2 đã hết support (Premier 07/2022, Extended 07/2024)

### 🟠 Hiệu năng
- `cursor: pin S wait on X` rất cao (~4.85s/wait) → hard parsing do thiếu bind variable
- Buffer cache hit ratio 82% (thấp), PGA hit 78%
- Nhiều SQL_ID khác nhau cho cùng 1 logic ở user `DUONGHA`, `LUONGCT` (literal thay vì bind)

### 🟡 Vận hành
- Connection leak ở `prod-data-job`: 26 session idle 16+ ngày
- WebLogic ODI chưa restart 5 tháng
- ODI Dev environment: 5 tháng không deploy nhưng vẫn bị query thường xuyên

## Cách dùng workspace

1. Mở session mới với AI tool tại folder này.
2. File rule tương ứng sẽ được tự động load làm context.
3. Hỏi tiếp các câu liên quan tới Oracle DB, ETL, ODI, audit bảo mật.
4. Khi có phát hiện mới quan trọng, cập nhật vào `.agent/rules/memory.md` **và** `.claude/MEMORY.md`.

## MCP

Workspace dùng MCP server `oracle` để query trực tiếp Oracle DB (V$/DBA views, schema introspection, SQL tuning). Mọi câu lệnh phân tích đều dựa trên data thật từ instance `orcldwh2`.
