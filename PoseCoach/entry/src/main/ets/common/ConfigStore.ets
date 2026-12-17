import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { ThemeMode, normalizeTheme } from './Theme';
import { fetchRelayQuota, RelayQuota } from '../analysis/CoachClient';

const STORE = 'pose_coach_prefs';
const KEY_API_KEY = 'api_key';
const KEY_BASE_URL = 'base_url';
const KEY_MODEL = 'model';
const KEY_THEME = 'theme';
const KEY_FREE_DATE = 'free_quota_date';
const KEY_FREE_USED = 'free_quota_used';
const KEY_FREE_LIMIT = 'free_quota_limit';
const KEY_DEVICE_ID = 'device_id';

export interface AppConfig {
  apiKey: string;
  baseUrl: string;
  model: string;
}

export interface FreeQuota {
  /** 本地日期 yyyy-MM-dd。 */
  date: string;
  used: number;
  limit: number;
  remaining: number;
}

/** rawfile/coach_default.json 的结构。 */
interface BuiltinFile {
  /** 我们自己的中转服务地址；非空时上架版走中转，内置 Key 不再需要。 */
  relayUrl?: string;
  /** 本地调试直连时的上游地址（relayUrl 为空时使用）。 */
  baseUrl?: string;
  model?: string;
  /** 本地调试直连时的内置 Key（配置了 relayUrl 后忽略）。 */
  apiKey?: string;
}

export interface BuiltinCoachConfig {
  relayUrl: string;
  baseUrl: string;
  model: string;
  apiKey: string;
}

const DEFAULT_BASE_URL = 'https://qweapi.com/v1';
const DEFAULT_MODEL = 'gpt-5.6-sol';
/** 内置教练每天免费分析的视频数。 */
export const FREE_DAILY_LIMIT = 1;

export class ConfigStore {
  private static pref: preferences.Preferences | null = null;
  /** 内置教练配置，来自 rawfile/coach_default.json；读不到时 apiKey/relayUrl 为空。 */
  private static builtin: BuiltinCoachConfig = {
    relayUrl: '', baseUrl: DEFAULT_BASE_URL, model: DEFAULT_MODEL, apiKey: ''
  };
  private static builtinLoaded: boolean = false;

  static async init(context: common.Context): Promise<void> {
    if (!ConfigStore.pref) {
      ConfigStore.pref = await preferences.getPreferences(context, STORE);
    }
    if (!ConfigStore.builtinLoaded) {
      ConfigStore.builtinLoaded = true;
      try {
        const raw = await context.resourceManager.getRawFileContent('coach_default.json');
        const text = util.TextDecoder.create('utf-8').decodeToString(raw);
        const obj = JSON.parse(text) as BuiltinFile;
        ConfigStore.builtin = {
          relayUrl: (obj.relayUrl ?? '').trim().replace(/\/+$/, ''),
          baseUrl: (obj.baseUrl ?? DEFAULT_BASE_URL).trim() || DEFAULT_BASE_URL,
          model: (obj.model ?? DEFAULT_MODEL).trim() || DEFAULT_MODEL,
          apiKey: (obj.apiKey ?? '').trim()
        };
      } catch (e) {
        console.error(`PoseCoach builtin coach config missing: ${(e as Error).message}`);
      }
    }
  }

  /**
   * 内置教练配置：
   * - relayUrl 非空：走我们自己的中转服务，每日免费次数由服务端统计，安装包里没有厂商 Key；
   * - relayUrl 为空：退回本地调试直连（apiKey 在 rawfile 里，仅用于调测，不要用于上架包）。
   */
  static builtinConfig(): BuiltinCoachConfig {
    return ConfigStore.builtin;
  }

  static async load(): Promise<AppConfig> {
    const p = ConfigStore.pref;
    if (!p) {
      return { apiKey: '', baseUrl: DEFAULT_BASE_URL, model: DEFAULT_MODEL };
    }
    const apiKey = await p.get(KEY_API_KEY, '') as string;
    const baseUrl = await p.get(KEY_BASE_URL, DEFAULT_BASE_URL) as string;
    const model = await p.get(KEY_MODEL, DEFAULT_MODEL) as string;
    return { apiKey, baseUrl, model };
  }

  static async save(config: AppConfig): Promise<void> {
    const p = ConfigStore.pref;
    if (!p) {
      return;
    }
    await p.put(KEY_API_KEY, config.apiKey.trim());
    await p.put(KEY_BASE_URL, config.baseUrl.trim() || DEFAULT_BASE_URL);
    await p.put(KEY_MODEL, config.model.trim() || DEFAULT_MODEL);
    await p.flush();
  }

