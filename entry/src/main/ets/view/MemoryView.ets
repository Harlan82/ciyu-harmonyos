import { DailyPoint, PassStat, Settings, StageBucket, Stats } from '../model/Types';
import { scheduler } from '../model/Scheduler';
import { Metrics, Palette } from '../theme/Theme';

/**
 * 记忆曲线。
 *
 * 两块图都是原生绘制：九段分布用真实节点（Row + 圆角矩形）搭，
 * 七日正确率用 Canvas 折线 —— 没有图表库，也没有 WebView。
 *
 * 九段分布告诉你「词现在卡在哪一段」，七日曲线告诉你「最近手感如何」。
 * 这两个数是判断要不要改难度档的唯一依据。
 */
@Component
export struct MemoryView {
  @Link settings: Settings;
  @State stats: Stats = new Stats();
  @State pass: PassStat = new PassStat();
  @State buckets: StageBucket[] = [];
  @State points: DailyPoint[] = [];
  @State focusStage: number = -1;
  private contextSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.contextSettings);
  private canvasReady: boolean = false;

  aboutToAppear(): void {
    this.refresh();
  }

  private refresh(): void {
    this.stats = scheduler.stats();
    scheduler.passStat().then((stat: PassStat) => {
      this.pass = stat;
    });
    this.buckets = scheduler.histogram();
    scheduler.dailySeries(7).then((points: DailyPoint[]) => {
      this.points = points;
      this.drawCurve();
    });
  }

  private maxBucket(): number {
    let max = 1;
    this.buckets.forEach((bucket: StageBucket) => {
      if (bucket.count > max) {
        max = bucket.count;
      }
    });
    return max;
  }

  /** 七日正确率折线：纵向 0–100%，横向 7 个点。 */
  private drawCurve(): void {
    if (!this.canvasReady) {
      return;
    }
    const ctx = this.ctx;
    const width = ctx.width;
    const height = ctx.height;
    if (width <= 0 || height <= 0) {
      return;
    }
    ctx.clearRect(0, 0, width, height);
    const padLeft = 30;
    const padRight = 10;
    const padTop = 12;
    const padBottom = 22;
    const plotW = width - padLeft - padRight;
    const plotH = height - padTop - padBottom;

    // 横向网格：0 / 50 / 100
    const levels: number[] = [0, 50, 100];
    for (let i = 0; i < levels.length; i++) {
      const value = levels[i];
      const y = padTop + plotH * (1 - value / 100);
      ctx.beginPath();
      ctx.moveTo(padLeft, y);
      ctx.lineTo(padLeft + plotW, y);
      ctx.strokeStyle = 'rgba(213,240,225,0.10)';
      ctx.lineWidth = 1;
      ctx.stroke();
      ctx.fillStyle = 'rgba(141,163,155,0.75)';
      ctx.font = '9px sans-serif';
      ctx.fillText(`${value}`, 6, y + 3);
    }

    const count = this.points.length;
    if (count === 0) {
      return;
    }
    const stepX = count > 1 ? plotW / (count - 1) : plotW;

    // 面积
    ctx.beginPath();
    ctx.moveTo(padLeft, padTop + plotH);
    for (let i = 0; i < count; i++) {
      const x = padLeft + stepX * i;
      const y = padTop + plotH * (1 - this.points[i].accuracy / 100);
      ctx.lineTo(x, y);
    }
    ctx.lineTo(padLeft + stepX * (count - 1), padTop + plotH);
    ctx.closePath();
    ctx.fillStyle = 'rgba(215,255,122,0.10)';
    ctx.fill();

    // 折线
    ctx.beginPath();
    for (let i = 0; i < count; i++) {
      const x = padLeft + stepX * i;
      const y = padTop + plotH * (1 - this.points[i].accuracy / 100);
      if (i === 0) {
        ctx.moveTo(x, y);
      } else {
        ctx.lineTo(x, y);
      }
    }
    ctx.strokeStyle = '#D7FF7A';
    ctx.lineWidth = 2;
    ctx.lineJoin = 'round';
    ctx.stroke();

    // 数据点与横轴标签
    for (let i = 0; i < count; i++) {
      const point = this.points[i];
      const x = padLeft + stepX * i;
      const y = padTop + plotH * (1 - point.accuracy / 100);
      ctx.beginPath();
      ctx.arc(x, y, point.attempts > 0 ? 3 : 2, 0, Math.PI * 2);
      ctx.fillStyle = point.attempts > 0 ? '#D7FF7A' : 'rgba(141,163,155,0.5)';
      ctx.fill();
      ctx.fillStyle = 'rgba(141,163,155,0.85)';
      ctx.font = '9px sans-serif';
      ctx.fillText(point.day, x - 12, height - 6);
    }
  }

  @Builder
  PassCard() {
    Column({ space: 10 }) {
      Row() {
        Column({ space: 2 }) {
          Text('考试通过率')
            .fontSize(11)
            .fontColor(Palette.muted)
          Row({ space: 6 }) {
            Text(`${this.pass.passRate}`)
              .fontSize(40)
              .fontColor(this.pass.passRate >= 70 ? Palette.lime : Palette.amber)
              .fontWeight(FontWeight.Medium)
            Text('%')
              .fontSize(15)
              .fontColor(Palette.muted)
              .margin({ top: 14 })
          }
          .alignItems(VerticalAlign.Top)
        }
        .alignItems(HorizontalAlign.Start)

        Blank()

        Column({ space: 4 }) {
          Text(this.pass.band)
            .fontSize(12)
            .fontColor(Palette.mint)
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .borderRadius(9)
            .backgroundColor('rgba(124,230,195,0.12)')
          Text(`重点：${this.pass.focus}`)
            .fontSize(10)
            .fontColor(Palette.faint)
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')

      Text(this.pass.hint)
        .fontSize(11)
        .fontColor(Palette.soft)
        .width('100%')

      Row({ space: 8 }) {
        Text(`覆盖 ${this.pass.coverage}%`)
          .fontSize(10)
          .fontColor(Palette.faint)
        Text(`正确 ${this.pass.accuracy}%`)
          .fontSize(10)
          .fontColor(Palette.faint)
        Text(`保持 ${this.pass.retention}%`)
          .fontSize(10)
          .fontColor(Palette.faint)
        Blank()
        Text(`权重 ${this.pass.learnedWeight}/${this.pass.totalWeight}`)
          .fontSize(10)
          .fontColor(Palette.faint)
      }
      .width('100%')
    }
    .width('100%')
    .padding(18)
    .borderRadius(Metrics.radiusCard)
    .backgroundColor(Palette.panel)
    .border({ width: 1, color: Palette.panelLine })
  }

  @Builder
  StatTile(value: string, label: string, tone: string) {
    Column({ space: 3 }) {
      Text(value)
        .fontSize(20)
        .fontColor(tone)
        .fontWeight(FontWeight.Medium)
      Text(label)
        .fontSize(10)
        .fontColor(Palette.muted)
    }
    .layoutWeight(1)
    .padding({ top: 12, bottom: 12 })
    .borderRadius(Metrics.radiusPanel)
    .backgroundColor('rgba(255,255,255,0.04)')
    .border({ width: 1, color: 'rgba(255,255,255,0.06)' })
  }

  @Builder
  Histogram() {
    Column({ space: 10 }) {
      Row() {
        Text('九段分布')
          .fontSize(13)
          .fontColor(Palette.ink)
        Blank()
        Text(`${this.stats.learned} 词已点亮`)
          .fontSize(10)
          .fontColor(Palette.muted)
      }
      .width('100%')

      Row({ space: 5 }) {
        ForEach(this.buckets, (bucket: StageBucket) => {
          Column({ space: 5 }) {
            Text(bucket.count > 0 ? `${bucket.count}` : '')
              .fontSize(9)
              .fontColor(Palette.mint)
            Column()
              .width('100%')
              .height(6 + 96 * bucket.count / this.maxBucket())
              .borderRadius(5)
              .linearGradient({
                angle: 180,
                colors: [[Palette.lime, 0], ['rgba(124,230,195,0.55)', 1]]
              })
              .opacity(this.focusStage === bucket.stage || this.focusStage < 0 ? 1 : 0.45)
            Text(bucket.label.replace(' ', ''))
              .fontSize(8)
              .fontColor(this.focusStage === bucket.stage ? Palette.lime : Palette.faint)
              .maxLines(1)
          }
          .layoutWeight(1)
          .height(140)
          .justifyContent(FlexAlign.End)
          .onClick(() => {
            this.focusStage = this.focusStage === bucket.stage ? -1 : bucket.stage;
          })
        }, (bucket: StageBucket) => `${bucket.stage}`)
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
    }
    .width('100%')
    .padding(16)
    .borderRadius(Metrics.radiusCard)
    .backgroundColor(Palette.panel)
    .border({ width: 1, color: Palette.panelLine })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        this.PassCard()

        Row({ space: 8 }) {
          this.StatTile(`${this.stats.learned}`, '已点亮', Palette.lime)
          this.StatTile(`${this.stats.due}`, '待复习', Palette.amber)
          this.StatTile(`${this.stats.passRate}%`, '词库进度', Palette.mint)
          this.StatTile(`${this.stats.streakDays}`, '连续天数', Palette.violet)
        }
        .width('100%')

        this.Histogram()

        Column({ space: 8 }) {
          Row() {
            Text('七日正确率')
              .fontSize(13)
              .fontColor(Palette.ink)
            Blank()
            Text(this.stats.nextDueAt > 0
              ? `下一个复习 ${MemoryView.relative(this.stats.nextDueAt)}` : '暂无排期')
              .fontSize(10)
              .fontColor(Palette.faint)
          }
          .width('100%')

          Canvas(this.ctx)
            .width('100%')
            .height(150)
            .onReady(() => {
              this.canvasReady = true;
              this.drawCurve();
            })
        }
        .width('100%')
        .padding(16)
        .borderRadius(Metrics.radiusCard)
        .backgroundColor(Palette.panel)
        .border({ width: 1, color: Palette.panelLine })

        Column({ space: 6 }) {
          Text('怎么读这两张图')
            .fontSize(12)
            .fontColor(Palette.soft)
          Text('· 九段分布堆积在左半边，说明大部分词还在短间隔里，属于正常起步阶段')
            .fontSize(11)
            .fontColor(Palette.muted)
          Text('· 如果第 6–9 段（7 天以上）有词，说明长期记忆开始成型')
            .fontSize(11)
            .fontColor(Palette.muted)
          Text('· 七日正确率连续走低，先把难度档退一档，别硬扛')
            .fontSize(11)
            .fontColor(Palette.muted)
        }
        .width('100%')
        .padding(16)
        .alignItems(HorizontalAlign.Start)
        .borderRadius(Metrics.radiusPanel)
        .backgroundColor('rgba(255,255,255,0.03)')

        Blank().height(10)
      }
      .width('100%')
      .padding({ left: Metrics.padPage, right: Metrics.padPage, bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .onClick(() => {
      this.refresh();
    })
  }

  static relative(target: number): string {
    const delta = target - Date.now();
    const abs = Math.abs(delta);
    if (abs < 60000) {
      return '不到 1 分钟后';
    }
    if (abs < 3600000) {
      return `${Math.round(abs / 60000)} 分钟后`;
    }
    if (abs < 86400000) {
      return `${Math.round(abs / 3600000)} 小时后`;
    }
    return `${Math.round(abs / 86400000)} 天后`;
  }
}
