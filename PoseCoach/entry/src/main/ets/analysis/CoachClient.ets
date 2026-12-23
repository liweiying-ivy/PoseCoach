import { http } from '@kit.NetworkKit';
import { AnalysisMetrics, metricsToText } from './PoseMath';

export interface CoachIssue {
  title: string;
  /** V2：一句问题，最多约 30 字。 */
  problem: string;
  /** V2：一句纠正建议，最多约 30 字。 */
  fix: string;
  /** 旧版合并说明，保留用于详情与兼容旧报告。 */
  detail: string;
  /** V2：需要重点圈出的关节名称，最多 3 个。 */
  joints: string[];
  timeMs: number;
}

export interface CoachReport {
  score: number;
  summary: string;
  strengths: string[];
  issues: CoachIssue[];
  drills: string[];
  disclaimer: string;
}

export interface ProblemFix {
  problem: string;
  fix: string;
}

const DEFAULT_FREE_LIMIT = 5;

export const CLIENT_JOINT_NAMES: string[] = [
  '鼻子', '左眼', '右眼', '左耳', '右耳',
  '左肩', '右肩', '左肘', '右肘', '左腕', '右腕',
  '左髋', '右髋', '左膝', '右膝', '左踝', '右踝',
  '躯干'
];

function buildJointAliases(): Map<string, string[]> {
  const map = new Map<string, string[]>();
  map.set('双膝', ['左膝', '右膝']);
  map.set('膝盖', ['左膝', '右膝']);
  map.set('双肘', ['左肘', '右肘']);
  map.set('手肘', ['左肘', '右肘']);
  map.set('双肩', ['左肩', '右肩']);
  map.set('双髋', ['左髋', '右髋']);
  map.set('双踝', ['左踝', '右踝']);
  map.set('双腕', ['左腕', '右腕']);
  map.set('腰', ['躯干']);
  map.set('脊柱', ['躯干']);
  return map;
}

const JOINT_ALIASES: Map<string, string[]> = buildJointAliases();

const SYSTEM_PROMPT = `你是一名运动姿态教练，服务对象是业余爱好者。
你会收到一份由程序测量得到的数据：视频抽帧后用设备端骨骼点检测算出的二维关节角度、动作事件和提示。
规则：
1. 只能依据给出的数据下结论，不允许编造数据里没有的测量值、挥杆阶段、球速或击球结果。
2. 这些角度是单目画面里的二维夹角，会受拍摄角度影响。结论要写成“从画面看”，不要说成三维测量。
3. 数据不足或人体检出率低时，要明确说无法判断，并把分数压到 60 以下。
4. 面向手机一眼看完：每次只讲最重要的一处问题，按重要程度排序；problem 用一句短句说清哪里不对，fix 用一句短句说清下一次怎么做，不写长段落。
5. joints 填写画面中需要重点关注的关节，供界面圈出；没有明确部位时给空数组。
6. 只输出 JSON，不要输出其他文字。`;

function buildSchemaHint(): string {
  return `输出 JSON 对象，字段如下：
{"score": 0到100的整数, "summary": "一句总结，不超过30字", "strengths": ["最多2条，每条不超过20字"], "issues": [{"title": "部位或要点，6字以内", "problem": "一句问题，不超过30字", "fix": "一句纠正建议，不超过30字", "detail": "把问题和建议合并成两句，供详情展示", "joints": ["左膝"], "timeMs": 对应的毫秒时间或-1}], "drills": ["最多1条具体练习，不超过40字"], "disclaimer": "一句测量局限性说明"}
issues 最多 3 条，按重要程度排序。joints 只能从这些名称里选，最多 3 个：鼻子、左眼、右眼、左耳、右耳、左肩、右肩、左肘、右肘、左腕、右腕、左髋、右髋、左膝、右膝、左踝、右踝、躯干。`;
}

function clipText(value: string, maxLength: number): string {
  const text = (value ?? '').trim();
  return text.length > maxLength ? text.substring(0, maxLength) : text;
}

