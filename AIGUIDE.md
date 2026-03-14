# OpenClaw 部署诊断指南（AI 可读）

本文档专为 AI 助手设计，帮助排查 OpenClaw 部署中的常见问题。

---

## 项目结构速览

```
openclaw/
├── Dockerfile            # 镜像构建（Ubuntu 24.04 + Chrome）
├── docker-compose.yml    # 服务编排，env 变量注入
├── entrypoint.sh         # 容器启动脚本
├── setup-config.js       # 首次启动自动生成 openclaw.json
├── .env                  # 私有配置（gitignored）
├── .env.example          # 配置模板
├── config/               # 挂载到容器 /home/node/.openclaw/
│   ├── openclaw.json     # 主配置（自动生成，gitignored）
│   └── cron/jobs.json    # 定时任务
├── skills/               # 挂载到 /app/skills（双向同步）
└── workspace/            # Agent 工作空间
```

---

## 配置生成机制

`setup-config.js` 在每次容器启动时执行（由 `entrypoint.sh` 调用）。

### 首次启动（无 openclaw.json）
1. 调用 `GET ${OPENAI_BASE_URL}/models` 拉取模型列表
2. 若失败或返回空，使用内置已知模型列表（MiniMax fallback）
3. 自动推断 provider 名称（从 BASE_URL 解析）
4. 生成完整 `openclaw.json`，包含 channels.telegram（若设置了 TELEGRAM_BOT_TOKEN）

### 后续启动（openclaw.json 已存在）
只做增量 patch：
- 同步 gateway token
- 同步 API key / base URL
- 若 provider 不存在则新建
- 若设置了 TELEGRAM_BOT_TOKEN 则同步 channels.telegram

---

## 环境变量

| 变量 | 必填 | 说明 |
|------|------|------|
| `OPENAI_BASE_URL` | 是 | OpenAI 兼容 API 地址，如 `https://api.openai.com/v1` |
| `OPENAI_API_KEY` | 是 | API 密钥 |
| `OPENCLAW_GATEWAY_TOKEN` | 否 | 访问 Control UI 的令牌，默认 `openclaw-secret-token` |
| `TELEGRAM_BOT_TOKEN` | 否 | Telegram Bot Token，不填则不启用 Telegram |
| `GATEWAY_PORT` | 否 | 宿主机 Gateway 端口，默认 18789 |
| `BRIDGE_PORT` | 否 | 宿主机 Bridge 端口，默认 18790 |
| `COMPOSE_PROJECT_NAME` | 否 | 多实例隔离用，影响容器名/网络名/卷名/镜像名，默认 `openclaw` |

所有变量在 `.env` 文件中配置，`docker-compose.yml` 会自动读取。

---

## 常见问题排查

### 1. `/v1/models` 不生效 / 模型列表为空

**症状**：日志显示 `使用 MiniMax 已知模型列表` 或 `无法获取模型列表`

**原因和处理**：

| 原因 | 诊断方式 | 解决 |
|------|----------|------|
| API 不支持 `/v1/models` 端点（如 MiniMax、部分中转） | `curl ${OPENAI_BASE_URL}/models -H "Authorization: Bearer ${OPENAI_API_KEY}"` 返回 404/401 | 正常，`setup-config.js` 会使用内置 fallback 模型列表 |
| BASE_URL 末尾多了斜杠 | 检查 `.env` 里 `OPENAI_BASE_URL` | 去掉末尾 `/`，setup-config.js 会自动 strip |
| BASE_URL 为空 | 查看 `docker logs openclaw` 是否出现 `OPENAI_BASE_URL 未配置` | 检查 `.env` 是否正确，在 openclaw 目录执行 `docker compose down && docker compose up -d` |
| 网络超时（容器内无法访问外网） | `docker exec openclaw curl -s https://api.openai.com` | 检查宿主机网络/代理设置 |
| `/v1/models` 返回结果格式异常 | 查看日志 `模型列表解析失败` | API 返回非标准格式，手动在 `openclaw.json` 的 `models.providers` 下添加模型 |

**MiniMax 专项说明**：
- MiniMax API 地址：`https://api.minimaxi.com/v1`
- MiniMax 不暴露 `/v1/models` 端点，这是预期行为
- `setup-config.js` 检测到 `minimaxi.com` 时自动使用内置模型：`MiniMax-M2.5`、`MiniMax-M2.1`、`MiniMax-M2`
- 生成的 provider 名为 `minimax`（从 URL 自动推断）
- 定时任务中引用模型格式：`minimax/MiniMax-M2.5`

---

### 2. 对话无法进行 / 提示 token_missing

**症状**：浏览器打开 `http://localhost:18789` 后无法聊天，日志出现 `token_missing`

**原因**：Gateway 需要 token 鉴权，直接访问根路径不会自动认证

**解决**：首次访问必须带 token 参数：
```
http://localhost:18789/?token=你的OPENCLAW_GATEWAY_TOKEN
```
认证后 cookie 会保存，后续刷新无需再带参数。

---

### 3. Telegram 没有启用

**症状**：机器人不响应，`openclaw.json` 中 `channels` 为空

**排查步骤**：
1. 确认 `.env` 中有 `TELEGRAM_BOT_TOKEN=你的token`
2. 确认 `docker-compose.yml` 的 `environment` 中有 `- TELEGRAM_BOT_TOKEN=${TELEGRAM_BOT_TOKEN:-}`
3. 删除 `config/openclaw.json` 后重启容器（`docker compose down && docker compose up -d`）
4. 验证：
```bash
python3 -c "import json; c=json.load(open('config/openclaw.json')); print(c.get('channels',{}))"
```
应看到 `channels.telegram.enabled: true` 和 botToken 字段。

