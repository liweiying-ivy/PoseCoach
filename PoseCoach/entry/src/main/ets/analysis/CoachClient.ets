import { http } from '@kit.NetworkKit';
import { AnalysisMetrics, metricsToText } from './PoseMath';

export interface CoachIssue {
  title: string;
  detail: string;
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

const SYSTEM_PROMPT = `你是一名运动姿态教练，服务对象是业余爱好者。
你会收到一份由程序测量得到的数据：视频抽帧后用设备端骨骼点检测算出的二维关节角度、动作事件和提示。
规则：
1. 只能依据给出的数据下结论，不允许编造数据里没有的测量值、挥杆阶段、球速或击球结果。
2. 这些角度是单目画面里的二维夹角，会受拍摄角度影响。结论要写成“从画面看”，不要说成三维测量。
3. 数据不足或人体检出率低时，要明确说无法判断，并把分数压到 60 以下。
4. 用口语化的中文，先说问题，再说为什么重要，最后给一个能马上执行的练习。
5. 只输出 JSON，不要输出其他文字。`;

function buildSchemaHint(): string {
  return `输出 JSON 对象，字段如下：
{"score": 0到100的整数, "summary": "两句话总结", "strengths": ["做得好的点"], "issues": [{"title": "问题", "detail": "依据哪个数据、为什么重要、怎么改", "timeMs": 对应的毫秒时间或-1}], "drills": ["具体练习"], "disclaimer": "一句测量局限性说明"}
issues 最多 4 条，drills 最多 3 条。`;
}

/** 模型不可用时的兜底报告，只复述规则层已经得出的结论。 */
export function fallbackReport(metrics: AnalysisMetrics, summary?: string): CoachReport {
  const issues: CoachIssue[] = [];
  for (const n of metrics.notes) {
    issues.push({ title: '需要注意', detail: n, timeMs: -1 });
  }
  return {
    score: metrics.detectedRatio < 0.6 ? 40 : 60,
    summary: summary ?? '本次只给出设备端测量结果，没有生成个性化讲解。',
    strengths: metrics.events.length > 0 ? [`检测到 ${metrics.events.length} 个动作事件`] : [],
    issues,
    drills: ['重新拍摄一段全身入镜、镜头固定的视频后再分析一次。'],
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
    obj.score = Math.max(0, Math.min(100, Math.round(obj.score)));
    obj.strengths = obj.strengths ?? [];
    obj.drills = obj.drills ?? [];
    obj.disclaimer = obj.disclaimer ?? '';
    return obj;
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
  const limit = typeof raw.limit === 'number' && raw.limit > 0 ? Math.floor(raw.limit) : 1;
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
        report: payload.report,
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
