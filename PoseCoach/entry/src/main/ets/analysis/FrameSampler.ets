import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';

export interface VideoInfo {
  durationMs: number;
  width: number;
  height: number;
  /** 显示旋转角度，0/90/180/270。编码尺寸可能是横向的。 */
  orientation: number;
}

export interface SampledFrame {
  timeMs: number;
  pixelMap: image.PixelMap;
  width: number;
  height: number;
}

/** 读取视频时长与分辨率。 */
export async function readVideoInfo(uri: string): Promise<VideoInfo> {
  const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const extractor = await media.createAVMetadataExtractor();
    try {
      extractor.fdSrc = { fd: file.fd };
      const meta = await extractor.fetchMetadata();
      return {
        durationMs: meta.duration ? parseInt(meta.duration) : 0,
        width: meta.videoWidth ? parseInt(meta.videoWidth) : 0,
        height: meta.videoHeight ? parseInt(meta.videoHeight) : 0,
        orientation: normalizeOrientation(meta.videoOrientation ? parseInt(meta.videoOrientation) : 0)
      };
    } finally {
      await extractor.release();
    }
  } finally {
    fileIo.closeSync(file);
  }
}

/** 旋转角度归一到 0/90/180/270。 */
function normalizeOrientation(deg: number): number {
  if (!Number.isFinite(deg)) {
    return 0;
  }
  const v = ((Math.round(deg / 90) * 90) % 360 + 360) % 360;
  return v;
}

interface FrameSize {
  width: number;
  height: number;
}

function scaledSize(width: number, height: number, maxEdge: number): FrameSize {
  const longEdge = Math.max(width, height);
  if (longEdge <= maxEdge || longEdge === 0) {
    return { width: width, height: height };
  }
  const scale = maxEdge / longEdge;
  return { width: Math.round(width * scale), height: Math.round(height * scale) };
}

/**
 * 按固定间隔抽帧。每帧单独打开文件描述符，避免与元数据读取共用同一个 fd。
 * 用 AV_IMAGE_QUERY_CLOSEST 取最近的真实帧而不是关键帧。
 */
export async function sampleFrames(uri: string, info: VideoInfo, intervalMs: number, maxFrames: number,
  maxEdge: number, onProgress: (done: number, total: number) => void): Promise<SampledFrame[]> {
  const count = Math.min(maxFrames, Math.max(1, Math.floor(info.durationMs / intervalMs)));
  const quarterTurn = info.orientation === 90 || info.orientation === 270;
  // 显示尺寸：竖拍视频的编码尺寸是横向的，宽高需要交换。
  const displayWidth = quarterTurn ? info.height : info.width;
  const displayHeight = quarterTurn ? info.width : info.height;
  const display = scaledSize(displayWidth, displayHeight, maxEdge);
  const frameWidth = display.width > 0 ? display.width : 720;
  const frameHeight = display.height > 0 ? display.height : 1280;
  // 解码器按编码方向输出，请求尺寸用编码方向，拿到帧后再旋转。
  const decodeWidth = quarterTurn ? frameHeight : frameWidth;
  const decodeHeight = quarterTurn ? frameWidth : frameHeight;
  const param: media.PixelMapParams = { width: decodeWidth, height: decodeHeight };
  const frames: SampledFrame[] = [];
  for (let i = 0; i < count; i++) {
    const timeUs = Math.min(info.durationMs - 50, i * intervalMs) * 1000;
    const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
    const generator = await media.createAVImageGenerator();
    try {
      generator.fdSrc = { fd: file.fd };
      const pixelMap = await generator.fetchFrameByTime(timeUs, media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST, param);
      if (info.orientation !== 0) {
        await pixelMap.rotate(info.orientation);
      }
      frames.push({ timeMs: Math.round(timeUs / 1000), pixelMap: pixelMap, width: frameWidth, height: frameHeight });
    } finally {
      await generator.release();
      fileIo.closeSync(file);
    }
    onProgress(i + 1, count);
  }
  return frames;
}
