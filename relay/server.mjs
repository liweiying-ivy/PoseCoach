/**
 * 姿态教练 · 内置教练中转服务
 *
 * 作用：
 * 1. 厂商（上游）API Key 只保存在服务端环境变量里，不进入 App 安装包。
 * 2. 客户端只发送运动类型、动作和测量文本；提示词和模型参数都在服务端拼接/选择。
 * 3. 每天免费额度在服务端按设备标识统计并扣减，上游调用失败不扣次数。
 *
 * 依赖：仅 Node.js >= 18 内置模块与全局 fetch，零第三方依赖。
 */
import http from 'node:http';
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

export const DEFAULT_UPSTREAM_BASE_URL = 'https://qweapi.com/v1';
export const DEFAULT_UPSTREAM_MODEL = 'gpt-5.6-sol';
export const DEFAULT_DAILY_FREE_LIMIT = 5;
export const DEFAULT_UPSTREAM_TIMEOUT_MS = 90000;

export const JOINT_NAMES = [
  '鼻子', '左眼', '右眼', '左耳', '右耳',
  '左肩', '右肩', '左肘', '右肘', '左腕', '右腕',
  '左髋', '右髋', '左膝', '右膝', '左踝', '右踝',
  '躯干'
];

const JOINT_ALIASES = new Map([
  ['双膝', ['左膝', '右膝']],
  ['膝盖', ['左膝', '右膝']],
  ['双肘', ['左肘', '右肘']],
  ['手肘', ['左肘', '右肘']],
  ['双肩', ['左肩', '右肩']],
  ['双髋', ['左髋', '右髋']],
  ['双踝', ['左踝', '右踝']],
  ['双腕', ['左腕', '右腕']],
  ['腰', ['躯干']],
  ['脊柱', ['躯干']]
]);

export const SYSTEM_PROMPT = `你是一名运动姿态教练，服务对象是业余爱好者。
你会收到一份由程序测量得到的数据：视频抽帧后用设备端骨骼点检测算出的二维关节角度、动作事件和提示。
规则：
1. 只能依据给出的数据下结论，不允许编造数据里没有的测量值、挥杆阶段、球速或击球结果。
2. 这些角度是单目画面里的二维夹角，会受拍摄角度影响。结论要写成“从画面看”，不要说成三维测量。
3. 数据不足或人体检出率低时，要明确说无法判断，并把分数压到 60 以下。
4. 面向手机一眼看完：每次只讲最重要的一处问题，按重要程度排序；problem 用一句短句说清哪里不对，fix 用一句短句说清下一次怎么做，不写长段落。
5. joints 填写画面中需要重点关注的关节，供界面圈出；没有明确部位时给空数组。
6. 只输出 JSON，不要输出其他文字。`;

export const SCHEMA_HINT = `输出 JSON 对象，字段如下：
{"score": 0到100的整数, "summary": "一句总结，不超过30字", "strengths": ["最多2条，每条不超过20字"], "issues": [{"title": "部位或要点，6字以内", "problem": "一句问题，不超过30字", "fix": "一句纠正建议，不超过30字", "detail": "把问题和建议合并成两句，供详情展示", "joints": ["左膝"], "timeMs": 对应的毫秒时间或-1}], "drills": ["最多1条具体练习，不超过40字"], "disclaimer": "一句测量局限性说明"}
issues 最多 3 条，按重要程度排序。joints 只能从这些名称里选，最多 3 个：鼻子、左眼、右眼、左耳、右耳、左肩、右肩、左肘、右肘、左腕、右腕、左髋、右髋、左膝、右膝、左踝、右踝、躯干。`;

function clipText(value, maxLength) {
  const text = String(value || '').trim();
  return text.length > maxLength ? text.slice(0, maxLength) : text;
}

/** 把旧版大模型常见的“问题。建议。”合并句拆成两句，用于兼容只返回 detail 的模型。 */
export function splitIssueDetail(detail) {
  const text = clipText(detail, 400);
  if (!text) {
    return { problem: '', fix: '' };
  }
  const match = text.match(/^([^。！？!?]+[。！？!?]?)([\s\S]*)$/);
  if (!match) {
    return { problem: text, fix: '' };
  }
  const first = match[1].trim();
  const rest = match[2].trim();
  if (rest) {
    return { problem: first, fix: rest };
  }
  const idx = text.indexOf('，');
  if (idx > 0 && idx < text.length - 1) {
    return { problem: text.slice(0, idx + 1), fix: text.slice(idx + 1) };
  }
  return { problem: text, fix: '' };
}

