## Nezha v1 面板（容器版）

中文 | [English](README_EN.md)

V1 版哪吒面板容器，集成了以下能力：

- Cloudflare Tunnel（token 模式，可选）
- 自监控 agent（可选）
- 自定义用户主题（可选）
- TSDB 历史指标（可选）
- GitHub 自动备份 / 启动恢复（可选）
- 固定版本或自动更新

交流群：https://t.me/IonMagic

> 未使用 `OAuth 2.0` 登录（避免授权流程），因此首次部署后请务必进入面板修改默认密码。

## 镜像

`kwxos/newzhav1:latest`

## 快速开始

建议始终挂载 `/app/data` 做持久化。
开启TSDB时，可将`/app/tsdb`做持久化

### 最小可跑示例

下面这个示例只启动 dashboard，不启用 Tunnel、不启用 TSDB、不启用备份。不启用自监控 agent 时无需 `NZ_agentsecretkey`。

```bash
docker run -d \
  --name nezha-v1 \
  --restart unless-stopped \
  -p 8080:80 \
  -v $(pwd)/data:/app/data \
  -e Force_Auth='false' \
  kwxos/newzhav1:latest
```

启动后直接通过宿主机端口访问面板，例如 `http://你的IP:8080`。

### 常用完整示例

下面这个示例启用 Tunnel 和自监控 agent（备份优先使用面板内置的官方备份，无需额外变量）：

```bash
docker run -d \
  --name nezha-v1 \
  --restart unless-stopped \
  -p 8080:80 \
  -v $(pwd)/data:/app/data \
  -e ARGO_AUTH='YOUR_CF_TUNNEL_TOKEN' \
  -e NZ_DOMAIN='nezha.example.com' \
  -e NZ_agentsecretkey='YOUR_AGENT_SECRET_KEY' \
  -e IDU='YOUR_AGENT_UUID' \
  kwxos/newzhav1:latest
```

### docker-compose

```yaml
services:
  nezha-v1:
    image: kwxos/newzhav1:latest
    container_name: nezha-v1
    restart: unless-stopped
    ports:
      - "8080:80"
    volumes:
      - ./data:/app/data
    environment:
      # 设为true后，访客不可见
      # Force_Auth: "false"

      # 可选：Cloudflare Tunnel + 自监控 agent（启用 agent 时必须同时设置 NZ_agentsecretkey）
      # ARGO_AUTH: "YOUR_CF_TUNNEL_TOKEN"
      # NZ_DOMAIN: "nezha.example.com"
      # IDU: "YOUR_AGENT_UUID"
      # NZ_agentsecretkey: "YOUR_AGENT_SECRET_KEY"

      # 可选：固定 dashboard 版本
      # DASHBOARD_VERSION: "v2.14.0"

      # 可选：自定义用户主题
      # NZ_EXTRA_USER_THEME: "https://github.com/fl0w1nd/Lotus/releases/latest/download/dist.zip"

      # 可选：启用 TSDB
      # NZ_ENABLE_TSDB: "true"
      # NZ_TSDB_DATA_PATH: "/app/data/tsdb"
      # NZ_TSDB_RETENTION_DAYS: "7"

      # 可选：GitHub 备份（备用方案，优先使用面板内置的官方备份）
      # GITHUB_USERNAME: "YOUR_GH_USER"
      # REPO_NAME: "YOUR_BACKUP_REPO"
      # GITHUB_TOKEN: "YOUR_GH_TOKEN"
      # ZIP_PASSWORD: "YOUR_ZIP_PASSWORD"
```

> 备份策略：**优先使用新版面板内置的官方备份**（后台 `设置 → Backup`，加密备份到 S3 兼容存储，支持面板内一键恢复）；GitHub 备份作为备用方案，适合没有 S3 存储或希望容器启动时自动恢复的场景。

## 环境变量说明

环境变量名大小写敏感，请按原样填写。

### 核心变量

| 变量 | 是否必填 | 用途 | 备注 |
| --- | --- | --- | --- |
| `NZ_agentsecretkey` | 启用自监控 agent 时必填 | 自监控 agent 的密钥 | 需与面板后台设置的 `agent_secret_key` 一致；不启用 agent 时无需设置 |
| `Force_Auth` | 可选 | 是否允许访客可见 | `true`=访客可见；`false`=需要登录，默认 `false` |
| `DASHBOARD_VERSION` | 可选 | 固定面板版本 | 例如 `v2.14.0`；设置后跳过自动更新 |
| `NZ_GH_PROXY` | 可选 | GitHub release 下载加速前缀 | 例如 `https://ghfast.top`；仅用于 dashboard / agent / cloudflared 的 release 下载，为空时直连 github.com |

