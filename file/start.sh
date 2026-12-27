#!/bin/bash

chmod +x restart.sh backup.sh restore.sh renew.sh
export TZ='Asia/Shanghai'

WORK_DIR=/app
CONFIG_FILE="/app/data/config.yaml"

# 新版面板（v2+）自定义主题目录：不再读取 /app/user-dist，
# 而是 <config 目录>/frontends/<id>/dist + metadata.json，并在
# config.yaml 中通过 user_template 选择。data 目录持久化且随备份保存，
# 主题可跨镜像升级保留。
THEME_ID="custom-theme"
FRONTENDS_DIR="/app/data/frontends"
THEME_DIR="$FRONTENDS_DIR/$THEME_ID"

# GitHub 加速前缀（如 https://ghfast.top ），仅用于 release 下载；
# 为空时直接从 github.com 下载
GH_PROXY="${NZ_GH_PROXY:-}"
GH_PROXY="${GH_PROXY%/}"

# 检测架构
case $(uname -m) in
    x86_64)  ARCH="amd64" ;;
    aarch64) ARCH="arm64" ;;
    s390x)   ARCH="s390x" ;;
    *)       echo "Unsupported architecture"; exit 1 ;;
esac

is_true() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        1|true|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

is_false() {
    case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
        ""|0|false|no|off) return 0 ;;
        *) return 1 ;;
    esac
}

has_any_tsdb_env() {
    [ -n "${NZ_TSDB_DATA_PATH+x}" ] || \
    [ -n "${NZ_TSDB_RETENTION_DAYS+x}" ] || \
    [ -n "${NZ_TSDB_MIN_FREE_DISK_SPACE_GB+x}" ] || \
    [ -n "${NZ_TSDB_MAX_MEMORY_MB+x}" ] || \
    [ -n "${NZ_TSDB_WRITE_BUFFER_SIZE+x}" ] || \
    [ -n "${NZ_TSDB_WRITE_BUFFER_FLUSH_INTERVAL+x}" ]
}

wait_for_config_file() {
    local retries=30
    while [ ! -f "$CONFIG_FILE" ] && [ "$retries" -gt 0 ]; do
        sleep 1
        retries=$((retries - 1))
    done
}

remove_yaml_block() {
    local block_name="$1"
    local tmp_file
    tmp_file=$(mktemp)

    # 删除顶层 YAML block，方便重新写入最新的 TSDB 配置。
    awk -v block_name="$block_name" '
        BEGIN { skipping = 0 }
        $0 ~ ("^" block_name ":") {
            skipping = 1
            next
        }
        skipping {
            if ($0 ~ /^[[:space:]]+/ || $0 ~ /^$/) {
                next
            }
            skipping = 0
        }
        { print }
    ' "$CONFIG_FILE" > "$tmp_file" && mv "$tmp_file" "$CONFIG_FILE"
}

change_config() {
    [ ! -f "$CONFIG_FILE" ] && return

    local force_auth_value="${Force_Auth:-false}"
    local tsdb_enable_set="${NZ_ENABLE_TSDB+x}"

    if grep -q "^force_auth:" "$CONFIG_FILE"; then
        sed -i "s/^force_auth:.*/force_auth: $force_auth_value/" "$CONFIG_FILE"
    else
        echo "force_auth: $force_auth_value" >> "$CONFIG_FILE"
    fi
    echo "force_auth 已设置为 $force_auth_value"

    if [ -n "$tsdb_enable_set" ] || has_any_tsdb_env; then
        if [ -n "$tsdb_enable_set" ] && is_false "$NZ_ENABLE_TSDB"; then
            remove_yaml_block "tsdb"
            echo "TSDB 已按环境变量关闭"
            return
        fi

        local tsdb_data_path="${NZ_TSDB_DATA_PATH:-/app/tsdb}"
        local tsdb_retention_days="${NZ_TSDB_RETENTION_DAYS:-7}"
        local tsdb_min_free_disk_space_gb="${NZ_TSDB_MIN_FREE_DISK_SPACE_GB:-0.3}"
        local tsdb_max_memory_mb="${NZ_TSDB_MAX_MEMORY_MB:-64}"
        local tsdb_write_buffer_size="${NZ_TSDB_WRITE_BUFFER_SIZE:-128}"
        local tsdb_write_buffer_flush_interval="${NZ_TSDB_WRITE_BUFFER_FLUSH_INTERVAL:-5}"

        remove_yaml_block "tsdb"
        mkdir -p "$tsdb_data_path"

        cat << EOF >> "$CONFIG_FILE"
tsdb:
  data_path: "$tsdb_data_path"
  retention_days: $tsdb_retention_days
  min_free_disk_space_gb: $tsdb_min_free_disk_space_gb
  max_memory_mb: $tsdb_max_memory_mb
  write_buffer_size: $tsdb_write_buffer_size
  write_buffer_flush_interval: $tsdb_write_buffer_flush_interval
EOF
        echo "TSDB 已启用，数据目录：$tsdb_data_path"
    else
        if grep -q "^tsdb:" "$CONFIG_FILE"; then
            echo "TSDB 保留现有配置"
        else
            echo "TSDB 未配置，保持不变"
        fi
    fi

    # 新版面板主题：已安装自定义主题时把 user_template 指向它
    if [ -f "$THEME_DIR/dist/index.html" ]; then
        if grep -q "^user_template:" "$CONFIG_FILE"; then
            sed -i "s/^user_template:.*/user_template: $THEME_ID/" "$CONFIG_FILE"
        else
            echo "user_template: $THEME_ID" >> "$CONFIG_FILE"
        fi
        echo "用户主题已设置为 $THEME_ID"
    fi
}