/** 规范化模型返回的关节名，过滤未知名称并按别名展开。 */
export function normalizeJoints(raw) {
  if (!Array.isArray(raw)) {
    return [];
  }
  const out = [];
  for (const item of raw) {
    if (typeof item !== 'string') {
      continue;
    }
    const name = item.trim();
    const expanded = JOINT_NAMES.includes(name) ? [name] : (JOINT_ALIASES.get(name) || []);
    for (const joint of expanded) {
      if (!out.includes(joint) && out.length < 3) {
        out.push(joint);
      }
    }
  }
  return out;
}

/** 免费额度按北京时间（UTC+8）的自然日重置。 */
export function todayBeijing(nowMs = Date.now()) {
  return new Date(nowMs + 8 * 3600 * 1000).toISOString().slice(0, 10);
}

/** 从模型输出里提取并规范化报告 JSON。解析失败返回 null。 */
export function parseReport(text) {
  if (typeof text !== 'string') {
    return null;
  }
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start < 0 || end <= start) {
    return null;
  }
  let obj;
  try {
    obj = JSON.parse(text.slice(start, end + 1));
  } catch (_e) {
    return null;
  }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) {
    return null;
  }
  if (typeof obj.score !== 'number' || !Number.isFinite(obj.score) || typeof obj.summary !== 'string' || !Array.isArray(obj.issues)) {
    return null;
  }
  const issues = [];
  for (const item of obj.issues) {
    if (!item || typeof item !== 'object') {
      continue;
    }
    const title = typeof item.title === 'string' ? clipText(item.title, 40) : '';
    if (!title) {
      continue;
    }
    const rawDetail = typeof item.detail === 'string' ? clipText(item.detail, 400) : '';
    let problem = typeof item.problem === 'string' ? clipText(item.problem, 120) : '';
    let fix = typeof item.fix === 'string' ? clipText(item.fix, 120) : '';
    if (!problem && !fix) {
      if (!rawDetail) {
        continue;
      }
      const split = splitIssueDetail(rawDetail);
      problem = clipText(split.problem, 120);
      fix = clipText(split.fix, 120);
    }
    const detail = rawDetail || clipText([problem, fix].filter(Boolean).join(' '), 400);
    const timeMs = typeof item.timeMs === 'number' && Number.isFinite(item.timeMs) ? item.timeMs : -1;
    issues.push({
      title,
      problem,
      fix,
      detail,
      joints: normalizeJoints(item.joints),
      timeMs
    });
  }
  return {
    score: Math.max(0, Math.min(100, Math.round(obj.score))),
    summary: clipText(obj.summary, 200),
    strengths: Array.isArray(obj.strengths) ? obj.strengths.filter((x) => typeof x === 'string').map((x) => clipText(x, 80)).slice(0, 3) : [],
    issues: issues.slice(0, 4),
    drills: Array.isArray(obj.drills) ? obj.drills.filter((x) => typeof x === 'string').map((x) => clipText(x, 120)).slice(0, 3) : [],
    disclaimer: typeof obj.disclaimer === 'string' ? clipText(obj.disclaimer, 200) : ''
  };
}

/** 按天保存每个匿名身份已使用的免费次数。文件只保留当前自然日的数据。 */
export class QuotaStore {
  constructor({ file = '', limit = DEFAULT_DAILY_FREE_LIMIT, now = Date.now, logger = console } = {}) {
    this.file = file;
    this.limit = Math.max(1, Number(limit) || DEFAULT_DAILY_FREE_LIMIT);
    this.now = now;
    this.logger = logger;
    this.state = { date: todayBeijing(this.now()), users: {} };
    this.load();
  }

