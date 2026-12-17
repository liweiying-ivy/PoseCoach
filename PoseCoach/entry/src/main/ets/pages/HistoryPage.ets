import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { ReportDb, ReportRecord } from '../common/ReportDb';
import { sportLabel, actionLabel } from '../analysis/PoseMath';

@Entry
@Component
struct HistoryPage {
  @State records: ReportRecord[] = [];

  aboutToAppear(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ReportDb.init(context);
    this.records = await ReportDb.list();
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回').fontSize(16).fontColor($r('app.color.accent')).padding(8).onClick(() => { router.back(); })
        Text('分析记录').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_title')).margin({ left: 8 })
        Blank()
      }.width('100%').padding({ left: 12, right: 12, top: 12 })

      if (this.records.length === 0) {
        Column() {
          Text('还没有分析记录').fontSize(15).fontColor($r('app.color.text_secondary'))
          Text('完成一次分析后，报告会保存在这里。').fontSize(13).fontColor($r('app.color.text_muted')).margin({ top: 6 })
        }.width('100%').margin({ top: 80 })
      } else {
        List({ space: 10 }) {
          ForEach(this.records, (r: ReportRecord) => {
            ListItem() {
              this.recordRow(r)
            }.swipeAction({ end: this.deleteButton(r) })
          })
        }.layoutWeight(1).padding({ left: 16, right: 16, top: 12 }).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  @Builder
  recordRow(r: ReportRecord) {
    Row() {
      Column() {
        Text(`${sportLabel(r.sport)} · ${actionLabel(r.action)}`).fontSize(15).fontColor($r('app.color.text_primary'))
        Text(this.formatDate(r.createdAt)).fontSize(12).fontColor($r('app.color.text_muted')).margin({ top: 3 })
        Text(r.summary).fontSize(12).fontColor($r('app.color.text_secondary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 3 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(`${r.score}`).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
    }
    .width('100%').padding(14).backgroundColor($r('app.color.surface')).borderRadius(12)
    .onClick(() => {
      router.pushUrl({ url: 'pages/ReportPage', params: { reportJson: r.reportJson, fresh: false } });
    })
  }

  @Builder
  deleteButton(r: ReportRecord) {
    Button('删除').backgroundColor($r('app.color.danger')).fontColor('#FFFFFF').height('100%')
      .onClick(() => { this.remove(r.id); })
  }

  private async remove(id: number): Promise<void> {
    await ReportDb.remove(id);
    this.records = this.records.filter(r => r.id !== id);
  }

  private formatDate(ts: number): string {
    const d = new Date(ts);
    const p = (n: number): string => n.toString().padStart(2, '0');
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
  }
}