### 访问与自监控

| 变量 | 是否必填 | 用途 | 备注 |
| --- | --- | --- | --- |
| `ARGO_AUTH` | 可选 | Cloudflare Tunnel Token | 不填则不启动 cloudflared，面板仅通过容器端口访问 |
| `NZ_DOMAIN` | 可选 | 面板访问域名 / agent 上报域名 | 与 `IDU` 任一未填则不安装 agent |
| `IDU` | 可选 | 当前面板所在探针的 UUID | 写入 agent 配置中的 `uuid`；与 `NZ_DOMAIN` 任一未填则不安装 agent |

### 自定义主题

| 变量 | 是否必填 | 用途 | 备注 |
| --- | --- | --- | --- |
| `NZ_EXTRA_USER_THEME` | 可选 | 自定义用户主题 zip 链接 | 填写后覆盖 `/app/user-dist`；不填则保留现有 `user-dist` |

### TSDB

| 变量 | 是否必填 | 用途 | 备注 |
| --- | --- | --- | --- |
| `NZ_ENABLE_TSDB` | 可选 | 是否启用 TSDB 历史指标 | `true`=写入并启用；`false`=移除 TSDB 配置；不设置=保留原配置 |
| `NZ_TSDB_DATA_PATH` | 可选 | TSDB 数据目录 | 默认 `/app/tsdb` |
| `NZ_TSDB_RETENTION_DAYS` | 可选 | 历史数据保留天数 | 默认 `7` |
| `NZ_TSDB_MIN_FREE_DISK_SPACE_GB` | 可选 | 最小剩余磁盘空间 | 默认 `0.3` |
| `NZ_TSDB_MAX_MEMORY_MB` | 可选 | TSDB 最大内存使用量 | 默认 `64` |
| `NZ_TSDB_WRITE_BUFFER_SIZE` | 可选 | 写入缓冲区大小 | 默认 `128` |
| `NZ_TSDB_WRITE_BUFFER_FLUSH_INTERVAL` | 可选 | 写缓冲刷新间隔（秒） | 默认 `5` |

### GitHub 备份与恢复

| 变量 | 是否必填 | 用途 | 备注 |
| --- | --- | --- | --- |
| `GITHUB_USERNAME` | 备份必填 | 备份用 GitHub 用户名 | 四个备份变量全部填写才启用 |
| `REPO_NAME` | 备份必填 | 备份仓库名 | 仓库根目录保存 `data-*.zip` |
| `GITHUB_TOKEN` | 备份必填 | 备份用 GitHub Token | 建议最小权限 + 专用仓库 |
| `ZIP_PASSWORD` | 备份必填 | 备份 zip 密码 | 备份与恢复都需要该密码 |

## 可选功能

### 自定义主题

新版面板（v2+）使用「前端管理」机制加载主题：主题安装到 `data/frontends/<id>/dist` 并附带 `metadata.json`，面板启动时通过 `config.yaml` 的 `user_template` 选择。本镜像已适配该机制。

通过 `NZ_EXTRA_USER_THEME` 传入 zip 下载地址后，容器会在启动时自动：

1. 下载主题包
2. 解压到临时目录
3. 自动识别主题根目录
4. 安装到 `/app/data/frontends/custom-theme/dist` 并生成 `metadata.json`
5. 在 `config.yaml` 中设置 `user_template: custom-theme`

示例：

```bash
docker run -d \
  --name nezha-v1 \
  --restart unless-stopped \
  -p 8080:80 \
  -v $(pwd)/data:/app/data \
  -e NZ_EXTRA_USER_THEME='https://github.com/fl0w1nd/Lotus/releases/latest/download/dist.zip' \
  kwxos/newzhav1:latest
```

说明：

- 不需要手工执行 `unzip` 和 `cp`
- 支持 zip 根目录直接是前端文件，也支持多一层外层目录的发布结构
- 主题存放在 `/app/data`（持久化目录）内，dashboard 升级和容器重建都不会丢失
- 下载或解压失败时保留现有主题，不会清空
- 旧版容器放置在 `/app/user-dist` 的主题会在启动时自动迁移到新目录
- 也可以不依赖环境变量，直接在面板后台 `设置 → 前端管理` 在线安装主题；两者互不冲突

### TSDB

TSDB 现在按下面的规则工作：

