import { Point } from './PoseMath';
import { CoachIssue } from './CoachClient';

/** 保存在报告里的关键帧：图片地址 + 该帧归一化（0~1）的 17 个骨骼点。 */
export interface KeyframeVisual {
  timeMs: number;
  imageUri: string;
  width: number;
  height: number;
  points: Point[];
  /** 该关键帧对应第几个问题；-1 表示没有对应问题（例如整体概览）。 */
  issueIndex: number;
}

/** 合成点：17 = 颈部（双肩中点），18 = 躯干中心。 */
export const NECK_POINT = 17;
export const TORSO_POINT = 18;

/** 躯干与头部连线（中性色）。 */
export const SKELETON_LINKS_CENTER: number[][] = [
  [5, 6], [11, 12], [0, 17], [17, 5], [17, 6]
];

/** 头部五官连线（细线）。 */
export const SKELETON_LINKS_FACE: number[][] = [
  [0, 1], [0, 2], [1, 3], [2, 4]
];

/** 画面左侧肢体连线。 */
export const SKELETON_LINKS_LEFT: number[][] = [
  [5, 7], [7, 9], [5, 11], [11, 13], [13, 15]
];

/** 画面右侧肢体连线。 */
export const SKELETON_LINKS_RIGHT: number[][] = [
  [6, 8], [8, 10], [6, 12], [12, 14], [14, 16]
];

const LEFT_JOINTS: number[] = [5, 7, 9, 11, 13, 15];
const RIGHT_JOINTS: number[] = [6, 8, 10, 12, 14, 16];

export function jointSide(index: number): string {
  if (LEFT_JOINTS.indexOf(index) >= 0) {
    return 'left';
  }
  if (RIGHT_JOINTS.indexOf(index) >= 0) {
    return 'right';
  }
  return 'center';
}

/** 关节名称 -> 骨架点索引。 */
export function jointIndicesForName(name: string): number[] {
  switch (name) {
    case '鼻子': return [0];
    case '左眼': return [1];
    case '右眼': return [2];
    case '左耳': return [3];
    case '右耳': return [4];
    case '左肩': return [5];
    case '右肩': return [6];
    case '左肘': return [7];
    case '右肘': return [8];
    case '左腕': return [9];
    case '右腕': return [10];
    case '左髋': return [11];
    case '右髋': return [12];
    case '左膝': return [13];
    case '右膝': return [14];
    case '左踝': return [15];
    case '右踝': return [16];
    case '躯干': return [TORSO_POINT];
    default: return [];
  }
}

/** 骨架点索引 -> 适合展示的短名称。 */
export function jointNameForIndex(index: number): string {
  switch (index) {
    case 0: return '头部';
    case 1: return '左眼';
    case 2: return '右眼';
    case 3: return '左耳';
    case 4: return '右耳';
    case 5: return '左肩';
    case 6: return '右肩';
    case 7: return '左肘';
    case 8: return '右肘';
    case 9: return '左腕';
    case 10: return '右腕';
    case 11: return '左髋';
    case 12: return '右髋';
    case 13: return '左膝';
    case 14: return '右膝';
    case 15: return '左踝';
    case 16: return '右踝';
    case TORSO_POINT: return '躯干';
    default: return '';
  }
}

function appendUnique(target: number[], values: number[]): void {
  for (const v of values) {
    if (target.indexOf(v) < 0) {
      target.push(v);
    }
  }
}

function keywordFocus(text: string): number[] {
  const focus: number[] = [];
  const specific = ['左肩', '右肩', '左肘', '右肘', '左腕', '右腕', '左髋', '右髋',
    '左膝', '右膝', '左踝', '右踝', '躯干'];
  for (const name of specific) {
    if (text.indexOf(name) >= 0) {
      appendUnique(focus, jointIndicesForName(name));
    }
  }
  if (focus.length > 0) {
    return focus;
  }
  if (text.indexOf('膝') >= 0) {
    return [13, 14];
  }
  if (text.indexOf('肘') >= 0 || text.indexOf('手臂') >= 0) {
    return [7, 8];
  }
  if (text.indexOf('肩') >= 0 || text.indexOf('转身') >= 0 || text.indexOf('转体') >= 0 ||
    text.indexOf('转肩') >= 0) {
    return [5, 6];
  }
  if (text.indexOf('髋') >= 0 || text.indexOf('腰') >= 0 || text.indexOf('前倾') >= 0 ||
    text.indexOf('重心') >= 0) {
    return [TORSO_POINT];
  }
  if (text.indexOf('踝') >= 0 || text.indexOf('脚') >= 0) {
    return [15, 16];
  }
  if (text.indexOf('腕') >= 0 || text.indexOf('手') >= 0) {
    return [9, 10];
  }
  if (text.indexOf('头') >= 0 || text.indexOf('颈') >= 0) {
    return [0];
  }
  return [];
}

