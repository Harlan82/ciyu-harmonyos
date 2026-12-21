import { Palette } from '../theme/Theme';

/**
 * 设置项的两个可交互单元。
 *
 * 说明：这两个原本是 SettingsView 里的 @Builder，但在 @Builder 里把回调当参数传，
 * 运行期闭包会失效 —— 表现为「点了没反应」。改成真正的 @Component 后，
 * 回调作为成员属性参与组件构建，点击才可靠。
 */
@Component
export struct OptionChip {
  @Prop label: string = '';
  @Prop active: boolean = false;
  onPick: () => void = () => {
  };

  build() {
    Text(this.label)
      .fontSize(12)
      .fontColor(this.active ? '#14240F' : Palette.soft)
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(11)
      .backgroundColor(this.active ? Palette.lime : 'rgba(255,255,255,0.05)')
      .border({ width: 1, color: this.active ? Palette.lime : Palette.lineSoft })
      .onClick(() => {
        this.onPick();
      })
  }
}

@Component
export struct ToggleRow {
  @Prop title: string = '';
  @Prop hint: string = '';
  @Prop value: boolean = false;
  onToggle: (next: boolean) => void = () => {
  };

  build() {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(this.title)
          .fontSize(14)
          .fontColor(Palette.ink)
        Text(this.hint)
          .fontSize(10)
          .fontColor(Palette.muted)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Toggle({ type: ToggleType.Switch, isOn: this.value })
        .selectedColor(Palette.lime)
        .switchPointColor('#14240F')
        .onChange((isOn: boolean) => {
          this.onToggle(isOn);
        })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
  }
}
