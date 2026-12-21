import { LightSpec } from '../theme/Theme';

/**
 * 沉浸光感 —— 光随指动。
 *
 * 一整层透明的「光膜」盖在内容之上，命中测试设为 Transparent：
 * 它自己能收到触摸，同时下方的按钮照样能被点到，不会挡住交互。
 *
 * 实现上是一枚跟随触点的径向渐变圆，辅以极短的位置补间，
 * 于是手指滑动时会被拖出一小段光尾，停手后渐隐。
 * 升级到 API 26 后，这里可整体替换为系统光感组件，对外接口不变。
 */
@Component
export struct ImmersiveLight {
  @Prop active: boolean = true;
  @State private x: number = -400;
  @State private y: number = -400;
  @State private visible: boolean = false;

  build() {
    Stack() {
      if (this.active && this.visible) {
        Column()
          .width(LightSpec.touchRadius * 2)
          .height(LightSpec.touchRadius * 2)
          .borderRadius(LightSpec.touchRadius)
          .radialGradient({
            center: [LightSpec.touchRadius, LightSpec.touchRadius],
            radius: LightSpec.touchRadius,
            colors: [[`rgba(215,255,122,${LightSpec.touchAlpha})`, 0],
              ['rgba(215,255,122,0.06)', 0.55],
              ['rgba(215,255,122,0)', 1]]
          })
          .position({ x: this.x - LightSpec.touchRadius, y: this.y - LightSpec.touchRadius })
          .opacity(this.visible ? 1 : 0)
          .animation({ duration: 150, curve: Curve.EaseOut })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .onTouch((event: TouchEvent) => {
      if (!this.active || event.touches.length === 0) {
        return;
      }
      const touch = event.touches[0];
      if (event.type === TouchType.Down) {
        this.x = touch.x;
        this.y = touch.y;
        this.visible = true;
      } else if (event.type === TouchType.Move) {
        this.x = touch.x;
        this.y = touch.y;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.visible = false;
      }
    })
  }
}
