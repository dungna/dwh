#!/usr/bin/env python3
# =============================================================================
# F88 DWH - Tạo Zabbix dashboard "Oracle Top 20 Queries" qua API
# =============================================================================
# Tại sao dùng API thay vì YAML import:
#   - Dashboard YAML schema kén version, hay đổi giữa Zabbix 6.0 / 6.4 / 7.0
#   - API trả về error rõ ràng từng widget, dễ debug
#   - Build idempotent: chạy lại update dashboard cũ thay vì duplicate
#
# Yêu cầu:
#   pip install requests
#   Zabbix user/token có quyền: read host items + write dashboard
#
# Usage:
#   export ZBX_URL='https://zabbix.f88.local'
#   export ZBX_TOKEN='<api_token>'   # User Settings -> API tokens
#   export ZBX_HOST='prod-dwh-02'    # Tên host đã link template
#   python3 create_dashboard.py
#
# Hoặc dùng user/password thay vì token:
#   export ZBX_USER='Admin'
#   export ZBX_PASS='zabbix'
# =============================================================================
import json
import os
import sys
import requests

ZBX_URL   = os.environ.get('ZBX_URL', 'https://nms.f88.co/zabbix').rstrip('/')
ZBX_TOKEN = os.environ.get('ZBX_TOKEN', 'a09e258011d058c856156f2c0f28db4122b260a55faecda86bad534da1d51225')
ZBX_USER  = os.environ.get('ZBX_USER', 'dungna')
ZBX_PASS  = os.environ.get('ZBX_PASS', 'gdJH9Cv4w6hWTGVQoajU')
ZBX_HOST  = os.environ.get('ZBX_HOST', 'prod-dwh-02')

DASHBOARD_NAME = 'F88 DWH - Oracle Top 20 Queries'

API = f'{ZBX_URL}/api_jsonrpc.php'
session = requests.Session()
session.headers.update({'Content-Type': 'application/json-rpc'})


def call(method: str, params=None, auth=None) -> dict:
    payload = {
        'jsonrpc': '2.0',
        'method': method,
        'params': params or {},
        'id': 1,
    }
    if auth:
        payload['auth'] = auth
    r = session.post(API, data=json.dumps(payload), timeout=30, verify=False)
    r.raise_for_status()
    data = r.json()
    if 'error' in data:
        raise RuntimeError(f'{method} failed: {data["error"]}')
    return data['result']


def login() -> str:
    if ZBX_TOKEN:
        return ZBX_TOKEN
    if not ZBX_USER or not ZBX_PASS:
        sys.exit('Set ZBX_TOKEN or ZBX_USER+ZBX_PASS')
    return call('user.login', {'user': ZBX_USER, 'password': ZBX_PASS})


def get_item_ids(auth: str, host: str) -> dict:
    """Map item key -> itemid cho host."""
    items = call('item.get', {
        'output': ['itemid', 'key_'],
        'host': host,
    }, auth)
    return {it['key_']: it['itemid'] for it in items}


def find_dashboard(auth: str, name: str):
    res = call('dashboard.get', {
        'output': ['dashboardid', 'name'],
        'filter': {'name': name},
    }, auth)
    return res[0] if res else None


def widget(type_: str, name: str, x: int, y: int, w: int, h: int, fields: list) -> dict:
    return {
        'type': type_,
        'name': name,
        'x': x,
        'y': y,
        'width': w,
        'height': h,
        'view_mode': 0,
        'fields': fields,
    }


def field(type_int: int, name: str, value) -> dict:
    """Field type: 0=int, 1=str, 3=host, 4=item, 12=item prototype, etc."""
    return {'type': type_int, 'name': name, 'value': value}


# Field type constants (Zabbix 6.0)
F_INTEGER = 0
F_STRING = 1
F_HOST = 3
F_ITEM = 4
F_GRAPH = 5
F_MAP = 6
F_SERVICE = 7
F_SLA = 8
F_USER = 9
F_ACTION = 10
F_MEDIA_TYPE = 11
F_ITEM_PROTOTYPE = 12
F_GRAPH_PROTOTYPE = 13