  load() {
    if (!this.file || !existsSync(this.file)) {
      return;
    }
    try {
      const raw = JSON.parse(readFileSync(this.file, 'utf8'));
      if (raw && typeof raw.date === 'string' && raw.date === todayBeijing(this.now()) && raw.users && typeof raw.users === 'object') {
        const users = {};
        for (const [k, v] of Object.entries(raw.users)) {
          const n = Number(v);
          if (Number.isFinite(n) && n > 0) {
            users[k] = Math.floor(n);
          }
        }
        this.state = { date: raw.date, users };
      }
    } catch (e) {
      this.logger.error(JSON.stringify({ event: 'quota_load_failed', message: String((e && e.message) || e) }));
    }
  }

  ensureDay() {
    const today = todayBeijing(this.now());
    if (this.state.date !== today) {
      this.state = { date: today, users: {} };
    }
    return today;
  }

  save() {
    if (!this.file) {
      return;
    }
    try {
      mkdirSync(dirname(this.file), { recursive: true });
      const tmp = `${this.file}.${process.pid}.tmp`;
      writeFileSync(tmp, `${JSON.stringify(this.state)}\n`, 'utf8');
      renameSync(tmp, this.file);
    } catch (e) {
      this.logger.error(JSON.stringify({ event: 'quota_save_failed', message: String((e && e.message) || e) }));
    }
  }

  get(identity) {
    const date = this.ensureDay();
    const used = Math.max(0, Math.min(this.limit, Number(this.state.users[identity] || 0)));
    return { date, used, limit: this.limit, remaining: Math.max(0, this.limit - used) };
  }

  consume(identity) {
    const date = this.ensureDay();
    const used = Math.max(0, Number(this.state.users[identity] || 0)) + 1;
    this.state.users[identity] = used;
    this.save();
    return { date, used, limit: this.limit, remaining: Math.max(0, this.limit - used) };
  }
}

function sendJson(res, status, body) {
  const text = JSON.stringify(body);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(text),
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff'
  });
  res.end(text);
}

