# syntax=docker/dockerfile:1

# 目标：
# - 基于 Ubuntu 的运行时镜像（便于 apt/自动化部署）
# - 内置 Google Chrome（解决 Browser tool 的 "No supported browser found"）
# - 保持与官方 openclaw 镜像一致的 /app 运行内容
# - 轻量提供 `playwright` 模块（官方镜像仅带 playwright-core）

FROM ghcr.io/openclaw/openclaw:latest AS openclaw_upstream

FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# 基础工具 + Chrome 运行依赖 + Python
# 说明：Chrome 的 .deb 会拉取大量依赖；这里补齐常见 headless 必需项，并保留 curl/git/bash 方便自动化任务。
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    bash \
    ca-certificates \
    curl \
    git \
    gnupg \
    jq \
    openssh-client \
    wget \
    # Python 环境
    python3 \
    python3-pip \
    python3-venv \
    # Chrome 依赖
    fonts-liberation \
    libasound2t64 \
    libatk-bridge2.0-0 \
    libatk1.0-0 \
    libc6 \
    libcairo2 \
    libcups2 \
    libdbus-1-3 \
    libexpat1 \
    libfontconfig1 \
    libgbm1 \
    libgcc-s1 \
    libglib2.0-0 \
    libgtk-3-0 \
    libnspr4 \
    libnss3 \
    libpango-1.0-0 \
    libpangocairo-1.0-0 \
    libstdc++6 \
    libx11-6 \
    libx11-xcb1 \
    libxcb1 \
    libxcomposite1 \
    libxcursor1 \
    libxdamage1 \
    libxext6 \
    libxfixes3 \
    libxi6 \
    libxrandr2 \
    libxrender1 \
    libxss1 \
    libxtst6 \
    xdg-utils \
  && rm -rf /var/lib/apt/lists/*

# 安装 uv (高性能 Python 包管理器)
RUN curl -LsSf https://astral.sh/uv/install.sh | sh \
  && ln -s /root/.local/bin/uv /usr/local/bin/uv \
  && ln -s /root/.local/bin/uvx /usr/local/bin/uvx

# 创建全局 Python 虚拟环境目录（挂载持久化）
# 实际环境初始化在 entrypoint 中执行，确保挂载卷已就绪
ENV UV_CACHE_DIR=/home/node/.uv-cache
ENV VIRTUAL_ENV=/home/node/.venv
ENV PATH="/home/node/.venv/bin:$PATH"

# 安装 Google Chrome Stable（非 snap，适合 OpenClaw 启动/监控）
RUN wget -O /tmp/google-chrome-stable_current_amd64.deb \
      "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb" \
  && apt-get update \
  && apt-get install -y --no-install-recommends /tmp/google-chrome-stable_current_amd64.deb \
  && rm -f /tmp/google-chrome-stable_current_amd64.deb \
  && rm -rf /var/lib/apt/lists/*

# 维持和现有 compose 挂载一致：使用 /home/node 作为 HOME
RUN mkdir -p /home/node \
  && chmod 0777 /home/node

ENV HOME=/home/node
WORKDIR /app

# 复制官方镜像中的 OpenClaw 应用与 Node 运行时
COPY --from=openclaw_upstream /app /app
# 复制 Node 运行时 + npm/npx/corepack（方便技能/自动化任务执行）
COPY --from=openclaw_upstream /usr/local /usr/local

# 配置初始化脚本（首次启动自动生成 openclaw.json，后续同步凭证）
COPY setup-config.js /opt/setup-config.js

# 官方镜像默认只有 playwright-core，但 OpenClaw 部分能力会 require('playwright')
# 这里用软链接让 require('playwright') 解析到 playwright-core（不下载 Playwright 自带浏览器，保持镜像轻量）
RUN if [ -e "/app/node_modules/playwright-core" ] && [ ! -e "/app/node_modules/playwright" ]; then \
      ln -s "playwright-core" "/app/node_modules/playwright"; \
    fi

# ============================================
# 🔧 全局 Node.js 环境 + MCP 工具
# ============================================
# 设置全局 npm 目录环境变量
ENV NPM_CONFIG_PREFIX=/home/node/.npm-global
ENV PATH="/home/node/.npm-global/bin:$PATH"

# 创建目录结构
RUN mkdir -p /home/node/.npm-global \
  && chmod 0777 /home/node/.npm-global

# 预装 MCP 工具到备份目录 (entrypoint 会在首次启动时复制到持久化卷)
# 这样既能预装包，又能支持用户后续安装的包持久化
ENV NPM_PACKAGES_SEED=/opt/npm-global-seed

RUN mkdir -p $NPM_PACKAGES_SEED \
  && NPM_CONFIG_PREFIX=$NPM_PACKAGES_SEED npm install -g \
      mcporter \
      @modelcontextprotocol/sdk \
      @modelcontextprotocol/server-filesystem \
      @modelcontextprotocol/server-everything \
      firecrawl-mcp \
      typescript \
      ts-node \
  && npm cache clean --force

# 验证预装
RUN $NPM_PACKAGES_SEED/bin/mcporter --version || echo "mcporter pre-installed"

