/** 17 个人体关键点，顺序与 Core Vision Kit 的 SkeletonPointType 一致（COCO-17）。 */
export const POINT_NAMES: string[] = [
  '鼻子', '左眼', '右眼', '左耳', '右耳',
  '左肩', '右肩', '左肘', '右肘', '左腕', '右腕',
  '左髋', '右髋', '左膝', '右膝', '左踝', '右踝'
];

export const NOSE = 0;
export const LEFT_SHOULDER = 5;
export const RIGHT_SHOULDER = 6;
export const LEFT_ELBOW = 7;
export const RIGHT_ELBOW = 8;
export const LEFT_WRIST = 9;
export const RIGHT_WRIST = 10;
export const LEFT_HIP = 11;
export const RIGHT_HIP = 12;
export const LEFT_KNEE = 13;
export const RIGHT_KNEE = 14;
export const LEFT_ANKLE = 15;
export const RIGHT_ANKLE = 16;

export interface Point {
  x: number;
  y: number;
  score: number;
}

export interface FramePose {
  timeMs: number;
  points: Point[];
  score: number;
}

export interface AngleStat {
  name: string;
  min: number;
  max: number;
  mean: number;
  /** 采样中角度最小值出现的时刻，毫秒。 */
  atMinMs: number;
}

export interface MotionEvent {
  timeMs: number;
  label: string;
  detail: string;
}

export interface AnalysisMetrics {
  frameCount: number;
  durationMs: number;
  detectedRatio: number;
  angles: AngleStat[];
  events: MotionEvent[];
  notes: string[];
}

const CONFIDENCE_MIN = 0.3;

function valid(p: Point | undefined): boolean {
  return p !== undefined && p.score >= CONFIDENCE_MIN;
}

/** 计算 b 点处的夹角，单位度。任一点置信度不足返回 -1。 */
export function jointAngle(a: Point, b: Point, c: Point): number {
  if (!valid(a) || !valid(b) || !valid(c)) {
    return -1;
  }
  const abx = a.x - b.x;
  const aby = a.y - b.y;
  const cbx = c.x - b.x;
  const cby = c.y - b.y;
  const mag1 = Math.sqrt(abx * abx + aby * aby);
  const mag2 = Math.sqrt(cbx * cbx + cby * cby);
  if (mag1 === 0 || mag2 === 0) {
    return -1;
  }
  const cos = Math.max(-1, Math.min(1, (abx * cbx + aby * cby) / (mag1 * mag2)));
  return Math.acos(cos) * 180 / Math.PI;
}

