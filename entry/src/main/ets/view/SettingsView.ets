import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { LightButton } from '../component/LightButton';
import { OptionChip, ToggleRow } from '../component/SettingRow';
import { Backup } from '../service/Backup';
import { LEVELS, LevelOption, Settings, TIERS, TierOption } from '../model/Types';
import { Store } from '../model/Store';
import { scheduler } from '../model/Scheduler';
import { Metrics, Palette } from '../theme/Theme';

/**
 * 设置。
 *
 * 所有开关都即时生效并落库：调整难度档会立刻换掉学习台的出词池，
 * 关闭发音会立刻停掉 TTS 引擎，节能模式会停掉背景粒子。
 */
@Component
export struct SettingsView {
  @Link settings: Settings;
  @Prop gripLabel: string = '';
  @Prop username: string = '';
  onLogout: () => void = () => {
  };
  @Prop ttsAvailable: boolean = false;
  @State confirmClear: boolean = false;
  @State busy: boolean = false;
  onChange: () => void = () => {
  };
  /** 难度档变化需要重建出词池。 */
  onLevelChange: () => void = () => {
  };

  private context(): common.UIAbilityContext {
    return getContext(this) as common.UIAbilityContext;
  }

  private notify(): void {
    Store.saveSettings(this.settings);
    this.onChange();
  }

