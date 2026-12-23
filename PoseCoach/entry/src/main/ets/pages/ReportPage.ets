import { router } from '@kit.ArkUI';
import { CoachReport, CoachIssue, normalizeReport } from '../analysis/CoachClient';
import {
  KeyframeVisual, SKELETON_LINKS_CENTER, SKELETON_LINKS_FACE, SKELETON_LINKS_LEFT,
  SKELETON_LINKS_RIGHT, focusJointsForIssue,
  focusLabel, fixFallback, jointSide, visualForIssue
} from '../analysis/VisualCoach';
import { Point, sportLabel, actionLabel } from '../analysis/PoseMath';

interface ReportPayload {
  sport: string;
  action: string;
  report: CoachReport;
  metricsText: string;
  videoUri?: string;
  videoAspect?: number;
  posterUri?: string;
  visuals?: KeyframeVisual[];
  createdAt: number;
}

@Entry
@Component
struct ReportPage {
  @State payload: ReportPayload | null = null;
  @State showMetrics: boolean = false;
  @State fresh: boolean = false;
  @State videoFailed: boolean = false;
  @State playing: boolean = false;
  @State posSec: number = 0;
  private controller: VideoController = new VideoController();

  aboutToAppear(): void {
    const params = router.getParams() as Record<string, string | boolean>;
    if (params && typeof params['reportJson'] === 'string') {
      try {
        const raw = JSON.parse(params['reportJson'] as string) as ReportPayload;
        raw.report = normalizeReport(raw.report);
        raw.visuals = Array.isArray(raw.visuals) ? raw.visuals : [];
        this.payload = raw;
      } catch (e) {
        console.error(`PoseCoach invalid report payload: ${(e as Error).message}`);
        this.payload = null;
      }
      this.fresh = params['fresh'] === true;
    }
  }