  static async loadTheme(): Promise<ThemeMode> {
    const p = ConfigStore.pref;
    if (!p) {
      return 'system';
    }
    return normalizeTheme(await p.get(KEY_THEME, 'system') as string);
  }

  static async saveTheme(mode: ThemeMode): Promise<void> {
    const p = ConfigStore.pref;
    if (!p) {
      return;
    }
    await p.put(KEY_THEME, mode);
    await p.flush();
  }

  /** 匿名安装标识：首次生成随机 UUID 并保存在本机，用于中转服务按天统计免费次数。 */
  static async deviceId(): Promise<string> {
    const p = ConfigStore.pref;
    if (!p) {
      return '';
    }
    let id = await p.get(KEY_DEVICE_ID, '') as string;
    if (id.length < 8) {
      id = util.generateRandomUUID(false);
      await p.put(KEY_DEVICE_ID, id);
      await p.flush();
    }
    return id;
  }

  /** 本地日期，作为免费次数的计算依据。 */
  static todayKey(): string {
    const d = new Date();
    const p = (n: number): string => n.toString().padStart(2, '0');
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
  }

  /** 内置教练的每日免费额度（跨天自动重置；中转模式下缓存服务端返回值用于界面展示）。 */
  static async getFreeQuota(): Promise<FreeQuota> {
    const today = ConfigStore.todayKey();
    const p = ConfigStore.pref;
    let used = 0;
    let limit = FREE_DAILY_LIMIT;
    if (p) {
      const savedDate = await p.get(KEY_FREE_DATE, '') as string;
      const savedLimit = await p.get(KEY_FREE_LIMIT, FREE_DAILY_LIMIT) as number;
      if (typeof savedLimit === 'number' && savedLimit > 0) {
        limit = Math.floor(savedLimit);
      }
      if (savedDate === today) {
        const savedUsed = await p.get(KEY_FREE_USED, 0) as number;
        if (typeof savedUsed === 'number' && savedUsed > 0) {
          used = Math.floor(savedUsed);
        }
      }
    }
    if (used > limit) {
      used = limit;
    }
    return {
      date: today,
      used: used,
      limit: limit,
      remaining: Math.max(0, limit - used)
    };
  }

  /** 直连调试模式下，内置教练调用成功后扣一次当日免费额度。 */
  static async consumeFreeQuota(): Promise<void> {
    const p = ConfigStore.pref;
    if (!p) {
      return;
    }
    const q = await ConfigStore.getFreeQuota();
    if (q.remaining <= 0) {
      return;
    }
    await p.put(KEY_FREE_DATE, q.date);
    await p.put(KEY_FREE_USED, q.used + 1);
    await p.put(KEY_FREE_LIMIT, q.limit);
    await p.flush();
  }

  /** 用中转服务返回的额度刷新本机缓存（仅用于界面展示，实际扣减以服务端为准）。 */
  static async saveServerQuota(quota: RelayQuota): Promise<void> {
    const p = ConfigStore.pref;
    if (!p) {
      return;
    }
    const today = ConfigStore.todayKey();
    const limit = typeof quota.limit === 'number' && quota.limit > 0 ? Math.floor(quota.limit) : FREE_DAILY_LIMIT;
    const rawUsed = typeof quota.used === 'number' && quota.used > 0 ? Math.floor(quota.used) : 0;
    const used = Math.min(limit, rawUsed);
    await p.put(KEY_FREE_DATE, today);
    await p.put(KEY_FREE_USED, used);
    await p.put(KEY_FREE_LIMIT, limit);
    await p.flush();
  }

  /**
   * 读取当前免费额度：
   * - 用户填了自己的 Key：额度无关，直接返回本地值；
   * - 未填 Key 且配置了 relayUrl：向中转服务查询并刷新本机缓存，失败时回退本地缓存；
   * - 未配置 relayUrl（本地直连调试）：使用本地计数。
   */
  static async refreshFreeQuota(): Promise<FreeQuota> {
    const local = await ConfigStore.getFreeQuota();
    const builtin = ConfigStore.builtin;
    if (builtin.relayUrl.length === 0) {
      return local;
    }
    const config = await ConfigStore.load();
    if (config.apiKey.length > 0) {
      return local;
    }
    const id = await ConfigStore.deviceId();
    if (id.length === 0) {
      return local;
    }
    const remote = await fetchRelayQuota(builtin.relayUrl, id);
    if (!remote) {
      return local;
    }
    await ConfigStore.saveServerQuota(remote);
    return await ConfigStore.getFreeQuota();
  }
}
