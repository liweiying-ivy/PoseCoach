import { router } from '@kit.ArkUI';
import { CoachReport, CoachIssue } from '../analysis/CoachClient';
import { sportLabel, actionLabel } from '../analysis/PoseMath';

interface ReportPayload {
  sport: string;
  action: string;
  report: CoachReport;
  metricsText: string;
  /** 完整视频（应用私有目录的 file:// 地址），旧记录可能没有。 */
  videoUri?: string;
  /** 视频显示宽高比。 */
  videoAspect?: number;
  /** 视频封面（抽帧），用于未开始播放时避免黑屏。 */
  posterUri?: string;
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
      this.payload = JSON.parse(params['reportJson'] as string) as ReportPayload;
      this.fresh = params['fresh'] === true;
    }
  }

  build() {
    Column() {
      Row() {
        Text(this.fresh ? '完成' : '‹ 返回').fontSize(16).fontColor($r('app.color.accent')).padding(8)
          .onClick(() => { this.leave(); })
        Blank()
        Text(`${this.payload ? sportLabel(this.payload.sport) : ''} · ${this.payload ? actionLabel(this.payload.action) : ''}`)
          .fontSize(14).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding({ left: 12, right: 16, top: 12 })

      if (this.payload) {
        this.videoBlock()
        Scroll() {
          Column() {
            this.scoreBlock()
            this.sectionList('做得好的地方', this.payload.report.strengths)
            this.issueList()
            this.sectionList('可以练的', this.payload.report.drills)

            Text(this.showMetrics ? '收起测量数据' : '查看测量数据')
              .fontSize(14).fontColor($r('app.color.accent')).margin({ top: 18 })
              .onClick(() => { this.showMetrics = !this.showMetrics; })
            if (this.showMetrics) {
              Text(this.payload.metricsText).fontSize(12).fontColor($r('app.color.text_body')).width('100%')
                .margin({ top: 8 }).lineHeight(20).padding(12).backgroundColor($r('app.color.surface')).borderRadius(10)
            }

            Text(this.payload.report.disclaimer).fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
              .margin({ top: 18, bottom: 30 })
          }.padding({ left: 20, right: 20 }).width('100%').alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).scrollBar(BarState.Off)
      } else {
        Text('没有找到报告').fontColor($r('app.color.text_secondary')).margin({ top: 40 })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  private leave(): void {
    if (this.fresh) {
      router.replaceUrl({ url: 'pages/Index' });
    } else {
      router.back();
    }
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
            .borderRadius(16)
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
            Column() {
              Text('▶').fontSize(26).fontColor('#FFFFFF')
            }
            .width(64).height(64).borderRadius(32).backgroundColor('#99000000')
            .justifyContent(FlexAlign.Center)
            .onClick(() => { this.controller.start(); })
          }
        }.width('100%')
        Row() {
          Text(this.playing ? `播放中 ${this.formatSec(this.posSec)}` : '点击播放视频')
            .fontSize(12).fontColor($r('app.color.text_secondary'))
          Blank()
          Text('完整视频').fontSize(12).fontColor($r('app.color.text_muted'))
        }.width('100%').padding({ left: 4, right: 4 }).margin({ top: 6 })
      }.width('100%').padding({ left: 20, right: 20 }).margin({ top: 8 })
    }
  }

  private formatSec(sec: number): string {
    const s = Math.max(0, Math.floor(sec));
    return `${Math.floor(s / 60)}:${(s % 60).toString().padStart(2, '0')}`;
  }

  private clampAspect(raw: number): number {
    if (!Number.isFinite(raw) || raw <= 0) {
      return 0.5625;
    }
    // 上限按最宽的视频，下限压到 1:1，避免竖屏视频把报告内容挤出屏幕。
    return Math.min(1.9, Math.max(1.0, raw));
  }

  @Builder
  scoreBlock() {
    Row() {
      Text(`${this.payload?.report.score ?? 0}`).fontSize(52).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
      Column() {
        Text('综合评分').fontSize(13).fontColor($r('app.color.text_secondary'))
        Text(this.payload?.report.summary ?? '').fontSize(14).fontColor($r('app.color.text_primary')).margin({ top: 4 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 16 })
    }.width('100%').padding(16).backgroundColor($r('app.color.surface')).borderRadius(16).margin({ top: 12 })
      .alignItems(VerticalAlign.Center)
  }

  @Builder
  sectionList(title: string, items: string[]) {
    if (items.length > 0) {
      Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).margin({ top: 20, bottom: 8 })
      ForEach(items, (item: string, index: number) => {
        Row() {
          Text(`${index + 1}`).fontSize(13).fontColor($r('app.color.on_accent')).fontWeight(FontWeight.Bold)
            .width(22).height(22).textAlign(TextAlign.Center).borderRadius(11).backgroundColor($r('app.color.accent'))
          Text(item).fontSize(14).fontColor($r('app.color.text_body')).layoutWeight(1).margin({ left: 10 }).lineHeight(21)
        }.width('100%').alignItems(VerticalAlign.Top).margin({ bottom: 10 })
      })
    }
  }

  @Builder
  issueList() {
    if ((this.payload?.report.issues.length ?? 0) > 0) {
      Text('需要改进').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).margin({ top: 16, bottom: 8 })
      ForEach(this.payload?.report.issues ?? [], (issue: CoachIssue) => {
        Column() {
          Row() {
            Text(issue.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.issue_title')).layoutWeight(1)
            if (issue.timeMs >= 0) {
              Text(this.formatMs(issue.timeMs)).fontSize(12).fontColor($r('app.color.text_secondary'))
            }
          }.width('100%')
          Text(issue.detail).fontSize(13).fontColor($r('app.color.text_body')).margin({ top: 6 }).lineHeight(20).width('100%')
        }.width('100%').padding(14).backgroundColor($r('app.color.issue_bg')).borderRadius(12).margin({ bottom: 8 })
          .alignItems(HorizontalAlign.Start)
      })
    }
  }

  private formatMs(ms: number): string {
    const s = Math.floor(ms / 1000);
    return `${Math.floor(s / 60)}:${(s % 60).toString().padStart(2, '0')}`;
  }
}