detect_theme_root() {
    local theme_tmp="$1"
    local index_file
    local first_dir

    index_file=$(find "$theme_tmp" -mindepth 1 -maxdepth 2 -type f -name 'index.html' | head -n 1)
    if [ -n "$index_file" ]; then
        dirname "$index_file"
        return
    fi

    first_dir=$(find "$theme_tmp" -mindepth 1 -maxdepth 1 -type d | head -n 1)
    if [ -n "$first_dir" ]; then
        printf '%s\n' "$first_dir"
        return
    fi

    printf '%s\n' "$theme_tmp"
}

write_theme_metadata() {
    local version="$1"

    # 新版面板启动时校验 metadata.json：path 必须等于目录名、custom=true
    jq -n --arg path "$THEME_ID" \
          --arg name "Custom Theme" \
          --arg repo "${NZ_EXTRA_USER_THEME:-legacy-user-dist}" \
          --arg ver "$version" \
          '{path: $path, name: $name, repository: $repo, version: $ver, custom: true}' \
        > "$THEME_DIR/metadata.json"
}

migrate_legacy_user_dist() {
    # 兼容旧版容器：把 /app/user-dist 迁移到新版面板的 frontends 目录
    [ -d "$WORK_DIR/user-dist" ] || return 0
    [ -f "$THEME_DIR/dist/index.html" ] && return 0

    mkdir -p "$THEME_DIR"
    rm -rf "$THEME_DIR/dist"
    cp -r "$WORK_DIR/user-dist" "$THEME_DIR/dist"
    write_theme_metadata "migrated"
    echo "已将旧版 user-dist 迁移到 $THEME_DIR/dist"
}

apply_extra_user_theme() {
    migrate_legacy_user_dist
    [ -z "$NZ_EXTRA_USER_THEME" ] && return 0

    local theme_url="$NZ_EXTRA_USER_THEME"
    local theme_zip="$WORK_DIR/extra-user-theme.zip"
    local theme_tmp="$WORK_DIR/.extra-user-theme"
    local staging="$FRONTENDS_DIR/.$THEME_ID.staging"
    local theme_root

    echo "Downloading extra user theme..."
    rm -rf "$theme_tmp" "$staging"
    mkdir -p "$theme_tmp"

    # 下载/解压失败时保留现有主题，不删除已安装内容
    if ! wget -q "$theme_url" -O "$theme_zip"; then
        echo "Warning: extra user theme download failed: $theme_url"
        rm -f "$theme_zip"
        rm -rf "$theme_tmp"
        return 0
    fi

    if ! unzip -qo "$theme_zip" -d "$theme_tmp"; then
        echo "Warning: extra user theme unzip failed"
        rm -f "$theme_zip"
        rm -rf "$theme_tmp"
        return 0
    fi

    theme_root=$(detect_theme_root "$theme_tmp")

    # 先写入临时目录（点开头，面板会忽略），完成后再整体替换，避免半成品
    if ! mkdir -p "$staging/dist" || ! cp -r "$theme_root"/. "$staging/dist/"; then
        echo "Warning: extra user theme copy failed"
        rm -f "$theme_zip"
        rm -rf "$theme_tmp" "$staging"
        return 0
    fi

    rm -rf "$THEME_DIR"
    mv "$staging" "$THEME_DIR"
    write_theme_metadata "$(TZ='Asia/Shanghai' date +'%Y-%m-%d')"
    echo "Extra user theme applied: $theme_url"

    rm -f "$theme_zip"
    rm -rf "$theme_tmp"
}

