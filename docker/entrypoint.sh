#!/bin/sh
# tad-module Docker entrypoint.
#
# 职责：
#   1. 首次启动生成默认配置（功耗/风扇默认关闭，按键映射/蜂鸣/LED 默认开启）。
#   2. 生成 HTTP Basic 认证凭据（后端在非回环监听时强制要求，fail-closed）。
#   3. 以 root 启动后端（上游 serve() 的硬性要求）。
#
# 环境变量：
#   TAD_APP_ROOT     应用根目录（默认 /app，测试可覆盖）
#   TAD_DATA_DIR     持久化目录（默认 /data）
#   TAD_HTTP_ADDR    监听地址（默认 127.0.0.1:8123，仅回环，需经反代对外）
#   TAD_USERNAME     Basic 认证用户名（默认 admin）
#   TAD_PASSWORD     Basic 认证密码（不设置则首次启动自动生成，写入凭据文件，不打印）
set -eu

# 数据目录可能继承较宽松的 umask；这里强制收紧，保证 config/凭据/日志
# 从创建那一刻起就是仅属主可读写，不留 0644 窗口。
umask 077

APP_ROOT="${TAD_APP_ROOT:-/app}"
DATA_DIR="${TAD_DATA_DIR:-/data}"
HTTP_ADDR="${TAD_HTTP_ADDR:-127.0.0.1:8123}"
CONFIG="${DATA_DIR}/config.json"
STATE="${DATA_DIR}/original-state.json"
AUTH="${DATA_DIR}/web-auth.json"
LOG="${DATA_DIR}/tad-module.log"

# 数据目录属主仅 root 可进入，避免继承宿主可遍历目录时被其它进程读到凭据。
mkdir -p "$DATA_DIR"
chmod 700 "$DATA_DIR"

if [ ! -f "$CONFIG" ]; then
  cp "$APP_ROOT/config.default.json" "$CONFIG"
  chmod 600 "$CONFIG"
  echo "tad-module: created default config at $CONFIG"
fi

if [ ! -f "$AUTH" ]; then
  USERNAME="${TAD_USERNAME:-admin}"
  PASSWORD="${TAD_PASSWORD:-}"
  if [ -z "$PASSWORD" ]; then
    PASSWORD="$(tr -dc A-Za-z0-9 </dev/urandom | head -c 24)"
    echo "tad-module: generated an initial HTTP Basic password (stored in $AUTH)"
    echo "tad-module: (to view it, run: docker exec <container> cat $AUTH)"
    echo "tad-module: (delete that file and restart to regenerate)"
  fi
  # 可靠 JSON 编码：先转义反斜杠，再转义双引号；控制字符（换行等）由 tr
  # 统一剔除，避免写出非法 JSON 或改变实际解析值。
  esc_username=$(printf '%s' "$USERNAME" | sed 's/\\/\\\\/g; s/"/\\"/g')
  esc_password=$(printf '%s' "$PASSWORD" | sed 's/\\/\\\\/g; s/"/\\"/g')
  esc_username=$(printf '%s' "$esc_username" | tr -d '\000-\037\177')
  esc_password=$(printf '%s' "$esc_password" | tr -d '\000-\037\177')
  printf '{"username":"%s","password":"%s"}\n' "$esc_username" "$esc_password" > "$AUTH"
  chmod 600 "$AUTH"
fi

exec "$APP_ROOT/tad-module" serve \
  --config "$CONFIG" \
  --state "$STATE" \
  --web-root "$APP_ROOT/ui/static" \
  --http "$HTTP_ADDR" \
  --auth-file "$AUTH" \
  --log "$LOG"
