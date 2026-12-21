import { Palette } from '../theme/Theme';

/** 一粒尘埃。速度很小，靠数量与透明度叠出空气感。 */
class Particle {
  x: number = 0;
  y: number = 0;
  radius: number = 1.4;
  vx: number = 0;
  vy: number = 0;
  alpha: number = 0.3;
  tone: string = '215,255,122';
}

/**
 * 环境背景：渐变底 + 三团漂移柔光 + 尘埃粒子。
 *
 * 三团柔光用「径向渐变圆」而不是模糊滤镜 —— 渐变边缘本身就是柔的，
 * 不需要每帧重新做高斯模糊。这点对 Mali-G610 这类 4 核 GPU 很关键：
 * 整屏 filter 在 2.2K 分辨率下是灾难，而渐变圆只是贴一次图。
 *
 * 粒子走 Canvas，30fps 上限；节能模式下整体停掉。
 */
@Component
export struct AmbientBackground {
  @Prop saveEnergy: boolean = false;
  @State private drift: number = 0;
  @State private glow: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private particles: Particle[] = [];
  private timer: number = -1;
  private canvasW: number = 0;
  private canvasH: number = 0;

  aboutToAppear(): void {
    this.seedParticles();
    // 延后一帧再改状态，否则首帧就取到终值，动画不会发生
    setTimeout(() => {
      this.drift = 1;
      this.glow = 1;
    }, 120);
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  /** 外部（设置页）切换节能模式时调用。 */
  applyEnergy(saveEnergy: boolean): void {
    if (saveEnergy) {
      this.stopTimer();
    } else if (this.timer < 0) {
      this.startTimer();
    }
  }

  private seedParticles(): void {
    const tones: string[] = ['215,255,122', '124,230,195', '183,164,255'];
    for (let i = 0; i < 24; i++) {
      const p = new Particle();
      p.x = Math.random() * 1000;
      p.y = Math.random() * 1600;
      p.radius = 0.8 + Math.random() * 1.9;
      p.vx = (Math.random() - 0.5) * 0.16;
      p.vy = -0.05 - Math.random() * 0.22;
      p.alpha = 0.10 + Math.random() * 0.30;
      p.tone = tones[i % tones.length];
      this.particles.push(p);
    }
  }

  private startTimer(): void {
    if (this.timer >= 0) {
      return;
    }
    this.timer = setInterval(() => {
      this.tick();
    }, 33);
  }

  private stopTimer(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private tick(): void {
    if (this.saveEnergy) {
      return;
    }
    if (this.canvasW <= 0 || this.canvasH <= 0) {
      return;
    }
    const ctx = this.ctx;
    ctx.clearRect(0, 0, this.canvasW, this.canvasH);
    for (let i = 0; i < this.particles.length; i++) {
      const p = this.particles[i];
      p.x += p.vx;
      p.y += p.vy;
      if (p.y < -20) {
        p.y = this.canvasH + 20;
        p.x = Math.random() * this.canvasW;
      }
      if (p.x < -20) {
        p.x = this.canvasW + 20;
      } else if (p.x > this.canvasW + 20) {
        p.x = -20;
      }
      ctx.beginPath();
      ctx.arc(p.x, p.y, p.radius, 0, Math.PI * 2);
      ctx.fillStyle = `rgba(${p.tone},${p.alpha.toFixed(2)})`;
      ctx.fill();
    }
  }

  build() {
    Stack() {
      // 底色
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 168,
          colors: [[Palette.bgTop, 0], [Palette.bgMid, 0.44], [Palette.bgBottom, 1]]
        })

      // 顶部主光：柠檬绿，随呼吸明暗
      Column()
        .width(620)
        .height(620)
        .borderRadius(310)
        .radialGradient({
          center: [310, 310],
          radius: 310,
          colors: [[`rgba(215,255,122,${(0.16 * this.glow).toFixed(3)})`, 0],
            ['rgba(215,255,122,0)', 1]]
        })
        .position({ x: -140, y: -320 })
        .animation({ duration: 9000, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })

      // 右上薄荷光，缓慢横移
      Column()
        .width(460)
        .height(460)
        .borderRadius(230)
        .radialGradient({
          center: [230, 230],
          radius: 230,
          colors: [['rgba(124,230,195,0.13)', 0], ['rgba(124,230,195,0)', 1]]
        })
        .position({ x: 200, y: -120 })
        .translate({ x: this.drift * 26, y: this.drift * 12 })
        .animation({ duration: 18000, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })

      // 左下紫光，反向漂移
      Column()
        .width(520)
        .height(520)
        .borderRadius(260)
        .radialGradient({
          center: [260, 260],
          radius: 260,
          colors: [['rgba(183,164,255,0.12)', 0], ['rgba(183,164,255,0)', 1]]
        })
        .position({ x: -180, y: 420 })
        .translate({ x: this.drift * -22, y: this.drift * -18 })
        .animation({ duration: 22000, curve: Curve.EaseInOut, iterations: -1, playMode: PlayMode.Alternate })

      // 尘埃
      if (!this.saveEnergy) {
        Canvas(this.ctx)
          .width('100%')
          .height('100%')
          .onReady(() => {
            this.canvasW = this.ctx.width;
            this.canvasH = this.ctx.height;
            this.startTimer();
          })
      }

      // 底部压暗，让导航条浮起来
      Column()
        .width('100%')
        .height('38%')
        .linearGradient({
          angle: 180,
          colors: [['rgba(6,15,13,0)', 0], ['rgba(6,15,13,0.82)', 1]]
        })
        .position({ x: 0, y: '62%' })
    }
    .width('100%')
    .height('100%')
    .alignContent(Alignment.TopStart)
    .clip(true)
  }
}
