import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ReportDb, ReportRecord } from '../common/ReportDb';
import { ConfigStore } from '../common/ConfigStore';
import { sportLabel, actionLabel } from '../analysis/PoseMath';
import { guidesBySport, GuideItem } from '../guide/GuideData';

interface ActionItem {
  id: string;
  name: string;
}

interface SportItem {
  id: string;
  name: string;
  desc: string;
  actions: ActionItem[];
}

const SPORTS: SportItem[] = [
  {
    id: 'golf', name: '高尔夫', desc: '挥杆节奏、伸展与重心',
    actions: [{ id: 'swing', name: '全挥杆' }]
  },
  {
    id: 'tennis', name: '网球', desc: '挥拍轨迹与身体转动',
    actions: [
      { id: 'forehand', name: '正手' },
      { id: 'backhand', name: '反手' },
      { id: 'serve', name: '发球' }
    ]
  },
  {
    id: 'gym', name: '健身房', desc: '动作幅度、次数与对称',
    actions: [
      { id: 'squat', name: '深蹲' },
      { id: 'deadlift', name: '硬拉' },
      { id: 'bench', name: '卧推' },
      { id: 'pullup', name: '引体向上' },
      { id: 'pushup', name: '俯卧撑' },
      { id: 'lunge', name: '弓步' },
      { id: 'general', name: '其他动作' }
    ]
  }
];

@Entry
@Component
struct Index {
  /** guide = 标准动作指导；analyze = 上传视频分析。 */
  @State module: string = 'guide';
  @State guideSport: string = 'golf';
  @State sport: string = 'golf';
  @State action: string = 'swing';
  @State recent: ReportRecord[] = [];
  @State ready: boolean = false;
  @State hasOwnKey: boolean = false;
  @State freeRemaining: number = 1;

  aboutToAppear(): void {
    this.bootstrap();
  }

  onPageShow(): void {
    this.reload();
  }

  private async bootstrap(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ReportDb.init(context);
    await ConfigStore.init(context);
    this.ready = true;
    await this.reload();
  }

  private async reload(): Promise<void> {
    if (!this.ready) {
      return;
    }
    this.recent = (await ReportDb.list()).slice(0, 3);
    const config = await ConfigStore.load();
    this.hasOwnKey = config.apiKey.length > 0;
    const cached = await ConfigStore.getFreeQuota();
    this.freeRemaining = cached.remaining;
    if (!this.hasOwnKey) {
      // 中转模式下向服务端查询真实剩余次数并刷新缓存；离线时自动回退本地缓存。
      const fresh = await ConfigStore.refreshFreeQuota();
      this.freeRemaining = fresh.remaining;
    }
  }

  private actionsOf(): ActionItem[] {
    const found = SPORTS.find(s => s.id === this.sport);
    return found ? found.actions : [];
  }

  private selectSport(id: string): void {
    this.sport = id;
    const actions = this.actionsOf();
    this.action = actions.length > 0 ? actions[0].id : '';
  }

