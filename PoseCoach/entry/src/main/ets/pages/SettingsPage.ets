import { router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { ConfigStore } from '../common/ConfigStore';
import { ThemeMode, applyThemeMode } from '../common/Theme';

interface ThemeOption {
  id: ThemeMode;
  name: string;
}

const THEME_OPTIONS: ThemeOption[] = [
  { id: 'system', name: '跟随系统' },
  { id: 'light', name: '浅色' },
  { id: 'dark', name: '深色' }
];

@Entry
@Component
struct SettingsPage {
  @State apiKey: string = '';
  @State baseUrl: string = '';
  @State model: string = '';
  @State showKey: boolean = false;
  @State theme: ThemeMode = 'system';
  @State freeRemaining: number = 1;

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ConfigStore.init(context);
    const config = await ConfigStore.load();
    this.apiKey = config.apiKey;
    this.baseUrl = config.baseUrl;
    this.model = config.model;
    this.theme = await ConfigStore.loadTheme();
    const cached = await ConfigStore.getFreeQuota();
    this.freeRemaining = cached.remaining;
    if (this.apiKey.trim().length === 0) {
      const fresh = await ConfigStore.refreshFreeQuota();
      this.freeRemaining = fresh.remaining;
    }
  }

  private async selectTheme(mode: ThemeMode): Promise<void> {
    this.theme = mode;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ConfigStore.saveTheme(mode);
    applyThemeMode(context, mode);
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回').fontSize(16).fontColor($r('app.color.accent')).padding(8).onClick(() => { router.back(); })
        Text('设置').fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_title')).margin({ left: 8 })
      }.width('100%').padding({ left: 12, top: 12 })

      Scroll() {
        Column() {
          Text('外观').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 18, bottom: 8 })
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(THEME_OPTIONS, (opt: ThemeOption) => {
              Text(opt.name)
                .fontSize(14)
                .fontColor(this.theme === opt.id ? $r('app.color.on_accent') : $r('app.color.text_body'))
                .backgroundColor(this.theme === opt.id ? $r('app.color.accent') : $r('app.color.surface'))
                .borderRadius(20)
                .padding({ left: 16, right: 16, top: 8, bottom: 8 })
                .margin({ right: 8, bottom: 8 })
                .onClick(() => { this.selectTheme(opt.id); })
            })
          }.width('100%')

          Text('教练模型').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 18, bottom: 8 })

          Text(this.apiKey.trim().length > 0 ? '当前使用你自己的教练接口，不限次数。' :
            `当前使用内置教练：每天免费 1 个视频，今日还剩 ${this.freeRemaining} 次。填写自己的 API Key 后改用你的接口，不限次数。`)
            .fontSize(12).fontColor(this.apiKey.trim().length > 0 ? $r('app.color.accent') : $r('app.color.warn'))
            .width('100%').padding(10).backgroundColor(this.apiKey.trim().length > 0 ? $r('app.color.accent_sub') : $r('app.color.warn_bg'))
            .borderRadius(10).margin({ bottom: 14 }).lineHeight(18)

          Text('接口地址').fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
          TextInput({ text: this.baseUrl, placeholder: 'https://qweapi.com/v1' })
            .width('100%').height(46).margin({ top: 6 })
            .backgroundColor($r('app.color.surface')).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
            .onChange((v: string) => { this.baseUrl = v; })

          Text('模型名称').fontSize(14).fontColor($r('app.color.text_primary')).width('100%').margin({ top: 16 })
          TextInput({ text: this.model, placeholder: 'gpt-5.6-sol' })
            .width('100%').height(46).margin({ top: 6 })
            .backgroundColor($r('app.color.surface')).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
            .onChange((v: string) => { this.model = v; })

          Text('API Key').fontSize(14).fontColor($r('app.color.text_primary')).width('100%').margin({ top: 16 })
          Row() {
            TextInput({ text: this.apiKey, placeholder: 'sk-...' })
              .layoutWeight(1).height(46).type(this.showKey ? InputType.Normal : InputType.Password)
              .backgroundColor($r('app.color.surface')).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted')).showPasswordIcon(false)
              .onChange((v: string) => { this.apiKey = v; })
            Text(this.showKey ? '隐藏' : '显示').fontSize(13).fontColor($r('app.color.accent')).padding(10)
              .onClick(() => { this.showKey = !this.showKey; })
          }.width('100%').margin({ top: 6 })

          Text('Key 只保存在本机，分析时随请求发送到上面的接口地址。不填 Key 时使用应用内置的教练接口，每天可免费分析 1 个视频；填写自己的 Key 后使用你的接口，不限次数。测量在设备上完成，发送出去的只有关节角度等数字，不含视频画面。')
            .fontSize(12).fontColor($r('app.color.text_muted')).width('100%').margin({ top: 10 }).lineHeight(18)

          Button('保存').width('100%').height(48).margin({ top: 24 })
            .backgroundColor($r('app.color.accent')).fontColor($r('app.color.on_accent')).fontSize(16)
            .onClick(() => { this.save(); })

          Text('关于测量').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%').margin({ top: 30, bottom: 8 })
          Text('骨骼点由 HarmonyOS 的 Core Vision Kit（基础视觉服务）在设备端检测，每秒约采样 2 到 3 帧。角度是画面内的二维夹角，拍摄角度会直接影响数值，结果用于发现问题而不是精确生物力学测量。')
            .fontSize(13).fontColor($r('app.color.text_body')).width('100%').lineHeight(20)
        }.padding({ left: 20, right: 20, bottom: 40 }).width('100%').alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor($r('app.color.bg'))
  }

  private async save(): Promise<void> {
    await ConfigStore.save({ apiKey: this.apiKey, baseUrl: this.baseUrl, model: this.model });
    const cached = await ConfigStore.getFreeQuota();
    this.freeRemaining = cached.remaining;
    if (this.apiKey.trim().length === 0) {
      const fresh = await ConfigStore.refreshFreeQuota();
      this.freeRemaining = fresh.remaining;
    }
    promptAction.showToast({ message: '已保存' });
  }
}