**获取 Bot Token**：在 Telegram 中找 @BotFather，发送 `/newbot` 创建。

---

### 4. 定时任务引用的模型不存在

**症状**：cron job 失败，日志提示 `model not found: minimax/MiniMax-M2.5`

**原因**：provider 名称与 `jobs.json` 中的引用不匹配

**诊断**：
```bash
python3 -c "import json; c=json.load(open('config/openclaw.json')); print(list(c['models']['providers'].keys()))"
```
若返回 `['user']` 而非 `['minimax']`，说明 URL 没有被正确识别。

**解决**：
- 在 `.env` 中添加 `OPENCLAW_PROVIDER_NAME=minimax` 强制指定
- 或检查 `OPENAI_BASE_URL` 是否包含 `minimaxi.com`

---

### 5. 容器重启后配置丢失

**症状**：每次重启 openclaw.json 被重置

**原因**：`config/` 目录没有正确挂载，或手动用 `docker restart` 而不是 `docker compose up`

**重要**：永远用 `docker compose` 命令，不要用 `docker restart openclaw`：
```bash
cd /path/to/openclaw
docker compose down && docker compose up -d
```

---

### 6. skills 不生效

**症状**：自定义 skill 在容器内找不到

**机制**：`./skills` 目录双向挂载到 `/app/skills`，修改立即生效，无需重建镜像。

**诊断**：
```bash
docker exec openclaw ls /app/skills
```

---

### 7. 同一台机器运行多个实例（端口/容器/卷冲突）

**症状**：`docker compose up` 报错端口已占用、容器名冲突、或两个实例共用了同一个卷

**根本原因**：默认所有资源名都是 `openclaw`，第二个实例会与第一个冲突

**解决**：在 `.env` 中设置不同的项目名和端口：

```env
# 第二个实例的 .env
COMPOSE_PROJECT_NAME=openclaw2
GATEWAY_PORT=18791
BRIDGE_PORT=18792
OPENCLAW_GATEWAY_TOKEN=another-secret-token
```

这会自动隔离：
- 容器名：`openclaw2`
- 网络：`openclaw2-net`
- 卷：`openclaw2-venv`、`openclaw2-uv-cache`、`openclaw2-npm-global`
- 镜像：`openclaw2-ubuntu-chrome:latest`

**注意**：镜像 tag 也被隔离，这样 `docker compose up --build` 不会覆盖另一个实例的镜像。

---

### 8. `docker compose` 在 WSL 中执行时路径错误

**症状**：执行 `docker compose down && docker compose up -d` 时报 volume 路径错误，或配置不生效

**原因**：`docker compose` 命令必须在项目目录（含 `docker-compose.yml` 的目录）下执行，且不能用 `docker restart <name>` 代替

**正确做法**：
```bash
cd /path/to/openclaw    # 必须 cd 到项目目录
docker compose down
docker compose up -d
```

`docker restart openclaw` 不会重新加载 `.env` 或重新挂载 volume，只是重启进程。

---

## 重置配置的标准流程

```bash
# 在 openclaw/ 目录下执行（必须 cd 到项目目录）
cd /path/to/openclaw
rm config/openclaw.json          # 删除旧配置，触发重新生成
docker compose down && docker compose up -d  # 重启容器
docker logs -f openclaw          # 观察生成日志（容器名取决于 COMPOSE_PROJECT_NAME）
```

---

## Docker Compose volume key 不支持变量插值（已知限制）

`docker-compose.yml` 顶层 `volumes:` 的 **key** 必须是静态字符串，不能用 `${VAR}` 展开。
只有 `name:` 属性支持变量。

```yaml
# ❌ 错误（key 不支持变量）
volumes:
  ${PROJECT}-venv:
    name: ${PROJECT}-venv

# ✅ 正确（key 静态，name 用变量）
volumes:
  openclaw-venv:
    name: ${COMPOSE_PROJECT_NAME:-openclaw}-venv
```

服务的 `volumes:` 引用列表中，要用静态的 key 名（`openclaw-venv`），不是 Docker 卷实际名称。

---

## 日志中的关键信息

| 日志内容 | 含义 |
|----------|------|
| `首次启动，自动生成 openclaw.json` | 正常首次启动 |
| `使用 MiniMax 已知模型列表` | MiniMax fallback 正常触发 |
| `发现 N 个模型` | /v1/models 拉取成功 |
| `配置凭证已同步 ✓` | 后续启动同步成功 |
| `配置无需更新` | 配置未变化，跳过写入 |
| `OPENAI_BASE_URL 未配置，跳过模型拉取` | .env 中 BASE_URL 为空 |
| `GET ... 失败` | 网络问题或 API 不支持该端点 |
| `模型列表解析失败` | API 返回格式非标准 |

---

## 手动修改 openclaw.json 添加模型

若 API 不支持 `/v1/models` 且不在已知 fallback 列表中，可手动编辑 `config/openclaw.json`：

```json
{
  "models": {
    "mode": "merge",
    "providers": {
      "myprovider": {
        "baseUrl": "https://api.example.com/v1",
        "apiKey": "sk-xxx",
        "api": "openai-completions",
        "models": [
          {
            "id": "my-model-id",
            "name": "My Model",
            "reasoning": false,
            "contextWindow": 128000,
            "maxTokens": 8192,
            "input": ["text"],
            "cost": { "input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0 }
          }
        ]
      }
    }
  }
}
```

修改后无需重启，OpenClaw 会热加载配置。

---

## 端口说明

| 端口 | 用途 |
|------|------|
| 18789 | Gateway（Control UI + WebSocket）|
| 18790 | Bridge（ACP 协议，Agent 间通信）|