  @Builder
  Section(title: string, hint: string) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(12)
        .fontColor(Palette.lime)
      Text(hint)
        .fontSize(10)
        .fontColor(Palette.faint)
      Blank()
    }
    .width('100%')
    .padding({ top: 6 })
  }

  @Builder
  Chip(label: string, active: boolean, onPick: () => void) {
    Text(label)
      .fontSize(12)
      .fontColor(active ? '#14240F' : Palette.soft)
      .padding({ left: 13, right: 13, top: 7, bottom: 7 })
      .borderRadius(11)
      .backgroundColor(active ? Palette.lime : 'rgba(255,255,255,0.05)')
      .border({ width: 1, color: active ? Palette.lime : Palette.lineSoft })
      .onClick(onPick)
  }

  @Builder
  SwitchRow(title: string, hint: string, value: boolean, onToggle: (next: boolean) => void) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(title)
          .fontSize(14)
          .fontColor(Palette.ink)
        Text(hint)
          .fontSize(10)
          .fontColor(Palette.muted)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: value })
        .selectedColor(Palette.lime)
        .switchPointColor('#14240F')
        .onChange((isOn: boolean) => {
          onToggle(isOn);
        })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Column({ space: 3 }) {
            Text('当前账号')
              .fontSize(10)
              .fontColor(Palette.faint)
            Text(this.username.length > 0 ? this.username : '未登录')
              .fontSize(16)
              .fontColor(Palette.ink)
              .fontWeight(FontWeight.Medium)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          LightButton({
            label: '退出登录',
            variant: 'ghost',
            fontSize: 12,
            onTap: () => {
              this.onLogout();
            }
          })
        }
        .width('100%')
        .padding({ top: 12, bottom: 12, left: 14, right: 14 })
        .borderRadius(Metrics.radiusPanel)
        .backgroundColor(Palette.panel)
        .border({ width: 1, color: Palette.panelLine })

        this.Section('词库', '决定学习台从哪个词表出词')

        Row({ space: 8 }) {
          ForEach(LEVELS, (level: LevelOption) => {
            OptionChip({
              label: level.label,
              active: this.settings.level === level.key,
              onPick: () => {
                this.settings.level = level.key;
                this.onLevelChange();
                this.notify();
              }
            })
          }, (level: LevelOption) => level.key)
          Blank()
        }
        .width('100%')

        this.Section('难度档', '按词频与高频标记分三档')

        Row({ space: 8 }) {
          ForEach(TIERS, (tier: TierOption) => {
            OptionChip({
              label: tier.label,
              active: this.settings.tier === tier.value,
              onPick: () => {
                this.settings.tier = tier.value;
                this.onLevelChange();
                this.notify();
              }
            })
          }, (tier: TierOption) => `${tier.value}`)
          Blank()
        }
        .width('100%')

        this.Section('每日目标', `${this.settings.dailyGoal} 张`)

        Slider({
          value: this.settings.dailyGoal,
          min: 20,
          max: 300,
          step: 10,
          style: SliderStyle.OutSet
        })
          .selectedColor(Palette.lime)
          .trackColor('rgba(255,255,255,0.10)')
          .blockColor(Palette.lime)
          .width('100%')
          .onChange((value: number, mode: SliderChangeMode) => {
            this.settings.dailyGoal = Math.round(value);
            if (mode === SliderChangeMode.End) {
              this.notify();
            }
          })

        Divider().color(Palette.lineSoft).margin({ top: 6, bottom: 6 })

        this.Section('体验', '')

        ToggleRow({
          title: '发音',
          hint: this.ttsAvailable ? '系统语音引擎可用' : '本机未找到可用语音引擎',
          value: this.settings.ttsEnabled,
          onToggle: (next: boolean) => {
            this.settings.ttsEnabled = next;
            this.notify();
          }
        })

        if (this.settings.ttsEnabled) {
          Row({ space: 10 }) {
            Text('语速')
              .fontSize(11)
              .fontColor(Palette.muted)
            Slider({
              value: this.settings.ttsRate * 100,
              min: 50,
              max: 150,
              step: 5,
              style: SliderStyle.OutSet
            })
              .selectedColor(Palette.mint)
              .trackColor('rgba(255,255,255,0.10)')
              .blockColor(Palette.mint)
              .layoutWeight(1)
              .onChange((value: number, mode: SliderChangeMode) => {
                this.settings.ttsRate = value / 100;
                if (mode === SliderChangeMode.End) {
                  this.notify();
                }
              })
            Text(`${Math.round(this.settings.ttsRate * 100)}%`)
              .fontSize(10)
              .fontColor(Palette.faint)
          }
          .width('100%')
        }

        ToggleRow({
          title: '学习模式',
          hint: '背词时保持屏幕常亮',
          value: this.settings.studyMode,
          onToggle: (next: boolean) => {
            this.settings.studyMode = next;
            this.notify();
          }
        })

        ToggleRow({
          title: '触感反馈',
          hint: '正确/错误时给出不同的短震动',
          value: this.settings.haptic,
          onToggle: (next: boolean) => {
            this.settings.haptic = next;
            this.notify();
          }
        })

        ToggleRow({
          title: '节能模式',
          hint: '关闭背景粒子与光效，换取更长续航',
          value: this.settings.saveEnergy,
          onToggle: (next: boolean) => {
            this.settings.saveEnergy = next;
            this.notify();
          }
        })

        Divider().color(Palette.lineSoft).margin({ top: 6, bottom: 6 })

        this.Section('智感握姿', this.gripLabel)

        Row({ space: 8 }) {
          Text('导航条会跟随握持手靠左或靠右；设备不支持时保持居中，不影响使用。')
            .fontSize(11)
            .fontColor(Palette.muted)
            .layoutWeight(1)
        }
        .width('100%')

        Divider().color(Palette.lineSoft).margin({ top: 6, bottom: 6 })

        this.Section('数据', '换机或重装前先导出一份')

        Row({ space: 10 }) {
          LightButton({
            label: '导出备份',
            variant: 'ghost',
            grow: true,
            onTap: () => {
              if (this.busy) {
                return;
              }
              this.busy = true;
              Backup.export(this.context(), this.settings).then((message: string) => {
                this.busy = false;
                promptAction.showToast({ message: message, duration: 2200 });
              });
            }
          })
          LightButton({
            label: '导入备份',
            variant: 'ghost',
            grow: true,
            onTap: () => {
              if (this.busy) {
                return;
              }
              this.busy = true;
              Backup.import(this.context()).then((message: string) => {
                this.busy = false;
                promptAction.showToast({ message: message, duration: 2400 });
                this.onLevelChange();
              });
            }
          })
        }
        .width('100%')

        Row({ space: 10 }) {
          LightButton({
            label: this.confirmClear ? '再点一次，确认清空' : '清空学习记录',
            variant: 'danger',
            expand: true,
            onTap: () => {
              if (!this.confirmClear) {
                this.confirmClear = true;
                setTimeout(() => {
                  this.confirmClear = false;
                }, 4000);
                return;
              }
              this.confirmClear = false;
              Store.clearAll().then(() => {
                promptAction.showToast({ message: '已清空，词库与题库本身不受影响', duration: 2000 });
                this.onLevelChange();
              });
            }
          })
        }
        .width('100%')

        Divider().color(Palette.lineSoft).margin({ top: 6, bottom: 6 })

        Column({ space: 4 }) {
          Text('词屿 · 鸿蒙原生版')
            .fontSize(11)
            .fontColor(Palette.soft)
          Text('ArkTS + ArkUI 全原生实现，无 WebView 容器')
            .fontSize(10)
            .fontColor(Palette.faint)
          Text(`词库 ${scheduler.poolSize()} 词 · 408 真题 ${this.examText()}`)
            .fontSize(10)
            .fontColor(Palette.faint)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)

        Blank().height(12)
      }
      .width('100%')
      .padding({ left: Metrics.padPage, right: Metrics.padPage, bottom: 12 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  private examText(): string {
    return '680 道';
  }
}
