#!/bin/sh
set -e

echo "[INFO] OpenClaw 容器启动中..."

# ============================================
# Node.js 全局包初始化 (从预装种子复制)
# ============================================
NPM_GLOBAL="/home/node/.npm-global"
NPM_SEED="/opt/npm-global-seed"

if [ ! -f "$NPM_GLOBAL/bin/mcporter" ]; then
    echo "[INFO] 初始化 Node.js 全局包..."
    if [ -d "$NPM_SEED" ] && [ -d "$NPM_SEED/lib" ]; then
        # 复制预装的包到持久化目录
        cp -r "$NPM_SEED"/* "$NPM_GLOBAL/" 2>/dev/null || true
        echo "[INFO] Node.js 全局包已初始化 (从预装种子复制)"
    else
        echo "[WARN] 预装种子不存在，手动安装基础包..."
        npm install -g mcporter typescript ts-node 2>/dev/null || true
    fi
else
    echo "[INFO] Node.js 全局包目录已存在"
fi

# 确保目录权限
chmod -R 0755 "$NPM_GLOBAL" 2>/dev/null || true

# ============================================
# Python 虚拟环境初始化
# ============================================
VENV_PATH="/home/node/.venv"
if [ ! -f "$VENV_PATH/bin/python" ]; then
    echo "[INFO] 初始化 Python 虚拟环境..."
    uv venv "$VENV_PATH" --python python3
    echo "[INFO] Python 虚拟环境已创建: $VENV_PATH"
else
    echo "[INFO] Python 虚拟环境已存在: $VENV_PATH"
fi

# 确保 uv 缓存目录存在
mkdir -p /home/node/.uv-cache

# ============================================
# OpenClaw 命令快捷方式
# ============================================
mkdir -p /home/node/.local/bin

cat > /home/node/.local/bin/openclaw << 'SCRIPT'
#!/bin/sh
exec node /app/dist/index.js "$@"
SCRIPT
chmod +x /home/node/.local/bin/openclaw

# ============================================
# Shell 配置 (PATH 包含所有工具路径)
# ============================================
cat > /home/node/.profile << 'EOF'
export PATH="/home/node/.npm-global/bin:/home/node/.venv/bin:/home/node/.local/bin:$PATH"
export NPM_CONFIG_PREFIX="/home/node/.npm-global"
export VIRTUAL_ENV="/home/node/.venv"
export UV_CACHE_DIR="/home/node/.uv-cache"
EOF

cat > /home/node/.bashrc << 'EOF'
export PATH="/home/node/.npm-global/bin:/home/node/.venv/bin:/home/node/.local/bin:$PATH"
export NPM_CONFIG_PREFIX="/home/node/.npm-global"
export VIRTUAL_ENV="/home/node/.venv"
export UV_CACHE_DIR="/home/node/.uv-cache"
EOF

# ============================================
# 自动生成 / 同步 openclaw.json
# ============================================
echo "[INFO] 初始化 OpenClaw 配置..."
node /opt/setup-config.js

echo "[INFO] openclaw 命令已就绪"
echo "[INFO] Python: $(python3 --version 2>/dev/null || echo 'N/A')"
echo "[INFO] uv: $(uv --version 2>/dev/null || echo 'N/A')"
echo "[INFO] Node: $(node --version 2>/dev/null || echo 'N/A')"
echo "[INFO] mcporter: $(mcporter --version 2>/dev/null || echo 'N/A')"
echo "[INFO] 启动 Gateway..."

# 执行原始命令
exec "$@"
