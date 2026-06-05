#!/usr/bin/env python3
# =============================================================================
# F88 DWH - Zabbix Oracle query runner (python-oracledb thin mode)
# =============================================================================
# Usage:
#   run_query.py <sql_file>
#
# Output:
#   JSON array (luôn array, kể cả khi 1 row) ra stdout. STDERR cho lỗi.
#   Exit 0 nếu query thành công (kể cả 0 row -> "[]").
#   Exit 1 nếu lỗi connection/SQL/timeout.
#
# Yêu cầu:
#   - Python 3.8+ (OL8.10 dnf install python3.11)
#   - pip install oracledb (~3MB, no Oracle Instant Client cần thiết)
#   - File credential: /etc/zabbix/scripts/oracle/.netrc (chmod 0600)
#       TNS=prod-dwh-02:1521/orcldwh1
#       USER=ZABBIX_MON
#       PASS=<your-password>
#
# Test:
#   python3.11 run_query.py 02-aggregate-metrics.sql
# =============================================================================
import json
import os
import re
import signal
import sys
from datetime import date, datetime
from decimal import Decimal

CRED_FILE = '/etc/zabbix/scripts/oracle/.netrc'
TIMEOUT_SECONDS = 15


def load_credentials(path: str) -> dict:
    """Load TNS/USER/PASS từ file KEY=VALUE."""
    if not os.path.isfile(path):
        die(f'missing credentials file: {path}')
    creds = {}
    with open(path, 'r', encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            if '=' not in line:
                continue
            k, v = line.split('=', 1)
            creds[k.strip()] = v.strip().strip('"').strip("'")
    for key in ('TNS', 'USER', 'PASS'):
        if key not in creds or not creds[key]:
            die(f'missing {key} in {path}')
    return creds


def die(msg: str, code: int = 1) -> None:
    print(f'ZBX_NOTSUPPORTED: {msg}', file=sys.stderr)
    sys.exit(code)


def serialize(value):
    """Convert Oracle-specific types to JSON-friendly primitives."""
    if value is None:
        return None
    if isinstance(value, Decimal):
        # Số nguyên giữ int, có phần thập phân giữ float
        if value == value.to_integral_value():
            return int(value)
        return float(value)
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    if isinstance(value, bytes):
        try:
            return value.decode('utf-8', errors='replace')
        except Exception:
            return value.hex()
    return value


def run_query(sql_text: str, creds: dict) -> list[dict]:
    import oracledb  # import sau khi argparse để hint cài rõ ràng nếu missing
    dsn = creds['TNS']
    # Thin mode: không cần Oracle Instant Client
    with oracledb.connect(
        user=creds['USER'],
        password=creds['PASS'],
        dsn=dsn,
    ) as conn:
        with conn.cursor() as cur:
            cur.execute(sql_text)
            cols = [d[0].lower() for d in cur.description]
            rows = cur.fetchall()
    return [
        {col: serialize(val) for col, val in zip(cols, row)}
        for row in rows
    ]


def strip_trailing_semicolon(sql: str) -> str:
    """python-oracledb không chấp nhận trailing ';' trong câu lệnh đơn."""
    return re.sub(r';\s*$', '', sql.strip(), flags=re.S)


def alarm_handler(signum, frame):
    die(f'query timeout after {TIMEOUT_SECONDS}s')


def main():
    if len(sys.argv) != 2:
        die('usage: run_query.py <sql_file>')
    sql_file = sys.argv[1]
    if not os.path.isfile(sql_file):
        die(f'cannot read SQL file: {sql_file}')

    try:
        signal.signal(signal.SIGALRM, alarm_handler)
        signal.alarm(TIMEOUT_SECONDS)
    except (AttributeError, ValueError):
        # Windows hoặc môi trường không hỗ trợ SIGALRM -> bỏ qua, dựa connect timeout
        pass

    creds = load_credentials(CRED_FILE)

    try:
        with open(sql_file, 'r', encoding='utf-8') as f:
            sql_text = strip_trailing_semicolon(f.read())
    except OSError as e:
        die(f'cannot open {sql_file}: {e}')

    try:
        result = run_query(sql_text, creds)
    except Exception as e:
        die(f'oracle error: {type(e).__name__}: {e}')
    else:
        # Luôn output array hợp lệ (kể cả khi 0 row)
        json.dump(result, sys.stdout, ensure_ascii=False, separators=(',', ':'))
        print()


if __name__ == '__main__':
    main()
