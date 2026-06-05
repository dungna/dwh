# security.md — Quy tắc audit & thay đổi bảo mật

Rule supplement: workflow audit user/privilege và quy tắc khi đề xuất script revoke/grant.

## Phân loại quyền nguy hiểm (Oracle)

### CRITICAL (revoke ngay khỏi user thường)
- `GRANT ANY PRIVILEGE` — tự nâng quyền lên SYSDBA
- `GRANT ANY ROLE` — gán DBA cho ai cũng được
- `BECOME USER` — giả mạo user khác qua datapump/import
- `ALTER USER` — đổi password user khác
- `DROP USER` — xoá user khác
- `ALTER SYSTEM` — đổi init params runtime
- `EXECUTE ANY PROCEDURE` — bypass policy

### HIGH
- `SELECT ANY TABLE` — đọc data mọi schema (kể cả PII)
- `INSERT/UPDATE/DELETE ANY TABLE` — sửa data mọi schema
- `CREATE ANY PROCEDURE/TRIGGER` — backdoor PL/SQL
- `SELECT ANY DICTIONARY` — đọc password hash trong `SYS.USER$`
- `UNLIMITED TABLESPACE` (cho user không cần tạo object lớn)
- Role `IMP_FULL_DATABASE` / `EXP_FULL_DATABASE` / `DATAPUMP_*_FULL_DATABASE`

### MEDIUM
- `CREATE ANY VIEW`, `CREATE ANY SEQUENCE`, `CREATE ANY SYNONYM`
- `DEBUG ANY PROCEDURE` (đọc bind value runtime)
- `ANALYZE ANY` (làm gãy stats)

## Workflow audit user

### Bước 1: snapshot tổng
```sql
SELECT username, account_status, profile, created,
       last_login, password_versions, expiry_date
FROM dba_users
ORDER BY username;
```

### Bước 2: liệt kê quyền nguy hiểm
```sql
SELECT grantee, privilege, admin_option
FROM dba_sys_privs
WHERE privilege IN (
  'SELECT ANY TABLE','INSERT ANY TABLE','UPDATE ANY TABLE','DELETE ANY TABLE',
  'GRANT ANY PRIVILEGE','GRANT ANY ROLE','BECOME USER','ALTER SYSTEM',
  'ALTER USER','DROP USER','EXECUTE ANY PROCEDURE','SELECT ANY DICTIONARY',
  'CREATE ANY PROCEDURE','CREATE ANY TRIGGER'
)
AND grantee NOT IN ('SYS','SYSTEM','DBA','IMP_FULL_DATABASE','EXP_FULL_DATABASE',
                    'DATAPUMP_EXP_FULL_DATABASE','DATAPUMP_IMP_FULL_DATABASE',
                    'AQ_ADMINISTRATOR_ROLE')
ORDER BY grantee, privilege;
```

### Bước 3: orphan accounts
```sql
SELECT username, account_status, created, last_login,
       ROUND(SYSDATE - last_login) AS days_since_login
FROM dba_users
WHERE account_status = 'OPEN'
  AND (last_login IS NULL OR last_login < SYSDATE - 90)
ORDER BY last_login NULLS FIRST;
```

### Bước 4: đối chiếu memory.md §4
- Nếu finding đã có ở memory.md → cập nhật ngày + status, không liệt kê lại.
- Nếu finding mới → thêm vào memory.md với mức độ tương ứng.

## Quy tắc khi đề xuất script thay đổi

### ❌ TUYỆT ĐỐI KHÔNG tự thực thi
- `REVOKE ... FROM ...`
- `ALTER USER ... ACCOUNT LOCK/UNLOCK`
- `ALTER USER ... IDENTIFIED BY ...`
- `DROP USER ...`
- `GRANT ... TO ...`
- `KILL SESSION`
- `ALTER SYSTEM` (kể cả `SET ... DEFERRED`)

### ✅ Thay vào đó: tạo SQL script structure