/** 把“问题。建议。”合并句拆成短句，兼容旧版报告和只返回 detail 的模型。 */
export function splitIssueText(detail: string): ProblemFix {
  const text = clipText(detail, 400);
  if (text.length === 0) {
    return { problem: '', fix: '' };
  }
  const match = text.match(/^([^。！？!?]+[。！？!?]?)([\s\S]*)$/);
  if (match === null || match.length < 3) {
    return { problem: text, fix: '' };
  }
  const first = match[1].trim();
  const rest = match[2].trim();
  if (rest.length > 0) {
    return { problem: first, fix: rest };
  }
  const idx = text.indexOf('，');
  if (idx > 0 && idx < text.length - 1) {
    return { problem: text.substring(0, idx + 1), fix: text.substring(idx + 1) };
  }
  return { problem: text, fix: '' };
}

export function normalizeJoints(raw: string[]): string[] {
  const out: string[] = [];
  if (!Array.isArray(raw)) {
    return out;
  }
  for (const item of raw) {
    if (typeof item !== 'string') {
      continue;
    }
    const name = item.trim();
    let expanded: string[] = [];
    if (CLIENT_JOINT_NAMES.indexOf(name) >= 0) {
      expanded = [name];
    } else {
      const alias = JOINT_ALIASES.get(name);
      if (alias !== undefined) {
        expanded = alias;
      }
    }
    for (const joint of expanded) {
      if (out.indexOf(joint) < 0 && out.length < 3) {
        out.push(joint);
      }
    }
  }
  return out;
}

/** 统一新旧报告的 issue 字段，旧记录缺少 problem/fix/joints 时自动补齐。 */
export function normalizeIssue(raw: CoachIssue): CoachIssue {
  const title = typeof raw.title === 'string' && raw.title.trim().length > 0 ? clipText(raw.title, 40) : '需要注意';
  const rawDetail = typeof raw.detail === 'string' ? clipText(raw.detail, 400) : '';
  let problem = typeof raw.problem === 'string' ? clipText(raw.problem, 120) : '';
  let fix = typeof raw.fix === 'string' ? clipText(raw.fix, 120) : '';
  if (problem.length === 0 && fix.length === 0) {
    const split = splitIssueText(rawDetail);
    problem = clipText(split.problem, 120);
    fix = clipText(split.fix, 120);
  }
  const detail = rawDetail.length > 0 ? rawDetail : `${problem} ${fix}`.trim();
  const joints = Array.isArray(raw.joints) ? normalizeJoints(raw.joints) : [];
  const timeMs = typeof raw.timeMs === 'number' && Number.isFinite(raw.timeMs) ? raw.timeMs : -1;
  return { title, problem, fix, detail, joints, timeMs };
}

export function normalizeReport(raw: CoachReport): CoachReport {
  const issues: CoachIssue[] = [];
  if (Array.isArray(raw.issues)) {
    for (const item of raw.issues) {
      if (item !== null && item !== undefined) {
        issues.push(normalizeIssue(item));
      }
    }
  }
  return {
    score: typeof raw.score === 'number' && Number.isFinite(raw.score) ? Math.max(0, Math.min(100, Math.round(raw.score))) : 0,
    summary: typeof raw.summary === 'string' ? raw.summary : '',
    strengths: Array.isArray(raw.strengths) ? raw.strengths.filter((x: string) => typeof x === 'string') : [],
    issues: issues,
    drills: Array.isArray(raw.drills) ? raw.drills.filter((x: string) => typeof x === 'string') : [],
    disclaimer: typeof raw.disclaimer === 'string' ? raw.disclaimer : ''
  };
}

function titleForNote(note: string): string {
  if (note.indexOf('检出') >= 0 || note.indexOf('重拍') >= 0) {
    return '画面不清';
  }
  if (note.indexOf('肘角') >= 0) {
    return '手臂太直';
  }
  if (note.indexOf('下蹲') >= 0) {
    return '下蹲偏浅';
  }
  if (note.indexOf('膝角') >= 0) {
    return '屈膝不足';
  }
  if (note.indexOf('重复') >= 0 || note.indexOf('挥拍峰值') >= 0) {
    return '动作不完整';
  }
  return '动作要点';
}