def build_widgets(items: dict) -> list:
    """Build danh sách widget cho dashboard. Không cố ép layout vuông vắn -
    Zabbix grid 24 cols, mỗi widget min height 2.
    """
    def itemid(key: str) -> str:
        if key not in items:
            sys.exit(f'Item key {key!r} chưa tồn tại trên host {ZBX_HOST}. '
                     f'Đảm bảo template đã link và dữ liệu pull về thành công.')
        return items[key]

    widgets = []

    # Hàng 1: 4 number widgets (y=0, h=3)
    widgets.append(widget(
        'item', 'Top1 SQL_ID', 0, 0, 6, 3,
        [field(F_ITEM, 'itemid', itemid('oracle.top20.aggregate.top1_sql_id'))]
    ))
    widgets.append(widget(
        'item', 'Top1 username', 6, 0, 6, 3,
        [field(F_ITEM, 'itemid', itemid('oracle.top20.aggregate.top1_username'))]
    ))
    widgets.append(widget(
        'item', 'Top1 DB time (s/1h)', 12, 0, 6, 3,
        [field(F_ITEM, 'itemid', itemid('oracle.top20.aggregate.top1_db_time'))]
    ))
    widgets.append(widget(
        'item', 'Top1 distinct sessions', 18, 0, 6, 3,
        [field(F_ITEM, 'itemid', itemid('oracle.top20.aggregate.top1_sessions'))]
    ))

    # Hàng 2: 3 SVG graphs (y=3, h=5)
    widgets.append(widget(
        'svggraph', 'Top1 DB time trend', 0, 3, 8, 5,
        [
            field(F_STRING, 'ds.0.color', 'E57373'),
            field(F_INTEGER, 'ds.0.dataset_type', 0),  # 0 = single item
            field(F_INTEGER, 'ds.0.aggregate_function', 1),  # MIN
            field(F_ITEM, 'ds.0.itemids.0', itemid('oracle.top20.aggregate.top1_db_time')),
            field(F_INTEGER, 'graph_time', 0),
            field(F_INTEGER, 'time_period.data_source', 0),
            field(F_INTEGER, 'time_period.from', 0),
            field(F_INTEGER, 'time_period.to', 0),
        ]
    ))
    widgets.append(widget(
        'svggraph', 'cursor: pin S + library lock', 8, 3, 8, 5,
        [
            field(F_STRING, 'ds.0.color', 'FF9800'),
            field(F_INTEGER, 'ds.0.dataset_type', 0),
            field(F_ITEM, 'ds.0.itemids.0', itemid('oracle.top20.aggregate.cursor_pin_wait')),
            field(F_STRING, 'ds.1.color', 'F44336'),
            field(F_INTEGER, 'ds.1.dataset_type', 0),
            field(F_ITEM, 'ds.1.itemids.0', itemid('oracle.top20.aggregate.library_lock')),
        ]
    ))
    widgets.append(widget(
        'svggraph', 'Hard parse signatures', 16, 3, 8, 5,
        [
            field(F_STRING, 'ds.0.color', '9C27B0'),
            field(F_INTEGER, 'ds.0.dataset_type', 0),
            field(F_ITEM, 'ds.0.itemids.0', itemid('oracle.top20.aggregate.hard_parse_count')),
        ]
    ))

    # Hàng 3: text table + problems (y=8, h=8)
    widgets.append(widget(
        'item', 'Top 20 queries (1h)', 0, 8, 18, 8,
        [
            field(F_ITEM, 'itemid', itemid('oracle.top20.text_table')),
            field(F_INTEGER, 'show.0', 2),  # 2 = value
            field(F_INTEGER, 'value.size', 14),  # font size 14% (compact for table)
        ]
    ))
    widgets.append(widget(
        'problems', 'Active alerts', 18, 8, 6, 8,
        [
            field(F_INTEGER, 'show', 3),  # 3 = recent problems
            field(F_INTEGER, 'show_lines', 25),
            field(F_INTEGER, 'sort_triggers', 16),  # 16 = severity desc
        ]
    ))

    return widgets


def main():
    if not ZBX_URL:
        sys.exit('Set ZBX_URL')
    print(f'Login to {ZBX_URL} ...')
    auth = login()

    print(f'Fetching items for host {ZBX_HOST} ...')
    items = get_item_ids(auth, ZBX_HOST)
    if not items:
        sys.exit(f'Host {ZBX_HOST} không có item nào (host name sai? template chưa link?)')
    print(f'  found {len(items)} items')

    required = [
        'oracle.top20.aggregate.top1_sql_id',
        'oracle.top20.aggregate.top1_username',
        'oracle.top20.aggregate.top1_db_time',
        'oracle.top20.aggregate.top1_sessions',
        'oracle.top20.aggregate.cursor_pin_wait',
        'oracle.top20.aggregate.library_lock',
        'oracle.top20.aggregate.hard_parse_count',
        'oracle.top20.text_table',
    ]
    missing = [k for k in required if k not in items]
    if missing:
        sys.exit(f'Items missing: {missing}\nLink template "F88 DWH Oracle Top 20 Queries" lên host trước khi chạy script này.')

    widgets = build_widgets(items)

    page = {
        'name': 'Overview',
        'display_period': 60,
        'widgets': widgets,
    }

    existing = find_dashboard(auth, DASHBOARD_NAME)
    if existing:
        print(f'Updating dashboard {DASHBOARD_NAME} (id={existing["dashboardid"]}) ...')
        result = call('dashboard.update', {
            'dashboardid': existing['dashboardid'],
            'name': DASHBOARD_NAME,
            'pages': [page],
        }, auth)
    else:
        print(f'Creating dashboard {DASHBOARD_NAME} ...')
        # Phải có ít nhất 1 user khi tạo private dashboard, hoặc public
        result = call('dashboard.create', {
            'name': DASHBOARD_NAME,
            'private': 0,  # 0 = public, mọi user xem được
            'display_period': 60,
            'pages': [page],
        }, auth)

    dashboard_id = result.get('dashboardids', [None])[0] if isinstance(result, dict) else None
    print(f'Done. Dashboard ID: {dashboard_id or existing["dashboardid"]}')
    print(f'View: {ZBX_URL}/zabbix.php?action=dashboard.view&dashboardid={dashboard_id or existing["dashboardid"]}')


if __name__ == '__main__':
    # Tắt warning self-signed cert (nếu có)
    requests.packages.urllib3.disable_warnings()
    try:
        main()
    except Exception as e:
        sys.exit(f'ERROR: {type(e).__name__}: {e}')
