import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { image } from '@kit.ImageKit';
import { fileIo } from '@kit.CoreFileKit';
import { fileUri } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import { readVideoInfo, sampleFrames, SampledFrame, VideoInfo } from '../analysis/FrameSampler';
import { createDetector, detectFrame } from '../analysis/SkeletonRunner';
import { analyzeMotion, AnalysisMetrics, FramePose, Point, metricsToText, sportLabel, actionLabel } from '../analysis/PoseMath';
import { requestCoaching, requestRelayCoaching, fallbackReport, CoachReport } from '../analysis/CoachClient';
import { KeyframeVisual } from '../analysis/VisualCoach';
import { ConfigStore } from '../common/ConfigStore';
import { ReportDb } from '../common/ReportDb';

const INTERVAL_MS = 400;
const MAX_FRAMES = 150;
const MAX_EDGE = 960;

interface AnalyzeParams {
  sport: string;
  action: string;
}

@Entry
@Component
struct AnalyzePage {
  @State sport: string = 'golf';
  @State action: string = 'swing';
  @State phase: string = 'idle';
  @State progress: number = 0;
  @State statusText: string = '';
  @State errorText: string = '';
  @State metricsText: string = '';
  @State preview: image.PixelMap | undefined = undefined;
  /** 可播放的完整视频（已转存到应用私有目录）。 */
  @State videoUri: string = '';
  @State videoAspect: number = 0.5625;
  @State posterUri: string = '';
  private running: boolean = false;

  aboutToAppear(): void {
    const params = router.getParams() as AnalyzeParams;
    if (params && params.sport) {
      this.sport = params.sport;
      this.action = params.action;
    }
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回').fontSize(16).fontColor($r('app.color.accent')).padding(8).onClick(() => { router.back(); })
        Blank()
      }.width('100%').padding({ left: 12, right: 12, top: 12 })

      Text(`${sportLabel(this.sport)} · ${actionLabel(this.action)}`)
        .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_title'))
        .width('100%').padding({ left: 20, right: 20, top: 8 })