function fixForNote(note: string): string {
  if (note.indexOf('检出') >= 0 || note.indexOf('重拍') >= 0) {
    return '让人物全身入镜、镜头固定后重拍。';
  }
  if (note.indexOf('肘角') >= 0) {
    return '挥杆时让手臂自然弯曲，别绷直。';
  }
  if (note.indexOf('下蹲') >= 0) {
    return '下蹲再深一点，让大腿接近水平。';
  }
  if (note.indexOf('膝角') >= 0) {
    return '屈膝下沉，让下肢参与发力。';
  }
  if (note.indexOf('重复') >= 0 || note.indexOf('挥拍峰值') >= 0) {
    return '放慢动作，把每次动作做完整。';
  }
  return '放慢动作，对照标准动作再练一次。';
}

/** 模型不可用时的兜底报告，只复述规则层已经得出的结论。 */
export function fallbackReport(metrics: AnalysisMetrics, summary?: string): CoachReport {
  const issues: CoachIssue[] = [];
  for (const n of metrics.notes) {
    const problem = clipText(n, 120);
    const fix = fixForNote(n);
    issues.push({
      title: titleForNote(n),
      problem: problem,
      fix: fix,
      detail: `${problem} ${fix}`,
      joints: [],
      timeMs: -1
    });
  }
  return {
    score: metrics.detectedRatio < 0.6 ? 40 : 60,
    summary: summary ?? '本次只给出设备端测量结果，没有生成个性化讲解。',
    strengths: metrics.events.length > 0 ? [`检测到 ${metrics.events.length} 个动作事件`] : [],
    issues: issues,
    drills: metrics.detectedRatio < 0.6 ? ['重拍一段全身入镜、镜头固定的视频。'] : ['放慢动作，对照标准动作练习。'],
    disclaimer: '角度来自单目二维骨骼点，受拍摄角度影响，不能替代教练现场指导。'
  };
}

function parseReport(text: string): CoachReport | null {
  const start = text.indexOf('{');
  const end = text.lastIndexOf('}');
  if (start < 0 || end <= start) {
    return null;
  }
  try {
    const obj = JSON.parse(text.substring(start, end + 1)) as CoachReport;
    if (typeof obj.score !== 'number' || typeof obj.summary !== 'string' || !Array.isArray(obj.issues)) {
      return null;
    }
    return normalizeReport(obj);
  } catch (_e) {
    return null;
  }
}

interface ChatMessage {
  role: string;
  content: string;
}

interface ChatBody {
  model: string;
  messages: ChatMessage[];
}

/** 中转服务返回的当日免费额度。 */
export interface RelayQuota {
  date: string;
  used: number;
  limit: number;
  remaining: number;
}

interface RelayCoachRequest {
  sport: string;
  action: string;
  metricsText: string;
}

interface RelayCoachResponse {
  report?: CoachReport;
  quota?: RelayQuota;
  error?: string;
  message?: string;
}

interface RelayQuotaResponse {
  quota?: RelayQuota;
  error?: string;
  message?: string;
}

/**
 * 中转教练调用结果：
 * - ok：拿到报告，quota 为服务端扣减后的额度；
 * - quota_exhausted：今日免费次数已用完，quota.remaining 为 0；
 * - error：网络或服务端出错，message 可直接展示给用户。
 */
export interface RelayResult {
  status: 'ok' | 'quota_exhausted' | 'error';
  report: CoachReport | null;
  quota: RelayQuota | null;
  message: string;
}

function normalizeRelayQuota(raw: RelayQuota | undefined): RelayQuota | null {
  if (!raw) {
    return null;
  }
  const used = typeof raw.used === 'number' && raw.used > 0 ? Math.floor(raw.used) : 0;
  const limit = typeof raw.limit === 'number' && raw.limit > 0 ? Math.floor(raw.limit) : DEFAULT_FREE_LIMIT;
  const remaining = typeof raw.remaining === 'number' ? Math.floor(raw.remaining) : Math.max(0, limit - used);
  const date = typeof raw.date === 'string' ? raw.date : '';
  return { date, used, limit, remaining };
}