function defaultFocus(sport: string, action: string): number[] {
  if (sport === 'golf' || sport === 'tennis') {
    return [5, 6];
  }
  if (action === 'squat' || action === 'deadlift' || action === 'lunge') {
    return [13, 14];
  }
  if (action === 'pullup' || action === 'pushup' || action === 'bench') {
    return [7, 8];
  }
  return [TORSO_POINT];
}

/**
 * 决定画面里要圈出的重点关节：
 * 1. 优先用教练模型返回的 joints；
 * 2. 旧报告没有 joints 时按标题/问题文字里的部位关键词推断；
 * 3. 仍然无法判断时按运动类型给一个默认重点。
 */
export function focusJointsForIssue(issue: CoachIssue, sport: string, action: string): number[] {
  const focus: number[] = [];
  if (Array.isArray(issue.joints) && issue.joints.length > 0) {
    for (const name of issue.joints) {
      appendUnique(focus, jointIndicesForName(name));
    }
  }
  if (focus.length === 0) {
    const text = `${issue.title ?? ''} ${issue.problem ?? ''} ${issue.detail ?? ''}`;
    appendUnique(focus, keywordFocus(text));
  }
  if (focus.length === 0) {
    appendUnique(focus, defaultFocus(sport, action));
  }
  return focus.slice(0, 3);
}

/** 重点关节角标文字，例如“左膝”“左肩 · 右肩”。 */
export function focusLabel(issue: CoachIssue, focus: number[]): string {
  if (Array.isArray(issue.joints) && issue.joints.length > 0) {
    return issue.joints.slice(0, 2).join(' · ');
  }
  const names: string[] = [];
  for (const idx of focus) {
    const name = jointNameForIndex(idx);
    if (name.length > 0 && names.indexOf(name) < 0) {
      names.push(name);
    }
  }
  return names.slice(0, 2).join(' · ');
}

/** 为某个问题选择最合适的关键帧：先按问题序号精确匹配，再按时间就近匹配。 */
export function visualForIssue(visuals: KeyframeVisual[], issue: CoachIssue | null, issueIndex: number): KeyframeVisual | null {
  if (!Array.isArray(visuals) || visuals.length === 0) {
    return null;
  }
  for (const v of visuals) {
    if (v.issueIndex === issueIndex) {
      return v;
    }
  }
  if (issue !== null && typeof issue.timeMs === 'number' && issue.timeMs >= 0) {
    let best = visuals[0];
    let bestDiff = Math.abs(best.timeMs - issue.timeMs);
    for (const v of visuals) {
      const diff = Math.abs(v.timeMs - issue.timeMs);
      if (diff < bestDiff) {
        best = v;
        bestDiff = diff;
      }
    }
    return best;
  }
  return visuals[0];
}

/** 把问题建议里的兜底文案补齐：问题为空或建议为空时给出一句可执行的短句。 */
export function fixFallback(issue: CoachIssue, drills: string[]): string {
  if (issue.fix && issue.fix.trim().length > 0) {
    return issue.fix.trim();
  }
  if (issue.detail && issue.detail.trim().length > 0) {
    const text = issue.detail.trim();
    const idx = Math.max(text.lastIndexOf('。'), text.lastIndexOf('！'), text.lastIndexOf('!'));
    if (idx > 0 && idx < text.length - 1) {
      return text.substring(idx + 1).trim();
    }
  }
  if (drills.length > 0 && drills[0].trim().length > 0) {
    return drills[0].trim();
  }
  return '放慢动作，对照标准动作再练一次。';
}