  build() {
    Column() {
      this.header()
      this.moduleTabs()
      if (this.module === 'guide') {
        this.guideView()
      } else {
        this.analyzeView()
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  @Builder
  header() {
    Row() {
      Column() {
        Text('姿态教练').fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_title'))
        Text('标准动作 + 视频诊断').fontSize(13).fontColor($r('app.color.text_secondary')).margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start)
      Blank()
      Text('记录').fontSize(14).fontColor($r('app.color.accent')).padding(8)
        .onClick(() => { router.pushUrl({ url: 'pages/HistoryPage' }); })
      Text('设置').fontSize(14).fontColor($r('app.color.accent')).padding(8)
        .onClick(() => { router.pushUrl({ url: 'pages/SettingsPage' }); })
    }.width('100%').padding({ left: 20, right: 12, top: 16, bottom: 8 })
  }

  @Builder
  moduleTabs() {
    Row({ space: 6 }) {
      Text('标准动作指导')
        .fontSize(15).fontWeight(this.module === 'guide' ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.module === 'guide' ? $r('app.color.on_accent') : $r('app.color.text_body'))
        .backgroundColor(this.module === 'guide' ? $r('app.color.accent') : Color.Transparent)
        .borderRadius(18).textAlign(TextAlign.Center).height(36).layoutWeight(1)
        .onClick(() => { this.module = 'guide'; })
      Text('上传视频分析')
        .fontSize(15).fontWeight(this.module === 'analyze' ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.module === 'analyze' ? $r('app.color.on_accent') : $r('app.color.text_body'))
        .backgroundColor(this.module === 'analyze' ? $r('app.color.accent') : Color.Transparent)
        .borderRadius(18).textAlign(TextAlign.Center).height(36).layoutWeight(1)
        .onClick(() => { this.module = 'analyze'; })
    }
    .width('100%').padding(4).backgroundColor($r('app.color.surface_alt')).borderRadius(22)
    .margin({ top: 4, bottom: 4 })
  }

  @Builder
  guideView() {
    Scroll() {
      Column() {
        Text('选一个动作，查看分步要点、常见错误和练习自检。').fontSize(12)
          .fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 8, bottom: 12 })
        Row({ space: 10 }) {
          ForEach(SPORTS, (s: SportItem) => {
            Column() {
              Text(s.name).fontSize(15).fontWeight(FontWeight.Medium)
                .fontColor(this.guideSport === s.id ? $r('app.color.on_accent') : $r('app.color.text_primary'))
              Text(s.desc).fontSize(10).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor(this.guideSport === s.id ? $r('app.color.accent_sub') : $r('app.color.text_secondary')).margin({ top: 3 })
            }
            .layoutWeight(1).padding({ left: 10, right: 10, top: 10, bottom: 10 })
            .backgroundColor(this.guideSport === s.id ? $r('app.color.accent') : $r('app.color.surface'))
            .borderRadius(12).alignItems(HorizontalAlign.Start)
            .onClick(() => { this.guideSport = s.id; })
          })
        }.width('100%')

        Text('动作指导').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .width('100%').margin({ top: 20, bottom: 10 })
        ForEach(guidesBySport(this.guideSport), (g: GuideItem) => {
          Row() {
            Column() {
              Text(g.name).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              Text(g.summary).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).lineHeight(18).margin({ top: 4 })
              Text(`目标：${g.goal}`).fontSize(11).fontColor($r('app.color.accent')).margin({ top: 6 })
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Text('›').fontSize(24).fontColor($r('app.color.text_muted')).margin({ left: 10 })
          }
          .width('100%').padding(14).backgroundColor($r('app.color.surface')).borderRadius(14).margin({ bottom: 10 })
          .onClick(() => {
            router.pushUrl({ url: 'pages/GuideDetailPage', params: { guideId: g.id } });
          })
        })
        Text('要点为通用参考，不能替代教练现场指导。').fontSize(11)
          .fontColor($r('app.color.text_muted')).width('100%').margin({ top: 6, bottom: 30 })
      }.padding({ left: 20, right: 20 }).width('100%').alignItems(HorizontalAlign.Start)
    }.layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  analyzeView() {
    Scroll() {
      Column() {
        this.quotaBanner()
        Text('选择运动').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .width('100%').margin({ top: 12, bottom: 10 })
        Row({ space: 10 }) {
          ForEach(SPORTS, (s: SportItem) => {
            this.sportCard(s)
          })
        }.width('100%')

        Text('选择动作').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .width('100%').margin({ top: 22, bottom: 10 })
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.actionsOf(), (a: ActionItem) => {
            Text(a.name)
              .fontSize(14)
              .fontColor(this.action === a.id ? $r('app.color.on_accent') : $r('app.color.text_body'))
              .backgroundColor(this.action === a.id ? $r('app.color.accent') : $r('app.color.surface'))
              .borderRadius(20)
              .padding({ left: 16, right: 16, top: 8, bottom: 8 })
              .margin({ right: 8, bottom: 8 })
              .onClick(() => { this.action = a.id; })
          })
        }.width('100%')

        Button('上传视频并分析')
          .width('100%').height(48).margin({ top: 20 })
          .fontSize(16).fontWeight(FontWeight.Medium)
          .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent'))
          .enabled(this.ready)
          .onClick(() => {
            router.pushUrl({ url: 'pages/AnalyzePage', params: { sport: this.sport, action: this.action } });
          })

        Text('拍摄建议：镜头固定，人物全身入镜并居中，侧面或正面拍摄，时长 10 到 60 秒。')
          .fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 12 }).width('100%')

        this.recentSection()
      }.padding({ left: 20, right: 20, bottom: 30 }).width('100%').alignItems(HorizontalAlign.Start)
    }.layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
  }

  @Builder
  quotaBanner() {
    if (this.hasOwnKey) {
      Text('正在使用你自己的教练接口。').fontSize(12).fontColor($r('app.color.text_secondary'))
        .width('100%').margin({ top: 8 })
    } else if (this.freeRemaining > 0) {
      Text(`今日免费 AI 讲解：剩余 ${this.freeRemaining} 次（每天 1 个视频）。在「设置」里填写自己的 API Key 可不限次数。`).fontSize(12)
        .fontColor($r('app.color.accent')).width('100%').margin({ top: 8 })
        .padding({ left: 10, right: 10, top: 8, bottom: 8 }).backgroundColor($r('app.color.accent_sub')).borderRadius(10)
    } else {
      Row() {
        Text('今天的免费 AI 讲解次数已用完，填写自己的 API Key 可继续使用，或明天再试。').fontSize(13).fontColor($r('app.color.warn'))
          .layoutWeight(1)
        Text('去配置').fontSize(13).fontColor($r('app.color.on_accent')).backgroundColor($r('app.color.warn'))
          .borderRadius(14).padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .onClick(() => { router.pushUrl({ url: 'pages/SettingsPage' }); })
      }.width('100%').padding(12).backgroundColor($r('app.color.warn_bg')).borderRadius(12).margin({ top: 8 })
    }
  }

  @Builder
  sportCard(s: SportItem) {
    Column() {
      Text(s.name).fontSize(16).fontWeight(FontWeight.Medium)
        .fontColor(this.sport === s.id ? $r('app.color.on_accent') : $r('app.color.text_primary'))
      Text(s.desc).fontSize(11).fontColor(this.sport === s.id ? $r('app.color.accent_sub') : $r('app.color.text_secondary')).margin({ top: 4 })
    }
    .layoutWeight(1)
    .padding(12)
    .backgroundColor(this.sport === s.id ? $r('app.color.accent') : $r('app.color.surface'))
    .borderRadius(14)
    .alignItems(HorizontalAlign.Start)
    .onClick(() => { this.selectSport(s.id); })
  }

  @Builder
  recentSection() {
    if (this.recent.length > 0) {
      Text('最近的分析').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        .width('100%').margin({ top: 26, bottom: 10 })
      ForEach(this.recent, (r: ReportRecord) => {
        Row() {
          Column() {
            Text(`${sportLabel(r.sport)} · ${actionLabel(r.action)}`).fontSize(14).fontColor($r('app.color.text_primary'))
            Text(r.summary).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 3 })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Text(`${r.score}`).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent')).margin({ left: 12 })
        }
        .width('100%').padding(14).backgroundColor($r('app.color.surface')).borderRadius(12).margin({ bottom: 8 })
        .onClick(() => {
          router.pushUrl({ url: 'pages/ReportPage', params: { reportJson: r.reportJson, fresh: false } });
        })
      })
    }
  }
}