download_with_retry() {
    local url="$1" output="$2" attempts="${3:-3}" i

    for i in $(seq 1 "$attempts"); do
        if wget -q -T 30 -t 1 "$url" -O "$output" && [ -s "$output" ]; then
            return 0
        fi
        echo "Warning: 下载失败（第 $i/$attempts 次）：$url"
        [ "$i" -lt "$attempts" ] && sleep 5
    done
    rm -f "$output"
    return 1
}

try_download() {
    local url="$1" output="$2"

    # 配了加速前缀时先走前缀，失败再回退直连
    if [ -n "$GH_PROXY" ]; then
        download_with_retry "$GH_PROXY/$url" "$output" 2 && return 0
        echo "加速前缀下载失败，尝试直连 GitHub..."
    fi
    download_with_retry "$url" "$output" 3
}

download_agent_dashboard() {
    local dash_file="dashboard-linux-${ARCH}.zip"
    local agent_file="nezha-agent_linux_${ARCH}.zip"

    # 确定 dashboard 版本下载 URL
    if [ -z "$DASHBOARD_VERSION" ]; then
        local dash_url="https://github.com/nezhahq/nezha/releases/latest/download/$dash_file"
    else
        local dash_url="https://github.com/nezhahq/nezha/releases/download/$DASHBOARD_VERSION/$dash_file"
    fi
    local agent_url="https://github.com/nezhahq/agent/releases/latest/download/$agent_file"

    echo "Downloading dashboard..."
    try_download "$dash_url" "$dash_file" || { echo "Error downloading dashboard（可设置 NZ_GH_PROXY 加速，如 https://ghfast.top）"; exit 1; }
    unzip -qo "$dash_file" -d "$WORK_DIR" && rm -f "$dash_file"

    # 仅在同时设置了 IDU 与 NZ_DOMAIN 时下载 agent
    if [ -n "$IDU" ] && [ -n "$NZ_DOMAIN" ]; then
        echo "Downloading agent..."
        try_download "$agent_url" "$agent_file" || { echo "Error downloading agent（可设置 NZ_GH_PROXY 加速，如 https://ghfast.top）"; exit 1; }
        unzip -qo "$agent_file" -d "$WORK_DIR" && rm -f "$agent_file"
    else
        echo "未设置 IDU 或 NZ_DOMAIN，跳过 agent 安装"
    fi
    echo "下载完成"
}

setup_ssl() {
    # 未设置 NZ_DOMAIN 时使用占位 CN，避免 openssl 警告
    local ssl_cn="${NZ_DOMAIN:-nezha.local}"
    openssl genrsa -out "$WORK_DIR/nezha.key" 2048
    openssl req -new -key "$WORK_DIR/nezha.key" -out "$WORK_DIR/nezha.csr" -subj "/CN=$ssl_cn"
    openssl x509 -req -days 3650 -in "$WORK_DIR/nezha.csr" -signkey "$WORK_DIR/nezha.key" -out "$WORK_DIR/nezha.pem"
    chmod 600 "$WORK_DIR/nezha.key"
    chmod 644 "$WORK_DIR/nezha.pem"
}