function readJsonBody(req, maxBytes = 64 * 1024) {
  return new Promise((resolveBody, reject) => {
    const chunks = [];
    let size = 0;
    let tooLarge = false;
    req.on('data', (chunk) => {
      size += chunk.length;
      if (size > maxBytes) {
        tooLarge = true;
        chunks.length = 0;
        return;
      }
      if (!tooLarge) {
        chunks.push(chunk);
      }
    });
    req.on('end', () => {
      if (tooLarge) {
        reject(Object.assign(new Error('payload too large'), { statusCode: 413 }));
        return;
      }
      if (size === 0) {
        resolveBody({});
        return;
      }
      try {
        resolveBody(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      } catch (_e) {
        reject(Object.assign(new Error('invalid JSON'), { statusCode: 400 }));
      }
    });
    req.on('error', (e) => reject(e));
  });
}

function identityFromRequest(req) {
  const raw = req.headers['x-device-id'];
  const deviceId = typeof raw === 'string' ? raw.trim() : '';
  if (!deviceId) {
    return { ok: false, message: '缺少 X-Device-Id 请求头' };
  }
  if (!/^[A-Za-z0-9._:\-]{8,128}$/.test(deviceId)) {
    return { ok: false, message: 'X-Device-Id 格式不正确' };
  }
  // 不把原始设备标识落盘，只保存单向哈希。
  const identity = createHash('sha256').update(deviceId).digest('hex').slice(0, 32);
  return { ok: true, identity };
}

function clientIp(req) {
  const forwarded = req.headers['x-forwarded-for'];
  if (typeof forwarded === 'string' && forwarded.trim()) {
    return forwarded.split(',')[0].trim();
  }
  return (req.socket && req.socket.remoteAddress) || 'unknown';
}

/**
 * 创建中转服务实例（不自动 listen，便于测试与嵌入）。
 *
 * options:
 * - upstreamBaseUrl / upstreamApiKey / upstreamModel
 * - dailyFreeLimit / dataFile / now
 * - upstreamTimeoutMs / maxRequestsPerMinutePerIp
 * - upstreamFetch（测试时可注入假的 fetch）
 * - logger
 */
export function createRelayServer(options = {}) {
  const config = {
    upstreamBaseUrl: String(options.upstreamBaseUrl || DEFAULT_UPSTREAM_BASE_URL).replace(/\/+$/, ''),
    upstreamApiKey: String(options.upstreamApiKey || ''),
    upstreamModel: String(options.upstreamModel || DEFAULT_UPSTREAM_MODEL),
    dailyFreeLimit: Number.isInteger(options.dailyFreeLimit) && options.dailyFreeLimit > 0 ? options.dailyFreeLimit : DEFAULT_DAILY_FREE_LIMIT,
    dataFile: options.dataFile || '',
    now: typeof options.now === 'function' ? options.now : Date.now,
    upstreamTimeoutMs: Number(options.upstreamTimeoutMs) > 0 ? Number(options.upstreamTimeoutMs) : DEFAULT_UPSTREAM_TIMEOUT_MS,
    maxRequestsPerMinutePerIp: Number.isInteger(options.maxRequestsPerMinutePerIp) ? options.maxRequestsPerMinutePerIp : 30,
    upstreamFetch: typeof options.upstreamFetch === 'function' ? options.upstreamFetch : globalThis.fetch,
    logger: options.logger || console
  };

  const store = new QuotaStore({
    file: config.dataFile,
    limit: config.dailyFreeLimit,
    now: config.now,
    logger: config.logger
  });

  const locks = new Map();
  function withIdentityLock(key, task) {
    const prev = locks.get(key) || Promise.resolve();
    const run = prev.catch(() => {}).then(task);
    locks.set(key, run);
    run.finally(() => {
      if (locks.get(key) === run) {
        locks.delete(key);
      }
    }).catch(() => {});
    return run;
  }

  const ipHits = new Map();
  function allowByRateLimit(ip) {
    const limit = config.maxRequestsPerMinutePerIp;
    if (!Number.isFinite(limit) || limit <= 0) {
      return true;
    }
    const nowMs = config.now();
    const windowMs = 60 * 1000;
    let entry = ipHits.get(ip);
    if (!entry || nowMs - entry.start >= windowMs) {
      entry = { start: nowMs, count: 0 };
      ipHits.set(ip, entry);
    }
    entry.count += 1;
    if (ipHits.size > 5000) {
      for (const [k, v] of ipHits) {
        if (nowMs - v.start >= windowMs) {
          ipHits.delete(k);
        }
      }
    }
    return entry.count <= limit;
  }

  function logRequest(entry) {
    config.logger.log(JSON.stringify({ ts: new Date(config.now()).toISOString(), service: 'posecoach-relay', ...entry }));
  }

  async function callUpstream({ sport, action, metricsText }) {
    const url = `${config.upstreamBaseUrl}/chat/completions`;
    const userContent = `${metricsText}\n\n${SCHEMA_HINT}`;
    const promptChars = SYSTEM_PROMPT.length + userContent.length;
    let response;
    try {
      const signal = typeof AbortSignal !== 'undefined' && typeof AbortSignal.timeout === 'function'
        ? AbortSignal.timeout(config.upstreamTimeoutMs)
        : undefined;
      response = await config.upstreamFetch(url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Authorization': `Bearer ${config.upstreamApiKey}`
        },
        body: JSON.stringify({
          model: config.upstreamModel,
          messages: [
            { role: 'system', content: SYSTEM_PROMPT },
            { role: 'user', content: userContent }
          ]
        }),
        signal
      });
    } catch (e) {
      const isTimeout = e && (e.name === 'TimeoutError' || e.name === 'AbortError');
      return { ok: false, upstreamStatus: 0, message: isTimeout ? '上游接口超时' : '无法连接上游接口' };
    }

    let text = '';
    try {
      text = await response.text();
    } catch (_e) {
      return { ok: false, upstreamStatus: response.status, message: '读取上游响应失败' };
    }
    if (!response.ok) {
      return { ok: false, upstreamStatus: response.status, message: `上游接口返回 ${response.status}` };
    }
    let payload;
    try {
      payload = JSON.parse(text);
    } catch (_e) {
      return { ok: false, upstreamStatus: response.status, message: '上游返回了无法解析的内容' };
    }
    const content = payload && payload.choices && payload.choices[0] && payload.choices[0].message
      ? payload.choices[0].message.content
      : '';
    const replyText = typeof content === 'string' ? content : '';
    const report = parseReport(replyText);
    if (!report) {
      return { ok: false, upstreamStatus: response.status, message: '模型没有返回可解析的 JSON' };
    }
    // 记录上游返回的 token 用量（若上游未返回则为 null），用于核算每次分析的真实成本。
    let usage = null;
    if (payload && payload.usage && typeof payload.usage === 'object') {
      const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : 0);
      usage = {
        promptTokens: num(payload.usage.prompt_tokens),
        completionTokens: num(payload.usage.completion_tokens),
        totalTokens: num(payload.usage.total_tokens)
      };
    }
    return {
      ok: true,
      upstreamStatus: response.status,
      report,
      model: payload.model || config.upstreamModel,
      sport,
      action,
      usage,
      promptChars,
      replyChars: replyText.length
    };
  }

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url || '/', 'http://127.0.0.1');
    const path = url.pathname.replace(/\/+$/, '') || '/';
    const startedAt = config.now();

    if (req.method === 'GET' && path === '/healthz') {
      sendJson(res, 200, { ok: true, service: 'posecoach-relay', time: new Date(config.now()).toISOString() });
      return;
    }

    if (path !== '/v1/coach' && path !== '/v1/quota') {
      sendJson(res, 404, { error: 'not_found', message: '接口不存在' });
      return;
    }

    if (path === '/v1/coach' && req.method !== 'POST') {
      res.setHeader('Allow', 'POST');
      sendJson(res, 405, { error: 'method_not_allowed', message: '请使用 POST' });
      return;
    }
    if (path === '/v1/quota' && req.method !== 'GET') {
      res.setHeader('Allow', 'GET');
      sendJson(res, 405, { error: 'method_not_allowed', message: '请使用 GET' });
      return;
    }

    const identity = identityFromRequest(req);
    if (!identity.ok) {
      sendJson(res, 400, { error: 'missing_device_id', message: identity.message });
      return;
    }
    const ip = clientIp(req);
    if (!allowByRateLimit(ip)) {
      logRequest({ event: 'rate_limited', status: 429, ms: config.now() - startedAt, user: identity.identity.slice(0, 8) });
      sendJson(res, 429, { error: 'rate_limited', message: '请求过于频繁，请稍后再试' });
      return;
    }

    if (path === '/v1/quota') {
      const quota = store.get(identity.identity);
      logRequest({ event: 'quota', status: 200, ms: config.now() - startedAt, user: identity.identity.slice(0, 8) });
      sendJson(res, 200, { quota });
      return;
    }

    // POST /v1/coach
    let raw;
    try {
      raw = await readJsonBody(req);
    } catch (e) {
      const status = e && Number.isInteger(e.statusCode) ? e.statusCode : 400;
      sendJson(res, status, {
        error: status === 413 ? 'payload_too_large' : 'invalid_json',
        message: status === 413 ? '请求体过大' : '请求体不是合法的 JSON'
      });
      return;
    }
    if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
      sendJson(res, 400, { error: 'invalid_body', message: '请求体必须是 JSON 对象' });
      return;
    }
    const sport = typeof raw.sport === 'string' ? raw.sport.trim() : '';
    const action = typeof raw.action === 'string' ? raw.action.trim() : '';
    const metricsText = typeof raw.metricsText === 'string' ? raw.metricsText : '';
    if (!sport || sport.length > 32 || action.length > 32 || !metricsText.trim() || metricsText.length > 20000) {
      sendJson(res, 400, { error: 'invalid_body', message: 'sport、action、metricsText 不合法' });
      return;
    }

    try {
      const result = await withIdentityLock(identity.identity, async () => {
        const quota = store.get(identity.identity);
        if (quota.remaining <= 0) {
          return {
            status: 429,
            body: { error: 'quota_exhausted', message: '今天的免费 AI 讲解次数已经用完', quota },
            upstreamStatus: undefined
          };
        }
        if (!config.upstreamApiKey) {
          return {
            status: 503,
            body: { error: 'not_configured', message: '服务端还没有配置上游 API Key', quota },
            upstreamStatus: undefined
          };
        }
        const upstream = await callUpstream({ sport, action, metricsText });
        if (!upstream.ok) {
          // 调用失败不扣免费次数。
          return {
            status: 502,
            body: { error: 'upstream_failed', message: upstream.message, quota: store.get(identity.identity) },
            upstreamStatus: upstream.upstreamStatus
          };
        }
        const after = store.consume(identity.identity);
        return {
          status: 200,
          body: { report: upstream.report, quota: after },
          upstreamStatus: upstream.upstreamStatus,
          usage: upstream.usage,
          promptChars: upstream.promptChars,
          replyChars: upstream.replyChars
        };
      });
      logRequest({
        event: 'coach',
        status: result.status,
        upstreamStatus: result.upstreamStatus,
        ms: config.now() - startedAt,
        user: identity.identity.slice(0, 8),
        sport,
        action,
        promptChars: result.promptChars,
        replyChars: result.replyChars,
        usage: result.usage
      });
      sendJson(res, result.status, result.body);
    } catch (e) {
      logRequest({ event: 'coach_error', status: 500, ms: config.now() - startedAt, user: identity.identity.slice(0, 8) });
      sendJson(res, 500, { error: 'internal_error', message: '服务内部错误' });
    }
  });

  return { server, store, config };
}