  build() {
    Column() {
      this.headerBar()

      if (this.payload) {
        Scroll() {
          Column() {
            this.reportHeading()
            this.videoBlock()
            this.primaryCorrection()
            this.otherIssues()
            this.moreDetails()
          }.width('100%').padding({ left: 18, right: 18, bottom: 32 })
            .alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).scrollBar(BarState.Off)
      } else {
        Text('没有找到报告').fontColor($r('app.color.text_secondary')).margin({ top: 40 })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  @Builder
  headerBar() {
    Row() {
      Text(this.fresh ? '完成' : '‹ 返回').fontSize(16).fontColor($r('app.color.accent')).padding(8)
        .onClick(() => { this.leave(); })
      Blank()
      if (this.payload) {
        Text(`${sportLabel(this.payload.sport)}  /  ${actionLabel(this.payload.action)}`)
          .fontSize(13).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').padding({ left: 10, right: 16, top: 8, bottom: 4 })
  }

  private leave(): void {
    if (this.fresh) {
      router.replaceUrl({ url: 'pages/Index' });
    } else {
      router.back();
    }
  }

  @Builder
  reportHeading() {
    Row() {
      Column() {
        Text('纠正练习').fontSize(12).fontColor($r('app.color.text_secondary'))
        Text('动作诊断').fontSize(28).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_title'))
          .margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Column() {
        Text(`${this.payload?.report.score ?? 0}`).fontSize(34).fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.accent'))
        Text('动作分').fontSize(11).fontColor($r('app.color.text_muted'))
      }.alignItems(HorizontalAlign.Center).margin({ right: 6 })
    }.width('100%').padding({ top: 10, bottom: 14 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  videoBlock() {
    if (this.payload?.videoUri && this.payload.videoUri.length > 0 && !this.videoFailed) {
      Column() {
        Stack({ alignContent: Alignment.Center }) {
          Video({
            src: this.payload.videoUri,
            previewUri: this.payload.posterUri ?? '',
            controller: this.controller
          })
            .width('100%')
            .aspectRatio(this.clampAspect(this.payload.videoAspect ?? 0.5625))
            .objectFit(ImageFit.Contain)
            .autoPlay(true)
            .muted(true)
            .controls(true)
            .loop(false)
            .backgroundColor($r('app.color.video_bg'))
            .borderRadius(18)
            .onPrepared(() => { console.info('PoseCoach video prepared'); })
            .onStart(() => { this.playing = true; })
            .onPause(() => { this.playing = false; })
            .onFinish(() => { this.playing = false; })
            .onUpdate((event) => {
              if (event) {
                this.posSec = event.time;
              }
            })
            .onError((err) => {
              console.error(`PoseCoach video error ${JSON.stringify(err)}`);
              this.videoFailed = true;
            })
          if (!this.playing) {
            Text('▶').fontSize(26).fontColor('#FFFFFF').width(62).height(62)
              .textAlign(TextAlign.Center).borderRadius(31).backgroundColor('#99000000')
              .onClick(() => { this.controller.start(); })
          }
        }.width('100%')
        Row() {
          Text(this.playing ? `播放中 ${this.formatSec(this.posSec)}` : '点击播放完整视频')
            .fontSize(12).fontColor($r('app.color.text_secondary'))
          Blank()
          Text('本机报告').fontSize(12).fontColor($r('app.color.text_muted'))
        }.width('100%').padding({ left: 4, right: 4 }).margin({ top: 6 })
      }.width('100%').margin({ bottom: 14 })
    }
  }

  @Builder
  primaryCorrection() {
    if (this.payload && this.payload.report.issues.length > 0) {
      this.correctionCard(this.payload.report.issues[0], 0, true)
    } else if (this.payload) {
      Column() {
        Text(this.payload.report.summary || '整体动作还不错').fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        if (this.payload.report.drills.length > 0) {
          Text(this.payload.report.drills[0]).fontSize(14).fontColor($r('app.color.accent'))
            .margin({ top: 8 })
        }
      }.width('100%').padding(18).backgroundColor($r('app.color.surface')).borderRadius(18)
    }
  }

  @Builder
  correctionCard(issue: CoachIssue, index: number, primary: boolean) {
    if (this.payload) {
      Column() {
        this.visualBlock(issue, index)

        Row() {
          Text(primary ? '01' : `0${index + 1}`).fontSize(12).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.on_accent')).width(26).height(26).textAlign(TextAlign.Center)
            .borderRadius(13).backgroundColor($r('app.color.accent'))
          Text(issue.title).fontSize(primary ? 17 : 15).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_title')).layoutWeight(1).margin({ left: 10 })
          if (issue.timeMs >= 0) {
            Text(this.formatMs(issue.timeMs)).fontSize(12).fontColor($r('app.color.text_secondary'))
          }
        }.width('100%').alignItems(VerticalAlign.Center).margin({ top: 12 })

        Row() {
          Text('問題').fontSize(11).fontWeight(FontWeight.Bold).fontColor($r('app.color.issue_title'))
            .width(38).padding({ top: 3, bottom: 3 }).textAlign(TextAlign.Center)
            .backgroundColor($r('app.color.issue_bg')).borderRadius(6)
          Text(issue.problem || issue.detail || '從畫面中發現可改善的動作細節。')
            .fontSize(primary ? 15 : 14).fontColor($r('app.color.text_primary'))
            .layoutWeight(1).margin({ left: 9 }).lineHeight(21)
        }.width('100%').alignItems(VerticalAlign.Top).margin({ top: 11 })

        Row() {
          Text('建議').fontSize(11).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
            .width(38).padding({ top: 3, bottom: 3 }).textAlign(TextAlign.Center)
            .backgroundColor($r('app.color.accent_sub')).borderRadius(6)
          Text(fixFallback(issue, this.payload?.report.drills ?? []))
            .fontSize(primary ? 15 : 14).fontColor($r('app.color.text_primary'))
            .layoutWeight(1).margin({ left: 9 }).lineHeight(21)
        }.width('100%').alignItems(VerticalAlign.Top).margin({ top: 8 })
      }.width('100%').padding(primary ? 16 : 13).backgroundColor($r('app.color.surface'))
        .borderRadius(18).margin({ bottom: 10 })
    }
  }

  @Builder
  visualBlock(issue: CoachIssue, issueIndex: number) {
    if (this.payload) {
      this.visualContent(issue, issueIndex, this.payload.visuals ?? [], this.payload.sport, this.payload.action)
    }
  }

  @Builder
  visualContent(issue: CoachIssue, issueIndex: number, visuals: KeyframeVisual[], sport: string, action: string) {
    if (visualForIssue(visuals, issue, issueIndex)) {
      this.visualImage(issue, this.resolveVisual(visuals, issue, issueIndex), sport, action)
    } else {
      Column() {
        Text('动作重点').fontSize(12).fontColor($r('app.color.text_muted'))
        Text(focusLabel(issue, focusJointsForIssue(issue, sport, action)) || '整体动作')
          .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent')).margin({ top: 8 })
        Text('关键帧暂不可用').fontSize(11).fontColor($r('app.color.text_muted')).margin({ top: 4 })
      }.width('100%').height(120).justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.surface_alt')).borderRadius(14)
    }
  }

  private resolveVisual(visuals: KeyframeVisual[], issue: CoachIssue, issueIndex: number): KeyframeVisual {
    const visual = visualForIssue(visuals, issue, issueIndex);
    if (visual) {
      return visual;
    }
    return { timeMs: 0, imageUri: '', width: 0, height: 0, points: [], issueIndex: -1 };
  }

  @Builder
  visualImage(issue: CoachIssue, visual: KeyframeVisual, sport: string, action: string) {
    if (visual.imageUri.length > 0) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(visual.imageUri).width('100%').height(260).objectFit(ImageFit.Contain)
          .backgroundColor($r('app.color.video_bg')).borderRadius(14)
        if (visual.points.length >= 17) {
          this.skeletonOverlay(visual.points, focusJointsForIssue(issue, sport, action))
        }
        this.focusBadge(issue, sport, action)
      }.width('100%').height(260).backgroundColor($r('app.color.video_bg')).borderRadius(14)
    }
  }

  @Builder
  focusBadge(issue: CoachIssue, sport: string, action: string) {
    Text(`重点：${focusLabel(issue, focusJointsForIssue(issue, sport, action)) || '整体动作'}`)
      .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
      .padding({ left: 10, right: 10, top: 6, bottom: 6 }).backgroundColor('#CC2D2018')
      .borderRadius(12).margin(10)
  }

  @Builder
  skeletonOverlay(points: Point[], focus: number[]) {
    Stack({ alignContent: Alignment.TopStart }) {
      this.drawLinks(points, SKELETON_LINKS_FACE, 'rgba(74, 222, 128, 0.78)', 1.5)
      this.drawLinks(points, SKELETON_LINKS_CENTER, 'rgba(74, 222, 128, 0.86)', 2.5)
      this.drawLinks(points, SKELETON_LINKS_LEFT, 'rgba(56, 189, 248, 0.92)', 3)
      this.drawLinks(points, SKELETON_LINKS_RIGHT, 'rgba(251, 146, 60, 0.92)', 3)
      this.drawSynthesizedLinks(points)
      this.drawPoints(points, focus)
    }.width('100%').height(260).hitTestBehavior(HitTestMode.Transparent)
  }

  @Builder
  drawLinks(points: Point[], links: number[][], color: string, width: number) {
    ForEach(links, (link: number[]) => {
      this.linkShape(points, link[0], link[1], color, width)
    })
  }

  @Builder
  linkShape(points: Point[], from: number, to: number, color: string, width: number) {
    if (points.length > Math.max(from, to) && points[from].score >= 0.3 && points[to].score >= 0.3) {
      Shape() {
        Path({ commands: `M${points[from].x * 100} ${points[from].y * 100} L${points[to].x * 100} ${points[to].y * 100}` })
      }
      .width('100%').height('100%').viewPort({ x: 0, y: 0, width: 100, height: 100 })
      .stroke(color).strokeWidth(width).fill('none').strokeLineCap(LineCapStyle.Round)
    }
  }

  @Builder
  drawSynthesizedLinks(points: Point[]) {
    if (points.length >= 17 && points[5].score >= 0.3 && points[6].score >= 0.3 &&
      points[11].score >= 0.3 && points[12].score >= 0.3) {
      Shape() {
        Path({ commands: `M${(points[5].x + points[6].x) * 50} ${(points[5].y + points[6].y) * 50} L${(points[11].x + points[12].x) * 50} ${(points[11].y + points[12].y) * 50}` })
      }
      .width('100%').height('100%').viewPort({ x: 0, y: 0, width: 100, height: 100 })
      .stroke('rgba(74, 222, 128, 0.92)').strokeWidth(3).fill('none').strokeLineCap(LineCapStyle.Round)
    }
  }

  @Builder
  drawPoints(points: Point[], focus: number[]) {
    ForEach(points, (point: Point, index: number) => {
      if (point.score >= 0.3) {
        if (focus.indexOf(index) >= 0) {
          this.jointMarker(point, true, jointSide(index))
        } else {
          this.jointMarker(point, false, jointSide(index))
        }
      }
    })
    if (points.length >= 17 && points[11].score >= 0.3 && points[12].score >= 0.3) {
      this.syntheticMarker(points, 18, focus)
    }
  }

  @Builder
  jointMarker(point: Point, highlighted: boolean, side: string) {
    Circle()
      .width(highlighted ? 28 : 8)
      .height(highlighted ? 28 : 8)
      .fill(highlighted ? 'rgba(239, 68, 68, 0.35)' : this.jointColor(side))
      .stroke(highlighted ? '#FF453A' : '#FFFFFF')
      .strokeWidth(highlighted ? 3 : 1)
      .position({ x: `${point.x * 100}%`, y: `${point.y * 100}%` })
      .translate({ x: highlighted ? -14 : -4, y: highlighted ? -14 : -4 })
  }

  @Builder
  syntheticMarker(points: Point[], index: number, focus: number[]) {
    if (index === 18) {
      this.jointMarker(this.midpoint(points[11], points[12]), focus.indexOf(index) >= 0, 'center')
    }
  }

  private midpoint(a: Point, b: Point): Point {
    return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, score: Math.min(a.score, b.score) };
  }

  private jointColor(side: string): string {
    if (side === 'left') {
      return '#38BDF8';
    }
    if (side === 'right') {
      return '#FB923C';
    }
    return '#4ADE80';
  }

  @Builder
  otherIssues() {
    if (this.payload && this.payload.report.issues.length > 1) {
      Text('其他细节').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
        .margin({ top: 14, bottom: 8 })
      ForEach(this.payload.report.issues.slice(1), (issue: CoachIssue, index: number) => {
        this.correctionCard(issue, index + 1, false)
      })
    }
  }

  @Builder
  moreDetails() {
    if (this.payload) {
      if (this.payload.report.drills.length > 0) {
        Text('练习').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          .margin({ top: 14, bottom: 8 })
        Text(this.payload.report.drills[0]).fontSize(14).fontColor($r('app.color.text_primary'))
          .width('100%').padding(13).backgroundColor($r('app.color.accent_sub')).borderRadius(14)
      }

      Text(this.showMetrics ? '收起测量数据' : '查看测量数据')
        .fontSize(13).fontColor($r('app.color.accent')).margin({ top: 18 })
        .onClick(() => { this.showMetrics = !this.showMetrics; })
      if (this.showMetrics) {
        Text(this.payload.metricsText).fontSize(12).fontColor($r('app.color.text_body')).width('100%')
          .margin({ top: 8 }).lineHeight(20).padding(12).backgroundColor($r('app.color.surface')).borderRadius(10)
        if (this.payload.report.strengths.length > 0) {
          Text(`做得不错：${this.payload.report.strengths.join('、')}`).fontSize(12)
            .fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 8 })
        }
        if (this.payload.report.disclaimer.length > 0) {
          Text(this.payload.report.disclaimer).fontSize(11).fontColor($r('app.color.text_muted'))
            .width('100%').margin({ top: 8 })
        }
      }
    }
  }

  private formatSec(sec: number): string {
    const s = Math.max(0, Math.floor(sec));
    return `${Math.floor(s / 60)}:${(s % 60).toString().padStart(2, '0')}`;
  }

  private formatMs(ms: number): string {
    const s = Math.floor(ms / 1000);
    return `${Math.floor(s / 60)}:${(s % 60).toString().padStart(2, '0')}`;
  }

  private clampAspect(raw: number): number {
    if (!Number.isFinite(raw) || raw <= 0) {
      return 0.5625;
    }
    return Math.min(1.9, Math.max(1.0, raw));
  }
}