create_nginx_config() {
    cat << 'EOF' > /etc/nginx/conf.d/default.conf
map $http_x_forwarded_for $xff_first_ip {
    default "";
    "~^(?P<first>[^,]+)" $first;
}

map $http_cf_connecting_ip $real_ip {
    default $xff_first_ip;
    "~.+"   $http_cf_connecting_ip;
}

map $real_ip $final_ip {
    default $remote_addr;
    "~.+"   $real_ip;
}

# 仅对 SPA 页面（index.html 兜底路径）剥离条件请求头，绕过旧版 304→200 bug；
# 静态资源（/assets/* 等）保留 If-None-Match，让新版面板的 ETag 缓存生效。
map $uri $pass_if_modified_since {
    default $http_if_modified_since;
    "~^(/|/dashboard(/.*)?|/server(/\d+)?)$" "";
}

map $uri $pass_if_none_match {
    default $http_if_none_match;
    "~^(/|/dashboard(/.*)?|/server(/\d+)?)$" "";
}

server {
    listen 80;
    http2 on;

    underscores_in_headers on;

    location ^~ /proto.NezhaService/ {
        grpc_set_header Host $host;
        grpc_set_header nz-realip $final_ip;
        grpc_set_header CF-Connecting-IP $final_ip;
        grpc_read_timeout 600s;
        grpc_send_timeout 600s;
        grpc_socket_keepalive on;
        client_max_body_size 10m;
        grpc_buffer_size 4m;
        grpc_pass grpc://dashboard;
    }

    # 所有 WebSocket 路由统一走这里（含新版面板新增的 /api/v1/ws/transfer）
    location ^~ /api/v1/ws/ {
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header nz-realip $final_ip;
        proxy_set_header CF-Connecting-IP $final_ip;
        proxy_set_header Origin https://$host;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_pass http://127.0.0.1:8008;
    }

    location / {
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host $host;
        proxy_set_header nz-realip $final_ip;
        proxy_set_header CF-Connecting-IP $final_ip;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_buffer_size 128k;
        proxy_buffers 4 256k;
        proxy_busy_buffers_size 256k;
        proxy_max_temp_file_size 0;
        proxy_pass http://127.0.0.1:8008;
        proxy_set_header If-Modified-Since $pass_if_modified_since;
        proxy_set_header If-None-Match $pass_if_none_match;
    }
}

upstream dashboard {
    server 127.0.0.1:8008;
    keepalive 512;
}
EOF

    # 443 端口配置（agent 通过 CF Tunnel 连接）
    cat << SSLEOF > /etc/nginx/conf.d/ssl.conf
server {
    listen 443 ssl;
    http2 on;

    ssl_certificate     $WORK_DIR/nezha.pem;
    ssl_certificate_key $WORK_DIR/nezha.key;
    ssl_session_timeout 1d;
    ssl_session_cache shared:SSL:10m;
    ssl_protocols TLSv1.2 TLSv1.3;

    underscores_in_headers on;

    set \$real_ip \$remote_addr;
    if (\$http_x_forwarded_for ~* "^([^,]+)") {
        set \$real_ip \$1;
    }
    if (\$http_x_real_ip) {
        set \$real_ip \$http_x_real_ip;
    }
    if (\$http_cf_connecting_ip) {
        set \$real_ip \$http_cf_connecting_ip;
    }

    location ^~ /proto.NezhaService/ {
        grpc_set_header Host \$host;
        grpc_set_header nz-realip \$real_ip;
        grpc_set_header CF-Connecting-IP \$real_ip;
        grpc_read_timeout 600s;
        grpc_send_timeout 600s;
        grpc_socket_keepalive on;
        client_max_body_size 10m;
        grpc_buffer_size 4m;
        grpc_pass grpc://dashboard;
    }

    # 所有 WebSocket 路由统一走这里（含新版面板新增的 /api/v1/ws/transfer）
    location ^~ /api/v1/ws/ {
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header nz-realip \$real_ip;
        proxy_set_header CF-Connecting-IP \$real_ip;
        proxy_set_header Origin https://\$host;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_pass http://127.0.0.1:8008;
    }

    location / {
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header Host \$host;
        proxy_set_header nz-realip \$real_ip;
        proxy_set_header CF-Connecting-IP \$real_ip;
        proxy_read_timeout 3600s;
        proxy_send_timeout 3600s;
        proxy_buffer_size 128k;
        proxy_buffers 4 256k;
        proxy_busy_buffers_size 256k;
        proxy_max_temp_file_size 0;
        proxy_pass http://127.0.0.1:8008;
        proxy_set_header If-Modified-Since \$pass_if_modified_since;
        proxy_set_header If-None-Match \$pass_if_none_match;
    }
}
SSLEOF
}

check_env_variables() {
    # 仅在启用自监控 agent（同时设置 IDU 与 NZ_DOMAIN）时才必须提供 agent 密钥；
    # 只跑 dashboard 时面板后台会自行管理 agent_secret_key，无需该变量
    if [ -n "$IDU" ] && [ -n "$NZ_DOMAIN" ] && [ -z "$NZ_agentsecretkey" ]; then
        echo "Error: 启用自监控 agent 时需要设置 NZ_agentsecretkey"
        exit 1
    fi
}

