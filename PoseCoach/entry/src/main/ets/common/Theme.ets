import { common, ConfigurationConstant } from '@kit.AbilityKit';

/** 主题模式：跟随系统、浅色、深色。颜色值在 resources/base 与 resources/dark 的 color.json 里。 */
export type ThemeMode = 'system' | 'light' | 'dark';

export function normalizeTheme(raw: string): ThemeMode {
  return raw === 'light' || raw === 'dark' ? raw : 'system';
}

export function applyThemeMode(context: common.Context, mode: ThemeMode): void {
  let colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  if (mode === 'light') {
    colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  } else if (mode === 'dark') {
    colorMode = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }
  context.getApplicationContext().setColorMode(colorMode);
}
