import { image } from '@kit.ImageKit';
import { skeletonDetection, visionBase } from '@kit.CoreVisionKit';
import { FramePose, Point } from './PoseMath';

/** 把一帧 PixelMap 交给系统骨骼点检测，取置信度最高的那个人。检测器由调用方复用。 */
export async function detectFrame(detector: skeletonDetection.SkeletonDetector, pixelMap: image.PixelMap,
  timeMs: number): Promise<FramePose | null> {
  const request: visionBase.Request = { inputData: { pixelMap: pixelMap } };
  const response = await detector.process(request);
  if (!response.skeletons || response.skeletons.length === 0) {
    return null;
  }
  let best = response.skeletons[0];
  for (const s of response.skeletons) {
    if (s.score > best.score) {
      best = s;
    }
  }
  const points: Point[] = [];
  for (let i = 0; i < 17; i++) {
    let x = 0;
    let y = 0;
    let score = 0;
    for (const p of best.points) {
      if (Number(p.type) === i) {
        x = p.point.x;
        y = p.point.y;
        score = p.score;
        break;
      }
    }
    points.push({ x: x, y: y, score: score });
  }
  return { timeMs: timeMs, points: points, score: best.score };
}

export async function createDetector(): Promise<skeletonDetection.SkeletonDetector> {
  return await skeletonDetection.SkeletonDetector.create();
}