```sql
-- ==============================================================
-- F88 DWH — <Tên thay đổi>
-- Author: <user request>
-- Date: <ngày>
-- Description: <giải thích why>
-- ==============================================================

-- 0. PRECHECK — verify state trước khi đổi
SELECT username, account_status FROM dba_users WHERE username = 'KHIEMPS';
SELECT * FROM dba_sys_privs WHERE grantee = 'KHIEMPS';

-- 1. BACKUP current state (lưu SQL hoàn nguyên)
SELECT 'GRANT ' || privilege || ' TO KHIEMPS' || 
       CASE WHEN admin_option = 'YES' THEN ' WITH ADMIN OPTION' ELSE '' END || ';' AS rollback_sql
FROM dba_sys_privs WHERE grantee = 'KHIEMPS';
-- ⇒ COPY output vào file rollback_<date>_KHIEMPS.sql

-- 2. APPLY change
REVOKE GRANT ANY PRIVILEGE FROM KHIEMPS;
REVOKE BECOME USER FROM KHIEMPS;
-- ...

-- 3. VERIFY
SELECT * FROM dba_sys_privs WHERE grantee = 'KHIEMPS';
-- expected: chỉ còn CREATE SESSION

-- 4. ROLLBACK plan (nếu cần undo):
-- @rollback_<date>_KHIEMPS.sql
```

### Yêu cầu tối thiểu trước khi đưa script cho user
1. **Precheck:** SQL kiểm tra state hiện tại.
2. **Backup:** SQL sinh statement hoàn nguyên (lưu output).
3. **Apply:** câu lệnh thay đổi thực sự.
4. **Verify:** SQL xác minh thay đổi đã apply đúng.
5. **Rollback:** rõ ràng cách undo.

## Compliance checklist

| Item | Trạng thái mong muốn |
|---|---|
| `PASSWORD_LIFE_TIME` | ≤ 90 days (user thực) |
| `FAILED_LOGIN_ATTEMPTS` | ≤ 5 |
| `PASSWORD_LOCK_TIME` | ≥ 1 day |
| `PASSWORD_REUSE_MAX` | ≥ 5 |
| `PASSWORD_VERIFY_FUNCTION` | `ora12c_strong_verify_function` hoặc strict hơn |
| `SQLNET.ALLOWED_LOGON_VERSION_SERVER` | 12 |
| Hash 10G/11G còn tồn tại | NO |
| Sample schemas (HR/OE/PM/IX/SH/BI/SCOTT) | DROP |
| Unified Audit cho F88DWH | ENABLED |
| `SELECT ANY TABLE` ở user cá nhân | NONE |
| Service account dùng default password | NONE |

## Profile template đề xuất

```sql
-- F88 standard profile cho user thực (không service account)
CREATE PROFILE F88_USER_PROFILE LIMIT
  PASSWORD_LIFE_TIME 90
  PASSWORD_GRACE_TIME 7
  PASSWORD_REUSE_MAX 5
  PASSWORD_REUSE_TIME 365
  FAILED_LOGIN_ATTEMPTS 5
  PASSWORD_LOCK_TIME 1
  PASSWORD_VERIFY_FUNCTION ora12c_strong_verify_function
  IDLE_TIME 60                          -- kill session idle > 60 phút
  CONNECT_TIME UNLIMITED;

-- Service account profile (relaxed)
CREATE PROFILE F88_SERVICE_PROFILE LIMIT
  PASSWORD_LIFE_TIME UNLIMITED          -- service account managed bằng vault
  FAILED_LOGIN_ATTEMPTS 10
  PASSWORD_LOCK_TIME 1
  IDLE_TIME UNLIMITED;
```

## Khi user yêu cầu DROP user

Trước khi script DROP, luôn:
1. Confirm last_login (>180 ngày).
2. Kiểm tra user có sở hữu object không: `SELECT object_type, COUNT(*) FROM dba_objects WHERE owner = :u GROUP BY object_type;`
3. Nếu có object → cảnh báo user phải DROP CASCADE hoặc transfer ownership.
4. Backup grants: `SELECT 'GRANT ' || privilege || ' TO ' || grantee FROM dba_sys_privs WHERE grantee = :u;`
5. Backup roles: `SELECT 'GRANT ' || granted_role || ' TO ' || grantee FROM dba_role_privs WHERE grantee = :u;`
6. `DROP USER :u CASCADE;` chỉ sau khi user xác nhận từng bước.
