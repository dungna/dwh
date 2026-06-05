#!/bin/bash
# =============================================================================
# F88 DWH - Smoke test cho Zabbix Oracle Top 20 monitoring stack
# =============================================================================
# Chạy script này TRƯỚC khi import template Zabbix để đảm bảo mọi thứ OK.
# Mỗi check fail in ra rõ ràng cause + suggested fix.
#
# Usage (trên Zabbix Agent host, Oracle Linux 8.10):
#   sudo bash smoke-test.sh
# =============================================================================
set -u

SCRIPT_DIR=/etc/zabbix/scripts/oracle
CRED_FILE=$SCRIPT_DIR/.netrc
PYTHON=/usr/bin/python3.11

PASS=0
FAIL=0

ok()   { echo -e "  \e[32m[OK]\e[0m $*"; ((PASS++)); }
fail() { echo -e "  \e[31m[FAIL]\e[0m $*"; ((FAIL++)); }
note() { echo -e "  \e[33m[NOTE]\e[0m $*"; }

step() { echo; echo -e "\e[1m== $* ==\e[0m"; }

step "1. Python 3.11"
if command -v $PYTHON > /dev/null; then
  ok "$PYTHON: $($PYTHON --version)"
else
  fail "Missing $PYTHON. Install: sudo dnf install -y python3.11"
fi

step "2. python-oracledb"
if $PYTHON -c "import oracledb; print('oracledb', oracledb.__version__)" 2>/dev/null; then
  ok "oracledb importable"
else
  fail "oracledb not installed. Run: sudo $PYTHON -m pip install oracledb"
fi

step "3. Script files"
for f in 01-master-query.sql 02-aggregate-metrics.sql run_query.py; do
  if [[ -r "$SCRIPT_DIR/$f" ]]; then
    ok "$SCRIPT_DIR/$f"
  else
    fail "$SCRIPT_DIR/$f missing or unreadable"
  fi
done

step "4. Credentials file"
if [[ -r "$CRED_FILE" ]]; then
  perms=$(stat -c %a "$CRED_FILE")
  owner=$(stat -c %U "$CRED_FILE")
  if [[ "$perms" == "600" ]]; then
    ok "$CRED_FILE perms 0600"
  else
    fail "$CRED_FILE perms $perms (must be 0600). Fix: sudo chmod 0600 $CRED_FILE"
  fi
  if [[ "$owner" == "zabbix" ]]; then
    ok "$CRED_FILE owner zabbix"
  else
    fail "$CRED_FILE owner $owner (must be zabbix). Fix: sudo chown zabbix:zabbix $CRED_FILE"
  fi
  for k in TNS USER PASS; do
    if grep -qE "^${k}=" "$CRED_FILE"; then
      ok "credential key $k present"
    else
      fail "credential key $k missing in $CRED_FILE"
    fi
  done
else
  fail "$CRED_FILE not found. Tạo file với TNS=, USER=, PASS="
fi

step "5. Network reachability tới DB"
if [[ -r "$CRED_FILE" ]]; then
  TNS=$(grep -E '^TNS=' "$CRED_FILE" | cut -d= -f2-)
  HOST=$(echo "$TNS" | sed -E 's@^//?@@; s@/.*@@; s@:.*@@')
  PORT=$(echo "$TNS" | sed -E 's@^//?@@; s@/.*@@; s@^[^:]+:?@@')
  PORT=${PORT:-1521}
  if timeout 3 bash -c "</dev/tcp/$HOST/$PORT" 2>/dev/null; then
    ok "TCP $HOST:$PORT reachable"
  else
    fail "Cannot connect to $HOST:$PORT (firewall? listener down?)"
  fi
fi

step "6. Run aggregate query as zabbix user"
if id zabbix > /dev/null 2>&1 && [[ -r "$SCRIPT_DIR/run_query.py" ]]; then
  OUT=$(sudo -u zabbix $PYTHON "$SCRIPT_DIR/run_query.py" "$SCRIPT_DIR/02-aggregate-metrics.sql" 2>&1)
  RC=$?
  if [[ $RC -eq 0 ]] && echo "$OUT" | grep -q '"top1_sql_id"'; then
    ok "aggregate query returns valid JSON"
    echo "    Output: ${OUT:0:200}..."
  else
    fail "aggregate query failed (rc=$RC): $OUT"
  fi
fi

step "7. Run raw query as zabbix user"
if id zabbix > /dev/null 2>&1 && [[ -r "$SCRIPT_DIR/run_query.py" ]]; then
  OUT=$(sudo -u zabbix $PYTHON "$SCRIPT_DIR/run_query.py" "$SCRIPT_DIR/01-master-query.sql" 2>&1)
  RC=$?
  ROW_COUNT=$(echo "$OUT" | $PYTHON -c "import json,sys; d=json.load(sys.stdin); print(len(d))" 2>/dev/null || echo 0)
  if [[ $RC -eq 0 ]] && [[ "$ROW_COUNT" -gt 0 ]]; then
    ok "raw query returns $ROW_COUNT rows (expected up to 20)"
  else
    fail "raw query failed (rc=$RC, rows=$ROW_COUNT): ${OUT:0:300}"
  fi
fi

step "8. Zabbix Agent UserParameter"
if command -v zabbix_agentd > /dev/null; then
  for key in oracle.top20.aggregate oracle.top20.raw oracle.top20.discovery; do
    OUT=$(zabbix_agentd -t "$key" 2>&1)
    if echo "$OUT" | grep -qE 'ZBX_NOTSUPPORTED|ZBX_ERROR'; then
      fail "$key returned error: $OUT"
    elif echo "$OUT" | grep -q '\['; then
      ok "$key returns JSON"
    else
      note "$key: $OUT"
    fi
  done
else
  note "zabbix_agentd CLI not found (have you installed zabbix-agent?)"
fi

echo
echo "============================================="
echo -e "  \e[32mPassed: $PASS\e[0m | \e[31mFailed: $FAIL\e[0m"
echo "============================================="

[[ $FAIL -eq 0 ]] || exit 1