- `NZ_ENABLE_TSDB=true`：按环境变量和默认值生成 TSDB 配置
- `NZ_ENABLE_TSDB=false`：移除配置文件中的 `tsdb:` 配置块
- 不设置 `NZ_ENABLE_TSDB` 且不设置任何 `NZ_TSDB_*`：保留 `config.yaml` 里原有的 TSDB 配置，不改动
- 设置了任意 `NZ_TSDB_*`：会按环境变量和默认值重写一份 TSDB 配置

当前默认值已经按低配机器做了下调：

- 保留 7 天
- 最大内存 64MB
- 最小剩余磁盘 0.3GB
- 写缓冲区 128

最小示例：

```bash
docker run -d \
  --name nezha-v1 \
  --restart unless-stopped \
  -p 8080:80 \
  -v $(pwd)/data:/app/data \
  -e NZ_ENABLE_TSDB='true' \
  kwxos/newzhav1:latest
```

自定义保留天数示例：

```bash
docker run -d \
  --name nezha-v1 \
  --restart unless-stopped \
  -p 8080:80 \
  -v $(pwd)/data:/app/data \
  -e NZ_ENABLE_TSDB='true' \
  -e NZ_TSDB_RETENTION_DAYS='90' \
  -e NZ_TSDB_MAX_MEMORY_MB='512' \
  kwxos/newzhav1:latest
```

说明：

- 默认 TSDB 目录为 `/app/tsdb`
- 如果希望 TSDB 数据进入备份，请显式设置为 `/app/data/tsdb`
- 如果你的备份恢复回来的 `config.yaml` 里已经有 `tsdb:` 配置，而你又不想覆盖它，请不要设置 `NZ_ENABLE_TSDB` 和 `NZ_TSDB_*`
- 启用后，哪吒会切换到 TSDB 保存历史指标；旧的服务监控历史不会自动迁移

### 备份 / 恢复

**优先使用新版面板内置的官方备份**（推荐，无需任何环境变量）：

- 在面板后台 `设置 → Backup` 中配置 S3 兼容存储（Cloudflare R2、MinIO、阿里 OSS、B2 等）
- 备份内容：整个 `data` 目录 + `sqlite.db`（一致性快照）+ `config.yaml`，加密存储
- 支持定时备份、面板内一键恢复（恢复后面板会自动重启，容器内置守护进程会自动拉起）以及下载备份文件
- 挂载了 `/app/data` 时官方备份是异地容灾的补充；未挂载持久化目录时官方备份也能解决数据保留问题

#### GitHub 备份 / 恢复（备用方案）

适合没有 S3 兼容存储、或希望容器启动时全自动恢复（无需手动操作）的场景。四个备份变量全部填写后，容器会启用自动备份和启动恢复；不填则完全跳过。与官方备份可以共存，但一般二选一即可。

备份行为：

- 每小时检查一次
- 上海时区凌晨 4 点且当天未备份过时执行自动备份
- 将备份仓库的 `README.md` 改成 `backup` 可触发手动备份
- 仅保留最新 5 个备份

备份内容：

- `/app/data`（含新版面板的 `data/frontends` 自定义主题）
- 容器内生成的 `config.yml`
- 备份前会清理历史数据表：`service_histories`、`transfers`，以及新版面板新增的 `server_snapshots`、`online_sessions`，避免备份包膨胀

注意：

- 备份仓库会被强制推送重写历史，请不要与其它重要内容混用
- 默认 `/app/tsdb` 不在备份范围内；如需备份 TSDB，请改到 `/app/data/tsdb`

### 固定版本与自动更新

- 不设置 `DASHBOARD_VERSION` 时，dashboard 会参与自动更新；如果已启用自监控，agent 也会参与自动更新
- 设置 `DASHBOARD_VERSION` 后，会跳过自动更新，不再执行 dashboard / agent 的更新检查

## 云平台部署示例（Docker 镜像）

适用于支持直接部署 Docker 镜像的平台。核心要点只有三个：

- 镜像：`kwxos/newzhav1:latest`
- 端口：容器内部监听 `80`
- 持久化：尽量挂载 `/app/data`
- 非持久化时，需要开启备份才行（优先用面板内置官方备份，或使用 GitHub 备份）

> 本项目通常通过 Cloudflare Tunnel 对外提供访问，但很多平台依然要求你声明一个内部监听端口，这里就是 `80`。

### Railway

1. 新建 Project → New Service → Deploy from Docker Image。
2. Image 填：`kwxos/newzhav1:latest`。
3. Variables 里按“环境变量说明”填写变量。
4. 如需持久化：添加 Volume，挂载到 `/app/data`。
5. 如果平台要求端口或健康检查：内部端口填 `80`，健康检查路径可用 `/`。

