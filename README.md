# OpenClaw Docker 部署

基于 Ubuntu 的 OpenClaw Docker 部署方案，集成 Chrome 浏览器、Python 环境和 MCP 工具。

## 特性

- **Ubuntu 24.04** 基础镜像
- **Google Chrome** 内置浏览器自动化支持
- **Python 3.12** + uv 包管理器
- **MCP 工具** (mcporter + 常用 MCP 服务器)
- **完整命令执行权限** 用于自动化任务
- **持久化存储** 配置、Python 包、npm 包均可持久化

## 快速开始

```bash
# 进入 openclaw 目录
cd openclaw

# 构建并启动
docker compose up -d --build

# 查看日志
docker logs -f openclaw
```

## 目录结构

```
cli/
├── openclaw/
│   ├── Dockerfile          # 自定义 Ubuntu + Chrome 镜像
│   ├── docker-compose.yml  # Docker Compose 配置
│   ├── entrypoint.sh       # 容器启动脚本
│   ├── config/             # OpenClaw 配置目录
│   ├── workspace/          # Agent 工作空间
│   └── data/               # 持久化数据目录
├── config/                 # CLI Proxy API 配置
└── docker-compose.yml      # 主 Docker Compose
```

## 预装工具

### Node.js
- mcporter (MCP 客户端)
- @modelcontextprotocol/server-filesystem
- @modelcontextprotocol/server-everything
- firecrawl-mcp
- typescript, ts-node

### Python
- uv (高性能包管理器)
- 全局虚拟环境 `/home/node/.venv`

### 浏览器
- Google Chrome (Headless 模式)
- Playwright 支持

## 持久化卷

| 卷名 | 路径 | 用途 |
|-----|------|------|
| openclaw-venv | /home/node/.venv | Python 虚拟环境 |
| openclaw-uv-cache | /home/node/.uv-cache | uv 缓存 |
| openclaw-npm-global | /home/node/.npm-global | npm 全局包 |

## MCP 配置

配置文件位于 `openclaw/config/config/mcporter.json`

```bash
# 列出 MCP 服务器
docker exec openclaw mcporter list

# 添加 MCP 服务器
docker exec openclaw mcporter config add my-server --command "npx" --args "-y,my-mcp-package"
```

## 环境变量

在 `docker-compose.yml` 中配置：

- `OPENAI_API_KEY` - OpenAI API 密钥
- `OPENAI_BASE_URL` - API 代理地址
- `OPENCLAW_GATEWAY_TOKEN` - Gateway 认证令牌

## 端口

- **18789** - Gateway (Control UI + WebSocket)
- **18790** - Bridge (ACP 协议)

## License

MIT
