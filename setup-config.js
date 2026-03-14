#!/usr/bin/env node
/**
 * OpenClaw 配置初始化器
 *
 * 首次启动: 调用 /v1/models 自动发现模型，生成完整 openclaw.json
 * 每次启动: 将 .env 中的 token / apiKey / baseUrl 同步到现有配置
 */
'use strict';

const fs    = require('fs');
const https = require('https');
const http  = require('http');
const path  = require('path');

const CONFIG_PATH = '/home/node/.openclaw/openclaw.json';
const BASE_URL    = (process.env.OPENAI_BASE_URL || '').replace(/\/+$/, '');
const API_KEY     = process.env.OPENAI_API_KEY   || '';
const TOKEN        = process.env.OPENCLAW_GATEWAY_TOKEN || 'openclaw-secret-token';
const TG_TOKEN     = process.env.TELEGRAM_BOT_TOKEN    || '';
// provider 名可通过 OPENCLAW_PROVIDER_NAME 自定义，默认从 URL 推断
const PROVIDER    = process.env.OPENCLAW_PROVIDER_NAME || (() => {
  if (BASE_URL.includes('minimaxi.com'))  return 'minimax';
  if (BASE_URL.includes('openai.com'))   return 'openai';
  if (BASE_URL.includes('anthropic.com')) return 'anthropic';
  if (BASE_URL.includes('groq.com'))     return 'groq';
  return 'user';
})();

// ── 工具 ───────────────────────────────────────────────────────────────────

const log  = msg => process.stdout.write(`[setup] ${msg}\n`);
const warn = msg => process.stderr.write(`[setup][WARN] ${msg}\n`);

function httpGet(url, headers) {
  return new Promise(resolve => {
    const mod = url.startsWith('https') ? https : http;
    const req = mod.get(url, { headers, timeout: 12000 }, res => {
      let body = '';
      res.on('data', c => (body += c));
      res.on('end', () => resolve({ ok: res.statusCode < 300, body }));
    });
    req.on('error', e => { warn(`GET ${url} 失败: ${e.message}`); resolve({ ok: false, body: '' }); });
    req.on('timeout', () => { warn(`GET ${url} 超时`); req.destroy(); resolve({ ok: false, body: '' }); });
  });
}

// ── 推断模型能力（从 id 启发式判断）─────────────────────────────────────────

function inferCaps(id) {
  const s = id.toLowerCase();
  const reasoning = /thinking|reasoning|\bo[1-4]-|\br[12]\b|qwq|deepseek-r|sonnet.*think/.test(s);
  const vision    = /vision|4o|claude-3|gemini|pixtral|llava|qwen.*vl|internvl|gpt-4v/.test(s);
  const large     = /gemini|claude|kimi|grok/.test(s);
  return {
    reasoning,
    vision,
    contextWindow : large ? 200000 : 128000,
    maxTokens     : reasoning ? 32768 : 8192,
  };
}

function buildEntry(raw) {
  const id   = typeof raw === 'string' ? raw : (raw.id || raw);
  const caps = inferCaps(id);
  return {
    id,
    name        : (raw.name && raw.name !== id) ? raw.name : id,
    reasoning   : caps.reasoning,
    input       : caps.vision ? ['text', 'image'] : ['text'],
    cost        : { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
    contextWindow: caps.contextWindow,
    maxTokens   : caps.maxTokens,
  };
}

// ── 拉取模型列表 ────────────────────────────────────────────────────────────

// MiniMax 已知模型（API 可能不暴露 /v1/models，直接内置）
const MINIMAX_KNOWN_MODELS = [
  { id: 'MiniMax-M2.5', name: 'MiniMax M2.5', reasoning: false, contextWindow: 1000000, maxTokens: 32000 },
  { id: 'MiniMax-M2.1', name: 'MiniMax M2.1', reasoning: false, contextWindow: 1000000, maxTokens: 16000 },
  { id: 'MiniMax-M2',   name: 'MiniMax M2',   reasoning: false, contextWindow: 1000000, maxTokens: 16000 },
];

async function fetchModels() {
  log(`拉取模型列表: ${BASE_URL}/models`);
  if (!BASE_URL) { warn('OPENAI_BASE_URL 未配置，跳过模型拉取'); return []; }
  const { ok, body } = await httpGet(`${BASE_URL}/models`, {
    Authorization   : `Bearer ${API_KEY}`,
    'Content-Type'  : 'application/json',
  });
  if (!ok) {
    if (BASE_URL.includes('minimaxi.com')) {
      log('使用 MiniMax 已知模型列表');
      return MINIMAX_KNOWN_MODELS.map(m => ({ ...m, input: ['text'], cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } }));
    }
    warn('无法获取模型列表，将使用占位模型'); return [];
  }
  try {
    const json = JSON.parse(body);
    const raw  = Array.isArray(json) ? json : (json.data || json.models || []);
    const entries = raw.map(buildEntry).filter(m => m.id);
    // 如果 API 返回为空，且 baseUrl 是 MiniMax，使用内置已知模型
    if (entries.length === 0 && BASE_URL.includes('minimaxi.com')) {
      log('使用 MiniMax 已知模型列表');
      return MINIMAX_KNOWN_MODELS.map(m => ({ ...m, input: ['text'], cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } }));
    }
    log(`发现 ${entries.length} 个模型: ${entries.map(m => m.id).join(', ')}`);
    return entries;
  } catch {
    warn('模型列表解析失败');
    return [];
  }
}

// 优先选聊天模型作为默认（非推理、非 embed、非 image）
function pickDefault(models) {
  const filter = r => m => m.reasoning === r && !/embed|dall-e|whisper|tts|image/.test(m.id.toLowerCase());
  return models.find(filter(false)) || models.find(filter(true)) || models[0];
}