/**
 * 通过我们自己的中转服务生成教练报告（内置教练，免费额度由服务端统计）。
 * 客户端只发送运动类型、动作和测量文本；上游 Key、提示词和模型都在服务端。
 */
export async function requestRelayCoaching(relayUrl: string, deviceId: string, sport: string, action: string,
  metricsText: string): Promise<RelayResult> {
  const url = `${relayUrl.replace(/\/+$/, '')}/v1/coach`;
  const body: RelayCoachRequest = { sport, action, metricsText };
  const client = http.createHttp();
  try {
    const response = await client.request(url, {
      method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/json', 'X-Device-Id': deviceId },
      extraData: JSON.stringify(body),
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000,
      readTimeout: 110000
    });
    const code = response.responseCode;
    let payload: RelayCoachResponse | null = null;
    try {
      payload = JSON.parse(String(response.result)) as RelayCoachResponse;
    } catch (_e) {
      payload = null;
    }
    if (code === 200 && payload && payload.report) {
      return {
        status: 'ok',
        report: normalizeReport(payload.report),
        quota: normalizeRelayQuota(payload.quota),
        message: ''
      };
    }
    if (code === 429 && payload && payload.error === 'quota_exhausted') {
      return {
        status: 'quota_exhausted',
        report: null,
        quota: normalizeRelayQuota(payload.quota),
        message: payload.message ?? '今天的免费 AI 讲解次数已经用完'
      };
    }
    const msg = payload && payload.message ? payload.message : `中转服务返回 ${code}`;
    return {
      status: 'error',
      report: null,
      quota: normalizeRelayQuota(payload ? payload.quota : undefined),
      message: msg
    };
  } catch (e) {
    return {
      status: 'error',
      report: null,
      quota: null,
      message: (e as Error).message ?? '网络错误'
    };
  } finally {
    client.destroy();
  }
}

/** 查询中转服务上的当日免费额度；失败（离线等）返回 null，由调用方回退本地缓存。 */
export async function fetchRelayQuota(relayUrl: string, deviceId: string): Promise<RelayQuota | null> {
  const url = `${relayUrl.replace(/\/+$/, '')}/v1/quota`;
  const client = http.createHttp();
  try {
    const response = await client.request(url, {
      method: http.RequestMethod.GET,
      header: { 'X-Device-Id': deviceId },
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 4000,
      readTimeout: 5000
    });
    if (response.responseCode !== 200) {
      return null;
    }
    const payload = JSON.parse(String(response.result)) as RelayQuotaResponse;
    return normalizeRelayQuota(payload.quota);
  } catch (_e) {
    return null;
  } finally {
    client.destroy();
  }
}

/**
 * 调用 OpenAI 兼容的 chat completions 接口。
 * baseUrl 例：https://qweapi.com/v1
 */
export async function requestCoaching(baseUrl: string, apiKey: string, model: string, sport: string, action: string,
  metrics: AnalysisMetrics): Promise<CoachReport> {
  const url = `${baseUrl.replace(/\/$/, '')}/chat/completions`;
  const body: ChatBody = {
    model: model,
    messages: [
      { role: 'system', content: SYSTEM_PROMPT },
      { role: 'user', content: `${metricsToText(sport, action, metrics)}\n\n${buildSchemaHint()}` }
    ]
  };
  const client = http.createHttp();
  try {
    const response = await client.request(url, {
      method: http.RequestMethod.POST,
      header: { 'Content-Type': 'application/json', 'Authorization': `Bearer ${apiKey}` },
      extraData: JSON.stringify(body),
      expectDataType: http.HttpDataType.STRING,
      connectTimeout: 15000,
      readTimeout: 90000
    });
    if (response.responseCode !== 200) {
      throw new Error(`接口返回 ${response.responseCode}: ${String(response.result).substring(0, 300)}`);
    }
    const payload = JSON.parse(String(response.result)) as Record<string, Object>;
    const choices = payload['choices'] as Object[];
    const message = (choices[0] as Record<string, Object>)['message'] as Record<string, Object>;
    const content = String(message['content']);
    const report = parseReport(content);
    if (!report) {
      throw new Error('模型没有返回可解析的 JSON');
    }
    return report;
  } finally {
    client.destroy();
  }
}