function loadEnvConfig(env = process.env) {
  const port = Number(env.PORT || 8787);
  if (!Number.isInteger(port) || port <= 0 || port > 65535) {
    throw new Error('PORT 必须是 1 到 65535 的整数');
  }
  const dailyFreeLimit = env.DAILY_FREE_LIMIT === undefined ? DEFAULT_DAILY_FREE_LIMIT : Number(env.DAILY_FREE_LIMIT);
  if (!Number.isInteger(dailyFreeLimit) || dailyFreeLimit <= 0) {
    throw new Error('DAILY_FREE_LIMIT 必须是正整数');
  }
  const maxPerMinute = env.MAX_REQUESTS_PER_MINUTE_PER_IP === undefined ? 30 : Number(env.MAX_REQUESTS_PER_MINUTE_PER_IP);
  if (!Number.isInteger(maxPerMinute) || maxPerMinute < 0) {
    throw new Error('MAX_REQUESTS_PER_MINUTE_PER_IP 必须是非负整数');
  }
  return {
    host: env.HOST || '0.0.0.0',
    port,
    upstreamBaseUrl: env.UPSTREAM_BASE_URL || DEFAULT_UPSTREAM_BASE_URL,
    upstreamApiKey: (env.UPSTREAM_API_KEY || '').trim(),
    upstreamModel: env.UPSTREAM_MODEL || DEFAULT_UPSTREAM_MODEL,
    dailyFreeLimit,
    dataFile: resolve(env.DATA_FILE || './data/quota.json'),
    upstreamTimeoutMs: env.UPSTREAM_TIMEOUT_MS ? Number(env.UPSTREAM_TIMEOUT_MS) : DEFAULT_UPSTREAM_TIMEOUT_MS,
    maxRequestsPerMinutePerIp: maxPerMinute
  };
}

