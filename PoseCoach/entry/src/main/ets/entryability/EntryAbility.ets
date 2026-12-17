import { UIAbility, AbilityConstant, Want, Configuration, ConfigurationConstant } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ConfigStore } from '../common/ConfigStore';
import { applyThemeMode } from '../common/Theme';

const TAG = 'PoseCoach';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | undefined = undefined;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, 'Ability onCreate');
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    this.mainWindow = windowStage.getMainWindowSync();
    ConfigStore.init(this.context)
      .then(() => ConfigStore.loadTheme())
      .then((mode) => { applyThemeMode(this.context, mode); })
      .catch((e: Error) => { hilog.error(0x0000, TAG, 'theme init failed: %{public}s', e.message); })
      .finally(() => {
        windowStage.loadContent('pages/Index', (err) => {
          if (err.code) {
            hilog.error(0x0000, TAG, 'Failed to load content: %{public}s', JSON.stringify(err));
            return;
          }
          this.updateSystemBar(this.context.config.colorMode);
          hilog.info(0x0000, TAG, 'Content loaded');
        });
      });
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.updateSystemBar(newConfig.colorMode);
  }

  private updateSystemBar(colorMode: ConfigurationConstant.ColorMode | undefined): void {
    if (!this.mainWindow) {
      return;
    }
    const dark = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    this.mainWindow.setWindowSystemBarProperties({
      statusBarColor: dark ? '#10141A' : '#F4F6F9',
      statusBarContentColor: dark ? '#FFFFFF' : '#000000',
      navigationBarColor: dark ? '#10141A' : '#F4F6F9',
      navigationBarContentColor: dark ? '#FFFFFF' : '#000000'
    }).catch((e: Error) => { hilog.error(0x0000, TAG, 'system bar failed: %{public}s', e.message); });
  }

  onWindowStageDestroy(): void {
    hilog.info(0x0000, TAG, 'WindowStage destroyed');
  }

  onForeground(): void {
  }

  onBackground(): void {
  }
}
