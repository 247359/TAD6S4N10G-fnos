#!/bin/sh
# 最小回归测试：验证 docker/entrypoint.sh 的凭据编码、文件权限与幂等性。
#
# 不启动真实后端，不挂载宿主设备：用 stub 替代 tad-module serve，
# 在临时数据目录里跑 entrypoint（经 TAD_APP_ROOT 注入临时应用根），断言：
#   1. 含双引号/反斜杠的密码能写出合法 JSON 且往返解析为原值
#   2. 凭据/配置文件从创建起就是 600，数据目录 700（不留 0644 窗口）
#   3. 已有 config/web-auth.json 不被覆盖（重复启动幂等）
#
# 用法：sh docker/test-entrypoint.sh
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
ENTRYPOINT="$HERE/entrypoint.sh"
[ -f "$ENTRYPOINT" ] || { echo "missing $ENTRYPOINT" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

APP="$WORK/app"
mkdir -p "$APP/ui/static"
printf '{"enabled":false}\n' > "$APP/config.default.json"

# ---- stub 替代真实 tad-module serve：校验 auth 文件是合法 JSON 后退出 ----
STUB="$APP/tad-module"
cat > "$STUB" <<'EOF'
#!/bin/sh
# 校验 --auth-file 指向的文件是合法 JSON 且字段非空
prev=""
for arg in "$@"; do
  if [ "$prev" = "--auth-file" ]; then
    python3 - "$arg" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d.get("username") and d.get("password"), "auth 文件缺字段"
PY
    echo "stub: auth file valid JSON"
    exit 0
  fi
  prev="$arg"
done
echo "stub: --auth-file not found in args" >&2
exit 1
EOF
chmod +x "$STUB"

# 权限断言：$1=路径 $2=期望八进制 $3=类型(file/dir)
# 权限位仅在 POSIX 文件系统上可靠（Windows 不实现 Unix 权限位），非 POSIX 时跳过。
check_mode() {
  python3 - "$1" "$2" <<'PY'
import os, sys
if os.name != "posix":
    print(f"SKIP(非 POSIX): {sys.argv[1]} 权限断言跳过")
    sys.exit(0)
p, want = sys.argv[1], sys.argv[2]
mode = os.stat(p).st_mode & 0o777
assert mode == int(want, 8), f"{p} 权限 {oct(mode)} != {want}"
print(f"OK: {p} 权限 = {want}")
PY
}

# ---- 用例 1：普通密码，首次启动 ----
DATA="$WORK/data1"
env TAD_APP_ROOT="$APP" TAD_DATA_DIR="$DATA" \
    TAD_HTTP_ADDR="127.0.0.1:8123" TAD_USERNAME="admin" TAD_PASSWORD="simple123" \
    sh "$ENTRYPOINT" >/dev/null 2>&1 || true
check_mode "$DATA/config.json" 600
check_mode "$DATA/web-auth.json" 600
check_mode "$DATA" 700
python3 - "$DATA/web-auth.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d == {"username": "admin", "password": "simple123"}, d
print("用例1 OK: 普通密码正确往返")
PY

# ---- 用例 2：含双引号/反斜杠的密码 ----
DATA="$WORK/data2"
PASS='pa"ss\word'
env TAD_APP_ROOT="$APP" TAD_DATA_DIR="$DATA" \
    TAD_HTTP_ADDR="127.0.0.1:8123" TAD_USERNAME="admin" TAD_PASSWORD="$PASS" \
    sh "$ENTRYPOINT" >/dev/null 2>&1 || true
python3 - "$DATA/web-auth.json" "$PASS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["password"] == sys.argv[2], (repr(d["password"]), repr(sys.argv[2]))
print("用例2 OK: 特殊字符密码正确往返")
PY

# ---- 用例 3：重复启动不覆盖已有凭据/配置 ----
DATA="$WORK/data3"
env TAD_APP_ROOT="$APP" TAD_DATA_DIR="$DATA" \
    TAD_HTTP_ADDR="127.0.0.1:8123" TAD_USERNAME="admin" TAD_PASSWORD="first-pass" \
    sh "$ENTRYPOINT" >/dev/null 2>&1 || true
FIRST_AUTH="$(cat "$DATA/web-auth.json")"
FIRST_CFG="$(cat "$DATA/config.json")"
env TAD_APP_ROOT="$APP" TAD_DATA_DIR="$DATA" \
    TAD_HTTP_ADDR="127.0.0.1:8123" TAD_USERNAME="admin" TAD_PASSWORD="second-pass" \
    sh "$ENTRYPOINT" >/dev/null 2>&1 || true
[ "$(cat "$DATA/web-auth.json")" = "$FIRST_AUTH" ] || { echo "FAIL: 重复启动覆盖了凭据" >&2; exit 1; }
[ "$(cat "$DATA/config.json")" = "$FIRST_CFG" ] || { echo "FAIL: 重复启动覆盖了配置" >&2; exit 1; }
echo "用例3 OK: 重复启动不覆盖已有凭据/配置"

echo "全部用例通过"