const isMain = process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href;
if (isMain) {
  let cfg;
  try {
    cfg = loadEnvConfig(process.env);
  } catch (e) {
    console.error(`配置错误：${(e && e.message) || e}`);
    process.exit(1);
  }
  if (!cfg.upstreamApiKey) {
    console.error('缺少环境变量 UPSTREAM_API_KEY（厂商 API Key）。示例：');
    console.error('  PowerShell: $env:UPSTREAM_API_KEY="sk-..."; node server.mjs');
    console.error('  Linux:      UPSTREAM_API_KEY=sk-... node server.mjs');
    process.exit(1);
  }
  const { server } = createRelayServer(cfg);
  server.listen(cfg.port, cfg.host, () => {
    console.log(JSON.stringify({
      event: 'listening',
      host: cfg.host,
      port: cfg.port,
      upstreamBaseUrl: cfg.upstreamBaseUrl,
      upstreamModel: cfg.upstreamModel,
      dailyFreeLimit: cfg.dailyFreeLimit,
      dataFile: cfg.dataFile
    }));
  });
  const shutdown = (signal) => {
    console.log(JSON.stringify({ event: 'shutting_down', signal }));
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 3000).unref();
  };
  process.on('SIGINT', () => shutdown('SIGINT'));
  process.on('SIGTERM', () => shutdown('SIGTERM'));
}