start_services() {
    nohup nginx >/dev/null 2>&1 &

    # 仅在设置了 ARGO_AUTH 时启动 cloudflared
    if [ -n "$ARGO_AUTH" ]; then
        local cf_bin="cloudflared-linux-${ARCH}"
        nohup ./$cf_bin tunnel --protocol http2 run --token "$ARGO_AUTH" >/dev/null 2>&1 &
    fi

    nohup ./dashboard-linux-${ARCH} >/dev/null 2>&1 &

    # 仅在同时设置了 IDU 与 NZ_DOMAIN 时启动 agent
    if [ -n "$IDU" ] && [ -n "$NZ_DOMAIN" ]; then
        cat << EOF > config.yml
client_secret: $NZ_agentsecretkey
debug: false
disable_auto_update: true
disable_command_execute: false
disable_force_update: true
disable_nat: false
disable_send_query: false
gpu: false
insecure_tls: false
ip_report_period: 1800
report_delay: 4
server: $NZ_DOMAIN:443
skip_connection_count: false
skip_procs_count: false
temperature: false
tls: true
use_gitee_to_upgrade: false
use_ipv6_country_code: false
uuid: $IDU
EOF
        nohup ./nezha-agent >/dev/null 2>&1 &
    fi
}

stop_services() {
    pkill -f "dashboard-linux-|cloudflared-linux-|nezha-agent|nginx" || true
}

main() {
    check_env_variables

    [ -f "restore.sh" ] && ./restore.sh

    setup_ssl
    create_nginx_config
    download_agent_dashboard
    apply_extra_user_theme

    # 仅在设置了 ARGO_AUTH 时下载 cloudflared
    if [ -n "$ARGO_AUTH" ]; then
        local cf_bin="cloudflared-linux-${ARCH}"
        [ ! -f "$cf_bin" ] && try_download "https://github.com/cloudflare/cloudflared/releases/latest/download/$cf_bin" "$cf_bin"
        chmod +x "$cf_bin"
    fi

    chmod +x "dashboard-linux-${ARCH}"
    [ -f "nezha-agent" ] && chmod +x nezha-agent

    start_services
    wait_for_config_file
    change_config
    # 重启 dashboard 使 config 生效
    pkill -f "dashboard-linux-${ARCH}" || true
    sleep 1
    nohup ./dashboard-linux-${ARCH} >/dev/null 2>&1 &
}

ensure_dashboard_running() {
    pgrep -f "dashboard-linux-${ARCH}" >/dev/null 2>&1 && return 0
    # 留一点缓冲，避免与 renew.sh 自身的 pkill → 重启 流程竞争
    sleep 3
    pgrep -f "dashboard-linux-${ARCH}" >/dev/null 2>&1 && return 0
    echo "检测到 dashboard 未运行，自动重启"
    nohup ./dashboard-linux-${ARCH} >/dev/null 2>&1 &
}

main

# 后台守护：新版面板内置的备份恢复、数据库压缩会主动退出（exit 3）
# 并期待外部守护进程重新拉起，这里负责兜底
(
    while true; do
        sleep 30
        ensure_dashboard_running
    done
) &

while true; do
    # 仅在配置了 GitHub 备份相关变量时执行备份逻辑
    if [ -n "$GITHUB_USERNAME" ] && [ -n "$REPO_NAME" ] && [ -n "$GITHUB_TOKEN" ] && [ -n "$ZIP_PASSWORD" ]; then
        current_date=$(date +"%Y-%m-%d")
        current_hour=$(date +"%H")

        readme_content=$(curl -s -H "Authorization: token $GITHUB_TOKEN" -H "Accept: application/vnd.github.v3.raw" \
            "https://api.github.com/repos/$GITHUB_USERNAME/$REPO_NAME/contents/README.md" 2>/dev/null)

        file_date=$(echo "$readme_content" | sed -n 's/^data-\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}\)-.*\.zip$/\1/p')

        if { [ "$file_date" != "$current_date" ] && [ "$current_hour" -eq 4 ]; } || [ "$readme_content" = "backup" ]; then
            [ -f "backup.sh" ] && ./backup.sh
            [ -z "$DASHBOARD_VERSION" ] && [ -f "renew.sh" ] && ./renew.sh
        fi
    else
        # 没有备份配置时仍检查更新
        [ -z "$DASHBOARD_VERSION" ] && [ -f "renew.sh" ] && ./renew.sh
    fi

    sleep 3600
done