// ── Telegram 频道配置 ────────────────────────────────────────────────────────

function buildTelegramChannel(botToken) {
  return {
    enabled     : true,
    dmPolicy    : 'pairing',
    botToken,
    groupPolicy : 'allowlist',
    streamMode  : 'partial',
    actions     : {
      reactions     : true,
      sendMessage   : true,
      deleteMessage : true,
      sticker       : true,
    },
  };
}

// ── 首次生成完整配置 ────────────────────────────────────────────────────────

async function generateConfig() {
  log('首次启动，自动生成 openclaw.json...');

  const models  = await fetchModels();
  const defModel = pickDefault(models);

  const placeholder = {
    id: 'gpt-4o', name: 'GPT-4o', reasoning: false,
    input: ['text', 'image'],
    cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 },
    contextWindow: 128000, maxTokens: 8192,
  };

  const config = {
    meta: {
      lastTouchedVersion: '2026.1.29',
      lastTouchedAt: new Date().toISOString(),
    },
    browser: {
      enabled: true,
      executablePath: '/usr/bin/google-chrome',
      headless: true,
      noSandbox: true,
      defaultProfile: 'openclaw',
    },
    models: {
      mode: 'merge',
      providers: {
        [PROVIDER]: {
          baseUrl : BASE_URL,
          apiKey  : API_KEY,
          api     : 'openai-completions',
          models  : models.length > 0 ? models : [placeholder],
        },
      },
    },
    agents: {
      defaults: {
        model: {
          primary: defModel
            ? `${PROVIDER}/${defModel.id}`
            : `${PROVIDER}/gpt-4o`,
        },
        maxConcurrent: 4,
        subagents: { maxConcurrent: 8 },
      },
    },
    tools: {
      exec: { host: 'gateway', security: 'full', ask: 'off' },
    },
    messages: { ackReactionScope: 'group-mentions' },
    commands: { native: 'auto', nativeSkills: 'auto', restart: true },
    gateway: {
      port: 18789,
      mode: 'local',
      bind: 'lan',
      controlUi: { allowInsecureAuth: true },
      auth: { mode: 'token', token: TOKEN },
    },
    skills: {
      entries: {
        mcporter: { enabled: true },
        clawdhub: { enabled: true },
      },
    },
    plugins: {
      entries: { telegram: { enabled: TG_TOKEN ? true : false } },
    },
    ...(TG_TOKEN ? { channels: { telegram: buildTelegramChannel(TG_TOKEN) } } : {}),
  };

  fs.mkdirSync(path.dirname(CONFIG_PATH), { recursive: true });
  fs.writeFileSync(CONFIG_PATH, JSON.stringify(config, null, 2));

  if (defModel) log(`默认模型: ${PROVIDER}/${defModel.id}`);
  log('openclaw.json 已生成 ✓');
}

// ── 同步凭证到现有配置 ──────────────────────────────────────────────────────

async function patchConfig() {
  let config;
  try {
    config = JSON.parse(fs.readFileSync(CONFIG_PATH, 'utf8'));
  } catch (e) {
    warn(`读取 openclaw.json 失败: ${e.message}，将重新生成`);
    return generateConfig();
  }

  let dirty = false;

  // 同步 gateway token
  if (config.gateway?.auth?.token !== TOKEN) {
    config.gateway.auth.token = TOKEN;
    dirty = true;
  }

  // 同步或新建 "user" provider
  const providers = (config.models = config.models || {}).providers = config.models.providers || {};

  if (providers[PROVIDER]) {
    // 已存在：只更新 key 和 url，保留用户在 UI 里手动调整过的模型列表
    if (providers[PROVIDER].apiKey !== API_KEY || providers[PROVIDER].baseUrl !== BASE_URL) {
      providers[PROVIDER].apiKey  = API_KEY;
      providers[PROVIDER].baseUrl = BASE_URL;
      dirty = true;
    }
  } else {
    // 不存在：拉取模型后新建（用户可能之前用其他 provider 名称）
    log(`添加 "${PROVIDER}" provider...`);
    const models = await fetchModels();
    providers[PROVIDER] = {
      baseUrl : BASE_URL,
      apiKey  : API_KEY,
      api     : 'openai-completions',
      models  : models.length > 0 ? models : [],
    };
    dirty = true;
  }

  // 同步 Telegram bot token
  if (TG_TOKEN) {
    config.channels = config.channels || {};
    const tg = config.channels.telegram = config.channels.telegram || {};
    if (tg.botToken !== TG_TOKEN) {
      Object.assign(tg, buildTelegramChannel(TG_TOKEN));
      dirty = true;
    }
    // 同步 plugin 开关
    config.plugins = config.plugins || {};
    config.plugins.entries = config.plugins.entries || {};
    if (!config.plugins.entries.telegram?.enabled) {
      config.plugins.entries.telegram = { enabled: true };
      dirty = true;
    }
  }

  if (dirty) {
    config.meta = config.meta || {};
    config.meta.lastTouchedAt = new Date().toISOString();
    fs.writeFileSync(CONFIG_PATH, JSON.stringify(config, null, 2));
    log('配置凭证已同步 ✓');
  } else {
    log('配置无需更新');
  }
}

// ── 入口 ────────────────────────────────────────────────────────────────────

async function main() {
  if (fs.existsSync(CONFIG_PATH)) {
    await patchConfig();
  } else {
    await generateConfig();
  }
}

main().catch(e => {
  warn(`配置初始化出错: ${e.message}`);
  // 不阻止 OpenClaw 启动
});