function dist(a: Point, b: Point): number {
  return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

interface AngleDef {
  name: string;
  /** 三个关键点下标，角度取中间点。 */
  a: number;
  b: number;
  c: number;
}

interface Series {
  values: number[];
  times: number[];
}

const ANGLE_DEFS: AngleDef[] = [
  { name: '左肘角', a: LEFT_SHOULDER, b: LEFT_ELBOW, c: LEFT_WRIST },
  { name: '右肘角', a: RIGHT_SHOULDER, b: RIGHT_ELBOW, c: RIGHT_WRIST },
  { name: '左膝角', a: LEFT_HIP, b: LEFT_KNEE, c: LEFT_ANKLE },
  { name: '右膝角', a: RIGHT_HIP, b: RIGHT_KNEE, c: RIGHT_ANKLE },
  { name: '左肩角', a: LEFT_ELBOW, b: LEFT_SHOULDER, c: LEFT_HIP },
  { name: '右肩角', a: RIGHT_ELBOW, b: RIGHT_SHOULDER, c: RIGHT_HIP },
  { name: '左髋角', a: LEFT_SHOULDER, b: LEFT_HIP, c: LEFT_KNEE },
  { name: '右髋角', a: RIGHT_SHOULDER, b: RIGHT_HIP, c: RIGHT_KNEE }
];

function statOf(name: string, samples: number[], times: number[]): AngleStat | null {
  if (samples.length === 0) {
    return null;
  }
  let min = samples[0];
  let max = samples[0];
  let sum = 0;
  let atMin = times[0];
  for (let i = 0; i < samples.length; i++) {
    sum += samples[i];
    if (samples[i] < min) {
      min = samples[i];
      atMin = times[i];
    }
    if (samples[i] > max) {
      max = samples[i];
    }
  }
  return { name: name, min: Math.round(min), max: Math.round(max), mean: Math.round(sum / samples.length), atMinMs: atMin };
}

/** 判断画面中哪一侧肢体运动幅度更大，分析以该侧为主。返回 'left' 或 'right'。 */
function dominantSide(frames: FramePose[]): string {
  let leftTravel = 0;
  let rightTravel = 0;
  let prevLeft: Point | null = null;
  let prevRight: Point | null = null;
  for (const f of frames) {
    const lw = f.points[LEFT_WRIST];
    const rw = f.points[RIGHT_WRIST];
    if (valid(lw)) {
      if (prevLeft) {
        leftTravel += dist(prevLeft, lw);
      }
      prevLeft = lw;
    }
    if (valid(rw)) {
      if (prevRight) {
        rightTravel += dist(prevRight, rw);
      }
      prevRight = rw;
    }
  }
  return leftTravel >= rightTravel ? 'left' : 'right';
}

function speedSeries(frames: FramePose[], idx: number): number[] {
  const speeds: number[] = [];
  for (let i = 1; i < frames.length; i++) {
    const a = frames[i - 1].points[idx];
    const b = frames[i].points[idx];
    const dt = frames[i].timeMs - frames[i - 1].timeMs;
    if (valid(a) && valid(b) && dt > 0) {
      speeds.push(dist(a, b) / dt);
    } else {
      speeds.push(0);
    }
  }
  return speeds;
}

/** 平滑后找局部极大值，间隔至少 minGapMs。 */
function findPeaks(frames: FramePose[], speeds: number[], minGapMs: number, factor: number): number[] {
  if (speeds.length < 3) {
    return [];
  }
  const smooth: number[] = [];
  for (let i = 0; i < speeds.length; i++) {
    const a = speeds[Math.max(0, i - 1)];
    const b = speeds[i];
    const c = speeds[Math.min(speeds.length - 1, i + 1)];
    smooth.push((a + b + c) / 3);
  }
  let sum = 0;
  for (const v of smooth) {
    sum += v;
  }
  const threshold = (sum / smooth.length) * factor;
  const peaks: number[] = [];
  let lastMs = -1e9;
  for (let i = 1; i < smooth.length - 1; i++) {
    if (smooth[i] > smooth[i - 1] && smooth[i] >= smooth[i + 1] && smooth[i] > threshold) {
      const t = frames[i + 1].timeMs;
      if (t - lastMs >= minGapMs) {
        peaks.push(t);
        lastMs = t;
      }
    }
  }
  return peaks;
}

/** 关节角曲线的局部极小值，用于数重复动作。 */
function findValleys(frames: FramePose[], values: number[], times: number[], minGapMs: number): number[] {
  if (values.length < 5) {
    return [];
  }
  let min = values[0];
  let max = values[0];
  for (const v of values) {
    min = Math.min(min, v);
    max = Math.max(max, v);
  }
  const threshold = min + (max - min) * 0.45;
  const valleys: number[] = [];
  let lastMs = -1e9;
  for (let i = 2; i < values.length - 2; i++) {
    if (values[i] <= values[i - 1] && values[i] <= values[i + 1] && values[i] < threshold &&
      values[i] <= values[i - 2] && values[i] <= values[i + 2]) {
      if (times[i] - lastMs >= minGapMs) {
        valleys.push(times[i]);
        lastMs = times[i];
      }
    }
  }
  return valleys;
}

function seriesOf(frames: FramePose[], def: AngleDef): Series {
  const values: number[] = [];
  const times: number[] = [];
  for (const f of frames) {
    const a = jointAngle(f.points[def.a], f.points[def.b], f.points[def.c]);
    if (a >= 0) {
      values.push(a);
      times.push(f.timeMs);
    }
  }
  return { values: values, times: times };
}

function fmtTime(ms: number): string {
  const s = Math.floor(ms / 1000);
  return `${Math.floor(s / 60)}:${(s % 60).toString().padStart(2, '0')}`;
}

/**
 * 规则分析层：把关键点序列变成可核对的数字。
 * 大模型只负责解释这些数字，不参与测量。
 */
export function analyzeMotion(sport: string, action: string, frames: FramePose[]): AnalysisMetrics {
  const notes: string[] = [];
  let detected = 0;
  for (const f of frames) {
    if (f.score >= 0.3 && f.points.length >= 17) {
      detected++;
    }
  }
  const ratio = frames.length === 0 ? 0 : detected / frames.length;
  if (ratio < 0.6) {
    notes.push(`仅 ${Math.round(ratio * 100)}% 的抽帧检测到完整人体，建议重拍：人物居中、全身入镜、光线充足、镜头固定。`);
  }

  const side = dominantSide(frames);
  const sideText = side === 'left' ? '左' : '右';
  const angles: AngleStat[] = [];
  const seriesCache = new Map<string, Series>();
  for (const def of ANGLE_DEFS) {
    const series = seriesOf(frames, def);
    seriesCache.set(def.name, series);
    const stat = statOf(def.name, series.values, series.times);
    if (stat) {
      angles.push(stat);
    }
  }

  const events: MotionEvent[] = [];
  const durationMs = frames.length > 1 ? frames[frames.length - 1].timeMs - frames[0].timeMs : 0;

  if (sport === 'golf' || sport === 'tennis') {
    const wrist = side === 'left' ? LEFT_WRIST : RIGHT_WRIST;
    const speeds = speedSeries(frames, wrist);
    const peaks = findPeaks(frames, speeds, 1200, 1.8);
    if (peaks.length === 0) {
      notes.push('没有检测到明显的挥拍峰值，可能是动作幅度太小，或抽帧太稀。');
    }
    peaks.forEach((t, i) => {
      events.push({ timeMs: t, label: sport === 'golf' ? `第 ${i + 1} 次挥杆` : `第 ${i + 1} 次挥拍`, detail: fmtTime(t) });
    });
    const elbow = angles.find(a => a.name === `${sideText}肘角`);
    const knee = angles.find(a => a.name === `${sideText}膝角`);
    if (elbow && elbow.min > 150) {
      notes.push(`${sideText}肘角最小仍有 ${elbow.min}°，手臂在动作中几乎没有弯曲，发力链可能偏短。`);
    }
    if (knee && knee.min > 165) {
      notes.push(`${sideText}膝角始终大于 ${knee.min - 5}°，下肢几乎没有屈伸，重心转移不明显。`);
    }
  } else {
    const repDef = action === 'pullup' ?
      ANGLE_DEFS.find(d => d.name === `${sideText}肘角`) :
      ANGLE_DEFS.find(d => d.name === `${sideText}膝角`);
    if (repDef) {
      const cached = seriesCache.get(repDef.name);
      const series: Series = cached !== undefined ? cached : { values: [], times: [] };
      const valleys = findValleys(frames, series.values, series.times, 700);
      valleys.forEach((t, i) => {
        const label = action === 'pullup' ? `第 ${i + 1} 次上拉` : `第 ${i + 1} 次重复`;
        events.push({ timeMs: t, label, detail: fmtTime(t) });
      });
      if (valleys.length === 0) {
        notes.push('没有检测到完整的重复次数，确认人物全身入镜且动作幅度足够。');
      }
    }
    const knee = angles.find(a => a.name === `${sideText}膝角`);
    if (action === 'squat' && knee && knee.min > 120) {
      notes.push(`下蹲最深处${sideText}膝角约 ${knee.min}°，下蹲深度偏浅（参考深度深蹲膝角通常低于 100°）。`);
    }
  }

  const trunk = trunkLean(frames);
  if (trunk) {
    angles.push(trunk);
  }

  return { frameCount: frames.length, durationMs, detectedRatio: ratio, angles, events, notes };
}

/** 躯干相对垂直方向的前倾角：肩中点到髋中点连线与竖直方向的夹角。 */
function trunkLean(frames: FramePose[]): AngleStat | null {
  const values: number[] = [];
  const times: number[] = [];
  for (const f of frames) {
    const ls = f.points[LEFT_SHOULDER];
    const rs = f.points[RIGHT_SHOULDER];
    const lh = f.points[LEFT_HIP];
    const rh = f.points[RIGHT_HIP];
    if (!valid(ls) || !valid(rs) || !valid(lh) || !valid(rh)) {
      continue;
    }
    const sx = (ls.x + rs.x) / 2;
    const sy = (ls.y + rs.y) / 2;
    const hx = (lh.x + rh.x) / 2;
    const hy = (lh.y + rh.y) / 2;
    const dx = sx - hx;
    const dy = sy - hy;
    const len = Math.sqrt(dx * dx + dy * dy);
    if (len === 0) {
      continue;
    }
    const cos = Math.max(-1, Math.min(1, Math.abs(dy) / len));
    values.push(Math.acos(cos) * 180 / Math.PI);
    times.push(f.timeMs);
  }
  return statOf('躯干前倾角', values, times);
}

export function metricsToText(sport: string, action: string, m: AnalysisMetrics): string {
  const lines: string[] = [];
  lines.push(`运动: ${sportLabel(sport)} / 动作: ${actionLabel(action)}`);
  lines.push(`视频时长约 ${(m.durationMs / 1000).toFixed(1)} 秒，分析 ${m.frameCount} 帧，人体检出率 ${Math.round(m.detectedRatio * 100)}%。`);
  lines.push('角度均为画面平面内的二维夹角，单位度，不是三维真实角度：');
  for (const a of m.angles) {
    lines.push(`- ${a.name}: 最小 ${a.min}，最大 ${a.max}，平均 ${a.mean}（最小出现在 ${fmtTime(a.atMinMs)}）`);
  }
  if (m.events.length > 0) {
    lines.push(`检测到 ${m.events.length} 个动作事件：` + m.events.map(e => `${e.label}(${e.detail})`).join('，'));
  } else {
    lines.push('未检测到明确的动作事件。');
  }
  for (const n of m.notes) {
    lines.push(`提示: ${n}`);
  }
  return lines.join('\n');
}

export function sportLabel(sport: string): string {
  switch (sport) {
    case 'golf': return '高尔夫';
    case 'tennis': return '网球';
    case 'gym': return '健身房训练';
    default: return sport;
  }
}

export function actionLabel(action: string): string {
  switch (action) {
    case 'swing': return '挥杆';
    case 'forehand': return '正手';
    case 'backhand': return '反手';
    case 'serve': return '发球';
    case 'squat': return '深蹲';
    case 'deadlift': return '硬拉';
    case 'bench': return '卧推';
    case 'pullup': return '引体向上';
    case 'pushup': return '俯卧撑';
    case 'lunge': return '弓步';
    case 'general': return '综合动作';
    default: return action;
  }
}
