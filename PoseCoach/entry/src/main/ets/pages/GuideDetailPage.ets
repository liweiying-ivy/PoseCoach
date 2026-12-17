import { router } from '@kit.ArkUI';
import { GuideItem, GuideStep, guideById } from '../guide/GuideData';
import { sportLabel } from '../analysis/PoseMath';

@Entry
@Component
struct GuideDetailPage {
  @State guide: GuideItem | null = null;

  aboutToAppear(): void {
    const params = router.getParams() as Record<string, string>;
    const id = params ? params['guideId'] : '';
    const found = guideById(id);
    this.guide = found ?? null;
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回').fontSize(16).fontColor($r('app.color.accent')).padding(8).onClick(() => { router.back(); })
        Blank()
        Text(this.guide ? `${sportLabel(this.guide.sport)} · 标准动作` : '标准动作')
          .fontSize(13).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding({ left: 12, right: 16, top: 12 })

      if (this.guide) {
        Scroll() {
          Column() {
            Text(this.guide.name).fontSize(26).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_title'))
              .width('100%')
            Text(this.guide.summary).fontSize(14).fontColor($r('app.color.text_body')).width('100%')
              .lineHeight(22).margin({ top: 10 })

            Text(`目标：${this.guide.goal}`).fontSize(12).fontColor($r('app.color.accent'))
              .padding({ left: 10, right: 10, top: 5, bottom: 5 }).backgroundColor($r('app.color.accent_sub'))
              .borderRadius(12).margin({ top: 12 })

            this.sectionTitle('动作步骤')
            ForEach(this.guide.steps, (step: GuideStep) => {
              Column() {
                Text(step.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
                ForEach(step.points, (p: string) => {
                  Row() {
                    Text('•').fontSize(14).fontColor($r('app.color.accent')).width(16).margin({ top: 1 })
                    Text(p).fontSize(14).fontColor($r('app.color.text_body')).layoutWeight(1).lineHeight(22)
                  }.width('100%').alignItems(VerticalAlign.Top).margin({ top: 6 })
                })
              }.width('100%').padding(14).backgroundColor($r('app.color.surface')).borderRadius(12)
                .alignItems(HorizontalAlign.Start).margin({ bottom: 10 })
            })

            this.sectionTitle('关键要点')
            Column() {
              ForEach(this.guide.cues, (c: string) => {
                Row() {
                  Text('✓').fontSize(14).fontColor($r('app.color.accent')).width(20).margin({ top: 1 })
                  Text(c).fontSize(14).fontColor($r('app.color.text_body')).layoutWeight(1).lineHeight(22)
                }.width('100%').alignItems(VerticalAlign.Top).margin({ bottom: 8 })
              })
            }.width('100%').padding(14).backgroundColor($r('app.color.accent_sub')).borderRadius(12)
              .alignItems(HorizontalAlign.Start)

            this.sectionTitle('常见错误')
            Column() {
              ForEach(this.guide.mistakes, (m: string) => {
                Row() {
                  Text('!').fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.issue_title')).width(18).margin({ top: 1 })
                  Text(m).fontSize(14).fontColor($r('app.color.text_body')).layoutWeight(1).lineHeight(22)
                }.width('100%').alignItems(VerticalAlign.Top).margin({ bottom: 8 })
              })
            }.width('100%').padding(14).backgroundColor($r('app.color.issue_bg')).borderRadius(12)
              .alignItems(HorizontalAlign.Start)

            this.sectionTitle('练习时自检')
            Column() {
              ForEach(this.guide.selfCheck, (q: string) => {
                Row() {
                  Text('?').fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.warn')).width(18).margin({ top: 1 })
                  Text(q).fontSize(14).fontColor($r('app.color.text_body')).layoutWeight(1).lineHeight(22)
                }.width('100%').alignItems(VerticalAlign.Top).margin({ bottom: 8 })
              })
            }.width('100%').padding(14).backgroundColor($r('app.color.warn_bg')).borderRadius(12)
              .alignItems(HorizontalAlign.Start)

            if (this.guide.analyzable !== false) {
              Button(`用视频分析我的${this.guide.name}`).width('100%').height(48).margin({ top: 22 })
                .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent')).fontSize(16)
                .onClick(() => {
                  if (!this.guide) {
                    return;
                  }
                  router.pushUrl({
                    url: 'pages/AnalyzePage',
                    params: { sport: this.guide.sport, action: this.guide.action }
                  });
                })
              Text('上传一段自己的视频，教练会对照这些要点给出诊断。').fontSize(12)
                .fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 8 })
            }
            Text('以上为标准动作要点，用于练习参考，不能替代教练现场指导。').fontSize(11)
              .fontColor($r('app.color.text_muted')).width('100%').margin({ top: 16, bottom: 30 })
          }.padding({ left: 20, right: 20 }).width('100%').alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).scrollBar(BarState.Off)
      } else {
        Text('没有找到这个动作').fontColor($r('app.color.text_secondary')).margin({ top: 40 })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  @Builder
  sectionTitle(title: string) {
    Text(title).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      .width('100%').margin({ top: 22, bottom: 10 })
  }
}
