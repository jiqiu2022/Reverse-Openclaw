# OpenClaw Docker 部署

基于 Ubuntu 的 OpenClaw 一键 Docker 部署方案，集成 Chrome 浏览器、Python 环境和 MCP 工具。支持任意 OpenAI 兼容 API，模型自动发现，Telegram Bot 可选接入。

> 排查问题请参阅 [AIGUIDE.md](./AIGUIDE.md)

## 快速开始

```bash
# 1. 复制配置模板
cp .env.example .env

# 2. 编辑 .env，填入 API Key 和地址
#    OPENAI_API_KEY=sk-xxx
#    OPENAI_BASE_URL=https://api.openai.com/v1

# 3. 启动
docker compose up -d --build

# 4. 查看日志
docker logs -f openclaw
```

启动后访问 Control UI：
```
http://localhost:18789/?token=你的OPENCLAW_GATEWAY_TOKEN
```

## 配置说明（.env）

| 变量 | 必填 | 说明 |
|------|------|------|
| `OPENAI_BASE_URL` | ✅ | OpenAI 兼容 API 地址 |
| `OPENAI_API_KEY` | ✅ | API 密钥 |
| `OPENCLAW_GATEWAY_TOKEN` | 否 | Control UI 访问令牌，默认 `openclaw-secret-token` |
| `TELEGRAM_BOT_TOKEN` | 否 | Telegram Bot Token，留空不启用 |

**支持的 API 地址示例：**
```
https://api.openai.com/v1          # OpenAI 官方
https://api.minimaxi.com/v1        # MiniMax
http://host.docker.internal:11434/v1  # 本地 Ollama
https://your-proxy.example.com/v1  # 任意中转
```

## 模型自动发现

容器首次启动时，`setup-config.js` 自动调用 `/v1/models` 拉取模型列表并生成 `config/openclaw.json`。

- 若 API **不支持** `/v1/models`（如 MiniMax），自动使用内置已知模型列表
- Provider 名称从 BASE_URL 自动推断（`minimaxi.com` → `minimax` 等）
- 后续启动只同步 token/key/url，不覆盖用户在 UI 中的修改

重置配置：
```bash
rm config/openclaw.json
docker compose down && docker compose up -d
```

## Telegram 接入

在 `.env` 中填入 Bot Token 即可：
```
TELEGRAM_BOT_TOKEN=7xxx:AAA...
```
重启后自动在 `openclaw.json` 中生成 `channels.telegram` 配置。Bot Token 从 [@BotFather](https://t.me/BotFather) 获取。

## 目录结构

```
openclaw/
├── Dockerfile            # Ubuntu 24.04 + Chrome 镜像
├── docker-compose.yml    # 服务编排
├── entrypoint.sh         # 容器启动脚本
├── setup-config.js       # 配置自动生成
├── .env.example          # 配置模板
├── config/               # OpenClaw 数据目录（挂载到容器）
│   └── cron/jobs.json    # 定时任务
├── skills/               # 自定义 skills（双向同步）
└── workspace/            # Agent 工作空间
```

## 持久化卷

| 卷 | 路径 | 说明 |
|----|------|------|
| `openclaw-venv` | `/home/node/.venv` | Python 虚拟环境 |
| `openclaw-uv-cache` | `/home/node/.uv-cache` | uv 缓存 |
| `openclaw-npm-global` | `/home/node/.npm-global` | npm 全局包 |

## 端口

| 端口 | 用途 |
|------|------|
| 18789 | Gateway（Control UI + WebSocket）|
| 18790 | Bridge（ACP 协议）|

## 预装工具

- **Node.js 22** + mcporter（MCP 客户端）
- **Python 3.12** + uv 包管理器
- **Google Chrome**（Headless，支持 Playwright）
- MCP servers：filesystem、everything、firecrawl

## License

MIT
