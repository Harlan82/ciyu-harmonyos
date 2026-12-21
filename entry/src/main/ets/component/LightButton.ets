import { LightSpec, Motion, Palette, Metrics } from '../theme/Theme';

/**
 * 通用按钮：带「光线勾勒」的按下反馈。
 *
 * 按下时边缘描光 + 轻微缩放 + 一圈柔光晕，松开即散。
 * 这是网页版里那套 hover/active 光效的原生替代，但作用面积只有按钮本身，
 * 不会像整屏滤镜那样拖垮帧率。
 */
@Component
export struct LightButton {
  @Prop label: string = '';
  /** primary | ghost | quiet | danger */
  @Prop variant: string = 'ghost';
  @Prop interactable: boolean = true;
  @Prop expand: boolean = false;
  /** 放在 Row 里时用 grow：按剩余空间均分，避免 width('100%') 把兄弟挤出去。 */
  @Prop grow: boolean = false;
  @Prop fontSize: number = 14;
  onTap: () => void = () => {
  };
  @State private press: number = 0;

  private isPrimary(): boolean {
    return this.variant === 'primary';
  }

  private textColor(): string {
    if (!this.interactable) {
      return Palette.faint;
    }
    if (this.isPrimary()) {
      return '#14240F';
    }
    if (this.variant === 'danger') {
      return Palette.danger;
    }
    if (this.variant === 'quiet') {
      return Palette.soft;
    }
    return Palette.ink;
  }

  private fillColor(): ResourceColor {
    if (this.isPrimary()) {
      return this.interactable ? '#D7FF7A' : 'rgba(215,255,122,0.28)';
    }
    if (this.variant === 'quiet') {
      return 'rgba(0,0,0,0)';
    }
    if (this.variant === 'danger') {
      return Palette.dangerSoft;
    }
    return Palette.panelSoft;
  }

  private rimColor(): ResourceColor {
    if (this.press > 0.5 && this.interactable) {
      return this.isPrimary() ? 'rgba(255,255,255,0.85)' : Palette.limeLine;
    }
    if (this.variant === 'quiet') {
      return 'rgba(0,0,0,0)';
    }
    return this.isPrimary() ? 'rgba(215,255,122,0.9)' : Palette.line;
  }

  build() {
    Row({ space: 6 }) {
      Text(this.label)
        .fontSize(this.fontSize)
        .fontColor(this.textColor())
        .fontWeight(this.isPrimary() ? FontWeight.Medium : FontWeight.Normal)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .justifyContent(FlexAlign.Center)
    .width(this.expand && !this.grow ? '100%' : undefined)
    .layoutWeight(this.grow ? 1 : 0)
    .padding({
      left: this.expand ? 18 : 16,
      right: this.expand ? 18 : 16,
      top: 11,
      bottom: 11
    })
    .borderRadius(Metrics.radiusPill)
    .backgroundColor(this.fillColor())
    .border({ width: LightSpec.rimWidth, color: this.rimColor() })
    .scale({ x: 1 - 0.028 * this.press, y: 1 - 0.028 * this.press })
    .shadow(this.press > 0.1 && this.interactable
      ? {
        radius: LightSpec.haloRadius * this.press,
        color: this.isPrimary() ? 'rgba(215,255,122,0.45)' : 'rgba(215,255,122,0.22)',
        offsetX: 0,
        offsetY: 0
      }
      : { radius: 0, color: 'rgba(0,0,0,0)', offsetX: 0, offsetY: 0 })
    .animation({ duration: Motion.snap, curve: Curve.EaseOut })
    .onTouch((event: TouchEvent) => {
      if (!this.interactable) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.press = 1;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.press = 0;
      }
    })
    .onClick(() => {
      if (this.interactable) {
        this.onTap();
      }
    })
  }
}