      if (this.phase === 'idle') {
        this.idleView()
      } else if (this.phase === 'done') {
        this.doneView()
      } else {
        this.runningView()
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  @Builder
  idleView() {
    Column() {
      Column() {
        Text('选一段动作视频').fontSize(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text('全身入镜 · 镜头固定 · 10–60 秒')
          .fontSize(13).fontColor($r('app.color.text_secondary')).margin({ top: 8 }).textAlign(TextAlign.Center)
      }.width('100%').padding(24).backgroundColor($r('app.color.surface')).borderRadius(20).margin({ top: 24 })

      Button('从相册选择').width('100%').height(50).margin({ top: 20 })
        .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent')).fontSize(16)
        .onClick(() => { this.pickVideo(false); })
      Button('拍摄视频').width('100%').height(50).margin({ top: 12 })
        .backgroundColor($r('app.color.surface_alt')).fontColor($r('app.color.text_primary')).fontSize(16)
        .onClick(() => { this.pickVideo(true); })

      if (this.errorText.length > 0) {
        Text(this.errorText).fontSize(13).fontColor($r('app.color.error')).margin({ top: 16 }).width('100%')
      }
    }.padding({ left: 20, right: 20 }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  runningView() {
    Column() {
      if (this.videoUri.length > 0) {
        Video({ src: this.videoUri })
          .width('100%').height(260).objectFit(ImageFit.Contain)
          .autoPlay(true).muted(true).controls(true).loop(false)
          .backgroundColor($r('app.color.video_bg')).borderRadius(12).margin({ top: 12 })
      } else if (this.preview) {
        Image(this.preview).width('100%').height(220).objectFit(ImageFit.Contain)
          .borderRadius(12).backgroundColor($r('app.color.video_bg')).margin({ top: 12 })
      }
      Text(this.statusText).fontSize(15).fontColor($r('app.color.text_primary')).margin({ top: 20 }).width('100%')
      Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
        .width('100%').height(6).margin({ top: 12 }).color($r('app.color.accent')).style({ strokeWidth: 6 })
      Text('视频只在本机处理，只发送测量数字。').fontSize(12).fontColor($r('app.color.text_secondary'))
        .margin({ top: 16 }).width('100%')
    }.padding({ left: 20, right: 20 })
  }

  @Builder
  doneView() {
    Scroll() {
      Column() {
        Text('测量完成').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.accent'))
          .width('100%').margin({ top: 16 })
        Text(this.metricsText).fontSize(13).fontColor($r('app.color.text_body')).width('100%').margin({ top: 10 })
          .lineHeight(22)
      }.padding({ left: 20, right: 20, bottom: 30 }).alignItems(HorizontalAlign.Start)
    }.layoutWeight(1).scrollBar(BarState.Off)
  }

  private async pickVideo(capture: boolean): Promise<void> {
    if (this.running) {
      return;
    }
    this.errorText = '';
    try {
      let uri: string | undefined = undefined;
      if (capture) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        const pickerProfile: cameraPicker.PickerProfile = { cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK };
        const shot = await cameraPicker.pick(context, [cameraPicker.PickerMediaType.VIDEO], pickerProfile);
        if (shot.resultCode === 0) {
          uri = shot.resultUri;
        }
      } else {
        const picker = new photoAccessHelper.PhotoViewPicker();
        const options = new photoAccessHelper.PhotoSelectOptions();
        options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.VIDEO_TYPE;
        options.maxSelectNumber = 1;
        const result = await picker.select(options);
        uri = result.photoUris?.[0];
      }
      if (!uri) {
        return;
      }
      await this.run(uri);
    } catch (e) {
      this.phase = 'idle';
      this.errorText = `没有拿到视频：${(e as Error).message}`;
    }
  }

  private async run(uri: string): Promise<void> {
    this.running = true;
    this.videoUri = '';
    this.posterUri = '';
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const held: SampledFrame[] = [];
    try {
      this.phase = 'info';
      this.progress = 2;
      this.statusText = '读取视频信息';
      const info: VideoInfo = await readVideoInfo(uri);
      if (info.durationMs <= 0) {
        throw new Error('读不到视频时长，换一个编码为 H.264 的视频试试');
      }
      if (info.durationMs > 5 * 60 * 1000) {
        throw new Error('视频超过 5 分钟，请先裁剪');
      }

      // 把视频转存到应用私有目录，保证结果页能完整播放（相册 URI 不能长期访问）。
      const quarterTurn = info.orientation === 90 || info.orientation === 270;
      const displayWidth = quarterTurn ? info.height : info.width;
      const displayHeight = quarterTurn ? info.width : info.height;
      this.videoAspect = displayWidth > 0 && displayHeight > 0 ? displayWidth / displayHeight : 0.5625;
      const stamp = Date.now();
      const clipDir = `${context.filesDir}/pose_clips`;
      try {
        if (!fileIo.accessSync(clipDir)) {
          fileIo.mkdirSync(clipDir);
        }
      } catch (e) {
        console.error(`PoseCoach mkdir failed: ${(e as Error).message}`);
      }
      try {
        const clipPath = `${clipDir}/clip_${stamp}.mp4`;
        const srcFile = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
        try {
          fileIo.copyFileSync(srcFile.fd, clipPath);
        } finally {
          fileIo.closeSync(srcFile);
        }
        // 用文档约定的 file:// + 沙箱绝对路径，避免不同 provider 返回格式不一致。
        this.videoUri = `file://${clipPath}`;
        console.info(`PoseCoach clip uri=${this.videoUri} size=${fileIo.statSync(clipPath).size}`);
      } catch (e) {
        console.error(`PoseCoach clip copy failed: ${(e as Error).message}`);
        this.videoUri = '';
      }

      this.phase = 'sampling';
      this.statusText = '抽帧中';
      const sampled = await sampleFrames(uri, info, INTERVAL_MS, MAX_FRAMES, MAX_EDGE, (done, total) => {
        this.progress = Math.round(done / total * 45);
        this.statusText = `抽帧 ${done}/${total}`;
      });
      held.push(...sampled);
      if (sampled.length > 0) {
        const mid = Math.floor(sampled.length / 2);
        this.preview = sampled[mid].pixelMap;
        // 抽一帧存成封面，视频还没开始播放时先显示这一帧，避免黑屏。
        try {
          const packer = image.createImagePacker();
          const buf = await packer.packing(sampled[mid].pixelMap, { format: 'image/jpeg', quality: 72 });
          const posterPath = `${clipDir}/poster_${stamp}.jpg`;
          const posterFile = fileIo.openSync(posterPath,
            fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
          try {
            fileIo.writeSync(posterFile.fd, buf);
          } finally {
            fileIo.closeSync(posterFile);
          }
          await packer.release();
          this.posterUri = `file://${posterPath}`;
        } catch (e) {
          console.error(`PoseCoach poster failed: ${(e as Error).message}`);
          this.posterUri = '';
        }
      }

      this.phase = 'detecting';
      this.statusText = '检测骨骼点';
      const detector = await createDetector();
      const poses: FramePose[] = [];
      try {
        for (let i = 0; i < sampled.length; i++) {
          const pose = await detectFrame(detector, sampled[i].pixelMap, sampled[i].timeMs);
          if (pose) {
            poses.push(pose);
          }
          this.progress = 45 + Math.round((i + 1) / sampled.length * 40);
          this.statusText = `骨骼点检测 ${i + 1}/${sampled.length}`;
        }
      } finally {
        await detector.destroy();
      }
      if (poses.length === 0) {
        throw new Error('整段视频都没有检测到人体');
      }

      this.phase = 'coaching';
      this.progress = 90;
      this.statusText = '教练生成建议';
      const metrics: AnalysisMetrics = analyzeMotion(this.sport, this.action, poses);
      this.metricsText = metricsToText(this.sport, this.action, metrics);

      await ConfigStore.init(context);
      const config = await ConfigStore.load();
      const builtin = ConfigStore.builtinConfig();
      const quotaExhaustedText = '今天的免费 AI 讲解次数（每天 5 个视频）已经用完。可以在「设置」里填写自己的 API Key 继续使用，或明天再试；本次仍给出设备端测量结果。';
      let report: CoachReport;
      if (config.apiKey.length > 0) {
        // 用户自己的接口和 Key：不受每日免费次数限制。
        try {
          report = await requestCoaching(config.baseUrl, config.apiKey, config.model, this.sport, this.action, metrics);
        } catch (e) {
          report = fallbackReport(metrics,
            `你自己的教练接口调用失败（${(e as Error).message}），以下只展示设备端的测量结果。`);
          promptAction.showToast({ message: '教练接口调用失败，已显示测量结果' });
        }
      } else if (builtin.relayUrl.length > 0) {
        // 内置教练（中转服务）：上游 Key 在服务端，每日免费额度由服务端统计扣减。
        const deviceId = await ConfigStore.deviceId();
        const relay = await requestRelayCoaching(builtin.relayUrl, deviceId, this.sport, this.action, this.metricsText);
        const relayReport = relay.report;
        const relayQuota = relay.quota;
        if (relay.status === 'ok' && relayReport) {
          report = relayReport;
          if (relayQuota) {
            await ConfigStore.saveServerQuota(relayQuota);
          }
        } else if (relay.status === 'quota_exhausted') {
          if (relayQuota) {
            await ConfigStore.saveServerQuota(relayQuota);
          }
          report = fallbackReport(metrics, quotaExhaustedText);
        } else {
          // 中转调用失败不扣免费次数。
          report = fallbackReport(metrics,
            `内置教练接口调用失败（${relay.message}），本次不占用免费次数，以下只展示设备端的测量结果。`);
          promptAction.showToast({ message: '教练接口调用失败，已显示测量结果' });
        }
      } else {
        // 本地调试直连：rawfile 里带内置 Key，每天免费 5 个视频在端侧计数（仅调测用，不用于上架包）。
        const quota = await ConfigStore.getFreeQuota();
        if (quota.remaining <= 0) {
          report = fallbackReport(metrics, quotaExhaustedText);
        } else if (builtin.apiKey.length === 0) {
          report = fallbackReport(metrics,
            '内置教练接口还没有配置好，本次只给出设备端的测量结果。可以在「设置」里填写自己的 API Key 使用 AI 讲解。');
        } else {
          try {
            report = await requestCoaching(builtin.baseUrl, builtin.apiKey, builtin.model,
              this.sport, this.action, metrics);
            await ConfigStore.consumeFreeQuota();
          } catch (e) {
            // 调用失败不扣免费次数。
            report = fallbackReport(metrics,
              `内置教练接口调用失败（${(e as Error).message}），本次不占用免费次数，以下只展示设备端的测量结果。`);
            promptAction.showToast({ message: '教练接口调用失败，已显示测量结果' });
          }
        }
      }

      // V2：为每个问题保存一帧关键帧（最多 3 张），并在报告里保存该帧的归一化骨骼点，
      // 报告页据此叠加骨架、圈出错误关节。
      this.statusText = '生成纠错画面';
      const visuals: KeyframeVisual[] = [];
      const poseByTime = new Map<number, FramePose>();
      const poseTimeByFrame = new Map<number, number>();
      for (const p of poses) {
        poseByTime.set(p.timeMs, p);
      }
      for (let i = 0; i < sampled.length; i++) {
        let nearestTime = -1;
        let nearestDiff = Number.MAX_VALUE;
        for (const p of poses) {
          const diff = Math.abs(p.timeMs - sampled[i].timeMs);
          if (diff < nearestDiff) {
            nearestDiff = diff;
            nearestTime = p.timeMs;
          }
        }
        if (nearestTime >= 0 && nearestDiff <= INTERVAL_MS) {
          poseTimeByFrame.set(i, nearestTime);
        }
      }
      const defaultTime = metrics.events.length > 0 ? metrics.events[0].timeMs : Math.round(info.durationMs / 2);
      const targetCount = report.issues.length > 0 ? Math.min(3, report.issues.length) : 1;
      const usedFrames: number[] = [];
      for (let k = 0; k < targetCount; k++) {
        const issueIndex = report.issues.length > 0 ? k : -1;
        let targetTime = defaultTime;
        if (issueIndex >= 0) {
          const issueTime = report.issues[issueIndex].timeMs;
          if (issueTime >= 0 && issueTime <= info.durationMs) {
            targetTime = issueTime;
          } else if (metrics.events.length > 0) {
            targetTime = metrics.events[Math.min(issueIndex, metrics.events.length - 1)].timeMs;
          }
        }
        let bestIdx = -1;
        let bestDiff = Number.MAX_VALUE;
        for (let i = 0; i < sampled.length; i++) {
          if (usedFrames.indexOf(i) >= 0) {
            continue;
          }
          if (!poseTimeByFrame.has(i) && poseByTime.size > 0) {
            continue;
          }
          const diff = Math.abs(sampled[i].timeMs - targetTime);
          if (diff < bestDiff) {
            bestDiff = diff;
            bestIdx = i;
          }
        }
        if (bestIdx < 0) {
          for (let i = 0; i < sampled.length; i++) {
            if (usedFrames.indexOf(i) >= 0) {
              continue;
            }
            const diff = Math.abs(sampled[i].timeMs - targetTime);
            if (diff < bestDiff) {
              bestDiff = diff;
              bestIdx = i;
            }
          }
        }
        if (bestIdx < 0) {
          break;
        }
        usedFrames.push(bestIdx);
        const frame = sampled[bestIdx];
        const nearestPoseTime = poseTimeByFrame.get(bestIdx);
        const pose = nearestPoseTime !== undefined ? poseByTime.get(nearestPoseTime) : null;
        const visual = await this.saveKeyframe(clipDir, stamp, k, frame, pose ?? null, issueIndex);
        if (visual !== null) {
          visuals.push(visual);
        }
      }

      const payload = JSON.stringify({
        sport: this.sport, action: this.action, report, metricsText: this.metricsText,
        videoUri: this.videoUri, videoAspect: this.videoAspect, posterUri: this.posterUri,
        visuals: visuals,
        createdAt: Date.now()
      });
      await ReportDb.init(context);
      const videoName = decodeURIComponent(uri.split('/').pop() ?? '视频');
      await ReportDb.insert(this.sport, this.action, videoName, report.score, report.summary, payload);

      this.progress = 100;
      this.running = false;
      router.replaceUrl({ url: 'pages/ReportPage', params: { reportJson: payload, fresh: true } });
    } catch (e) {
      this.phase = 'idle';
      this.errorText = (e as Error).message ?? '分析失败';
    } finally {
      this.running = false;
      for (const f of held) {
        f.pixelMap.release();
      }
    }
  }

  /** 把选中的抽帧存成 JPEG 关键帧，并把该帧骨骼点归一化到 0~1。 */
  private async saveKeyframe(clipDir: string, stamp: number, index: number, frame: SampledFrame,
    pose: FramePose | null, issueIndex: number): Promise<KeyframeVisual | null> {
    try {
      const packer = image.createImagePacker();
      let buf: ArrayBuffer;
      try {
        buf = await packer.packing(frame.pixelMap, { format: 'image/jpeg', quality: 82 });
      } finally {
        await packer.release();
      }
      const path = `${clipDir}/key_${stamp}_${index}.jpg`;
      const file = fileIo.openSync(path,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(file.fd, buf);
      } finally {
        fileIo.closeSync(file);
      }
      const width = frame.width > 0 ? frame.width : 1;
      const height = frame.height > 0 ? frame.height : 1;
      const points: Point[] = [];
      if (pose !== null && pose.points.length >= 17) {
        for (const p of pose.points) {
          points.push({
            x: Math.max(0, Math.min(1, p.x / width)),
            y: Math.max(0, Math.min(1, p.y / height)),
            score: p.score
          });
        }
      }
      return {
        timeMs: frame.timeMs,
        imageUri: `file://${path}`,
        width: width,
        height: height,
        points: points,
        issueIndex: issueIndex
      };
    } catch (e) {
      console.error(`PoseCoach keyframe failed: ${(e as Error).message}`);
      return null;
    }
  }
}