### Render

1. 新建 Web Service → 选择 “Deploy an existing image”。
2. Image 填：`kwxos/newzhav1:latest`。
3. Environment Variables 填好变量。
4. Disk 挂载到 `/app/data`（若套餐支持）。
5. Internal Port 设为 `80`。

## 常见问题

- Cloudflare Tunnel 要怎么指向容器？
  - 在 Zero Trust 后台的 Tunnel 配置里，将 Public Hostname / Ingress 的 Service 指向容器 HTTP 服务，通常是 `http://localhost:80`。
- 不填 `ARGO_AUTH` 会怎样？
  - 不会下载和启动 cloudflared，面板仅通过容器映射端口访问。
- 不填 `IDU` 或 `NZ_DOMAIN` 会怎样？
  - 不会下载和启动 nezha-agent，仅运行 dashboard；如需自监控请同时填写这两个变量和 `NZ_agentsecretkey`。
- 不填 `NZ_agentsecretkey` 可以吗？
  - 可以。它只在启用自监控 agent（同时填了 `IDU` 和 `NZ_DOMAIN`）时必填，用于自监控 agent 与面板认证；agent 密钥本身在面板后台「设置」里管理。
- 我不想用备份，需要配置 GitHub 相关变量吗？
  - 不需要。四个备份变量不填则完全跳过备份和恢复流程；推荐改用面板内置的官方备份。
- 探针不上报 / 连接失败？
  - 优先检查 `NZ_DOMAIN` 是否可从公网 443 访问，以及 `NZ_agentsecretkey` 是否与面板后台的 agent 密钥一致。
- 在面板后台点了「数据库压缩」或「内置备份恢复」后面板会不会挂掉？
  - 不会。新版面板执行这类操作会主动退出并等待外部重启，容器内置了后台守护进程，约 30 秒内会自动拉起 dashboard。
- 新版面板的「前端管理」和 `NZ_EXTRA_USER_THEME` 能一起用吗？
  - 能。环境变量方式安装的主题会注册为 `custom-theme` 并写入 `user_template`；如果之后在面板里切换了其它主题，容器重启时会被环境变量重新切回 `custom-theme`，如需长期使用其它主题请移除 `NZ_EXTRA_USER_THEME`。

## 变量获取参考

Cloudflare Tunnel Token 的获取方式可参考 `F 大`的文档：

[Cloudflare Tunnel Token 的获取方式](https://github.com/fscarmen2/Argo-Nezha-Service-Container/blob/main/README.md#%E6%96%B9%E5%BC%8F-2---token-%E9%80%9A%E8%BF%87-cloudflare-%E5%AE%98%E7%BD%91%E6%89%8B%E5%8A%A8%E7%94%9F%E6%88%90-argo-%E9%9A%A7%E9%81%93-token-%E4%BF%A1%E6%81%AF)

按 token 模式在 Cloudflare Zero Trust 后台生成 `ARGO_AUTH` 的简要步骤：

1. 登录 Cloudflare → 进入 Zero Trust（one.dash.cloudflare.com）。
2. 打开 **Networks → Tunnels**，创建一个 tunnel（选择 **Cloudflared**）。
3. 创建完成后进入该 tunnel 的详情页，找到 **Token**（或类似“Run connector with a token”的区域）。
4. 复制 token 字符串（通常是很长的一段、看起来像 `eyJhIjoi...` 这种）。
5. 将 token 填到容器环境变量 `ARGO_AUTH`。

然后把域名 `NZ_DOMAIN` 接到 tunnel：

- 在 tunnel 的 **Public Hostname / Ingress** 里新增一条规则：
  - **Hostname**：填写面板域名，例如 `nezha.example.com`
  - **Service**：指向容器 HTTP 服务，通常是 `http://localhost:80`
- 确保该域名在 Cloudflare DNS 中可解析且已代理（橙云）

> 本容器内部会自签证书并监听 443 给 agent 使用（`server: $NZ_DOMAIN:443`），通常只需要让 tunnel 把外部访问转到容器的 80 端口即可。

## 安全提示

- 首次部署后立刻修改面板密码
- 建议 `Force_Auth=false`，避免面板对访客可见
- `GITHUB_TOKEN` 建议使用专用 token + 专用仓库，并尽量收敛权限
- TSDB 使用本地磁盘存储，建议为 `/app/data` 预留足够空间，并保持至少 20% 空闲空间

## 致谢

感谢 [fscarmen2](https://github.com/fscarmen2)（F 大）与相关 TG 大佬的思路与脚本参考。
