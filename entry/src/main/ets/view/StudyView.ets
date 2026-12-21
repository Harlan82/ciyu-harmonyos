import { curves, promptAction } from '@kit.ArkUI';
import { LightButton } from '../component/LightButton';
import { AnswerResult, Card, PassStat, Settings, Stats } from '../model/Types';
import { scheduler } from '../model/Scheduler';
import { tts } from '../service/Tts';
import { Metrics, Motion, Palette } from '../theme/Theme';
import { tapFeedback, verdictFeedback } from '../util/Haptics';

/**
 * 学习台。
 *
 * 一次只推进一张卡，规则与桌面版一致：新词看着词形拼 5 次点亮，
 * 点亮后进入九段复习；复习卡先藏词形，只给释义让用户回忆。
 *
 * 关键行为（这次重写专门修的）：到点的复习只在「当前这张答完」之后才出现，
 * 不会把手里正在拼的词顶掉。界面上用一枚「N 个待复习」的提示先告诉你它排队了。
 */
@Component
export struct StudyView {
  @Link settings: Settings;
  @State card: Card | null = null;
  @State inputText: string = '';
  @State result: AnswerResult | null = null;
  @State stats: Stats = new Stats();
  @State pass: PassStat = new PassStat();
  @State cardScale: number = 1;
  @State hintText: string = '';
  @State hintCount: number = 0;
  @State cardOpacity: number = 0;
  @State cardShift: number = 18;
  @State flash: number = 0;
  @State flashTone: string = 'rgba(215,255,122,0)';
  @State empty: boolean = false;
  private controller: TextInputController = new TextInputController();

  aboutToAppear(): void {
    this.refreshStats();
    // 若上一张卡已作答但用户还没点「下一张」，优先恢复现场，
    // 避免页面被重建后直接跳到下一个词、把结果面板吞掉。
    const pendingCard = scheduler.pendingCard();
    const pendingResult = scheduler.pendingResult();
    if (pendingCard !== null && pendingResult !== null) {
      this.card = pendingCard;
      this.result = pendingResult;
      this.empty = false;
      this.cardOpacity = 1;
      this.cardShift = 0;
      this.cardScale = 1;
      return;
    }
    this.loadCard(false);
    if (this.settings.ttsEnabled) {
      tts.init().then((ok: boolean) => {
        if (!ok) {
          console.warn('[study] 本机没有可用的语音引擎');
        }
      });
    }
  }

  private refreshStats(): void {
    this.stats = scheduler.stats();
    scheduler.passStat().then((stat: PassStat) => {
      this.pass = stat;
    });
  }

  private loadCard(force: boolean): void {
    const next = scheduler.nextCard(force);
    this.card = next;
    this.empty = next === null;
    this.result = null;
    this.inputText = '';
    this.hintText = '';
    this.hintCount = 0;
    if (next !== null) {
      // 弹簧曲线：比 EaseOut 更有「落位」的物理感，换卡节奏更利落
      this.cardOpacity = 0;
      this.cardShift = 26;
      this.cardScale = 0.97;
      animateTo({ duration: 420, curve: curves.springMotion(0.38, 0.86) }, () => {
        this.cardOpacity = 1;
        this.cardShift = 0;
        this.cardScale = 1;
      });
      if (this.settings.ttsEnabled && next.kind === 'new') {
        tts.speak(next.item.word, this.settings.ttsRate);
      }
    }
    this.refreshStats();
  }

  private submit(): void {
    const card = this.card;
    // 已经判过就不再判：回车与按钮可能连着触发两次，
    // 第二次会拿到「这张卡已经提交过了」并覆盖掉第一次的有效结果。
    if (card === null || this.result !== null) {
      return;
    }
    if (this.inputText.trim().length === 0) {
      promptAction.showToast({ message: '先写点什么，再对答案', duration: 1200 });
      return;
    }
    const result = scheduler.answer(card.item.id, this.inputText);
    if (result.answer.length === 0) {
      return;
    }
    this.result = result;
    this.controller.stopEditing();
    this.flashTone = result.correct ? 'rgba(215,255,122,0.9)' : 'rgba(255,155,147,0.9)';
    this.flash = 1;
    animateTo({ duration: 520, curve: Curve.EaseOut }, () => {
      this.flash = 0;
    });
    verdictFeedback(this.settings.haptic, result.correct);
    if (this.settings.ttsEnabled) {
      tts.speak(result.answer, this.settings.ttsRate);
    }
    this.refreshStats();
  }

  private advance(): void {
    tapFeedback(this.settings.haptic);
    this.loadCard(true);
  }

  private skip(): void {
    scheduler.skip();
    tapFeedback(this.settings.haptic);
    this.loadCard(true);
  }

  private markKnown(): void {
    const card = this.card;
    if (card === null) {
      return;
    }
    scheduler.markKnown(card.item.id);
    promptAction.showToast({ message: '已放进复习队列，12 小时后再见', duration: 1500 });
    this.loadCard(true);
  }

  private revealHint(): void {
    const revealed = scheduler.useHint();
    this.hintText = revealed;
    this.hintCount = revealed.length;
    tapFeedback(this.settings.haptic);
    this.refreshStats();
  }

  private speak(): void {
    const card = this.card;
    if (card === null) {
      return;
    }
    if (!this.settings.ttsEnabled) {
      promptAction.showToast({ message: '发音已在设置里关闭', duration: 1200 });
      return;
    }
    if (!tts.isAvailable()) {
      promptAction.showToast({ message: '本机没有可用的语音引擎，先在设置里打开发音试试', duration: 1800 });
      return;
    }
    tts.speak(card.item.word, this.settings.ttsRate);
  }

  /** 复习卡在作答前藏起词形，用下划线示意长度；提示过的字母会亮出来。 */
  /** 卡片类型标签：新词 / 学习中 / 复习。 */
  private cardLabel(): string {
    const card = this.card;
    if (card === null) {
      return '';
    }
    if (card.kind === 'review') {
      return '复习';
    }
    if (card.kind === 'learning' || card.kind === 'relearn') {
      return `学习中 ${card.progress.correctTotal}/5`;
    }
    return '新词';
  }

  private maskedWord(): string {
    const card = this.card;
    if (card === null) {
      return '';
    }
    const word = card.item.word;
    const reveal = Math.min(this.hintCount, word.length);
    let out = '';
    for (let i = 0; i < word.length; i++) {
      if (i < reveal) {
        out += word.charAt(i);
      } else {
        out += '·';
      }
    }
    return out;
  }

  /** 词性列表 / 释义列表：包一层方法，避免在 build 里出现三元表达式导致的类型推断歧义。 */
  private posList(): string[] {
    return this.card === null ? [] : this.card.item.pos;
  }

  private meaningList(): string[] {
    return this.card === null ? [] : this.card.item.meanings.slice(0, 4);
  }

  @Builder
  TopBar() {
    Row({ space: 14 }) {
      Stack() {
        Progress({
          value: Math.min(this.stats.todayAttempts, this.settings.dailyGoal),
          total: Math.max(this.settings.dailyGoal, 1),
          type: ProgressType.Ring
        })
          .width(56)
          .height(56)
          .color(Palette.lime)
          .backgroundColor('rgba(255,255,255,0.09)')
          .style({ strokeWidth: 5 })
        Text(`${Math.min(100, Math.round(this.stats.todayAttempts * 100 /
          Math.max(this.settings.dailyGoal, 1)))}%`)
          .fontSize(12)
          .fontColor(Palette.ink)
          .fontWeight(FontWeight.Medium)
      }

      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text('今日')
            .fontSize(11)
            .fontColor(Palette.muted)
          Text(`${this.stats.todayAttempts}`)
            .fontSize(19)
            .fontColor(Palette.ink)
            .fontWeight(FontWeight.Medium)
          Text(`/ ${this.settings.dailyGoal} 张`)
            .fontSize(11)
            .fontColor(Palette.muted)
        }

        Row({ space: 10 }) {
          Text(`正确率 ${this.stats.todayAccuracy}%`)
            .fontSize(11)
            .fontColor(this.stats.todayAccuracy >= 80 ? Palette.mint : Palette.soft)
          Text(`连续 ${this.stats.streakDays} 天`)
            .fontSize(11)
            .fontColor(Palette.soft)
          Text(`已学 ${this.stats.learned}`)
            .fontSize(11)
            .fontColor(Palette.mint)
          Text(`学习中 ${this.stats.learning}`)
            .fontSize(11)
            .fontColor(Palette.soft)
          Text(`通过率 ${this.pass.passRate}%`)
            .fontSize(11)
            .fontColor(this.pass.passRate >= 70 ? Palette.lime : Palette.amber)
            .fontWeight(FontWeight.Medium)
        }
      }
      .alignItems(HorizontalAlign.Start)

      Blank()

      if (this.stats.due > 0 && this.card !== null && this.card.kind !== 'review') {
        Row({ space: 4 }) {
          Text(`${this.stats.due}`)
            .fontSize(12)
            .fontColor(Palette.amber)
            .fontWeight(FontWeight.Medium)
          Text('个待复习')
            .fontSize(10)
            .fontColor(Palette.amber)
        }
        .padding({ left: 9, right: 9, top: 5, bottom: 5 })
        .borderRadius(10)
        .backgroundColor('rgba(255,201,120,0.14)')
        .border({ width: 1, color: 'rgba(255,201,120,0.32)' })
      }
    }
    .width('100%')
    .padding({ top: 4, bottom: 2 })
  }

  @Builder
  CardFace() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text(this.card === null ? '' : this.cardLabel())
          .fontSize(10)
          .fontColor(this.card !== null && this.card.kind === 'review' ? Palette.amber : Palette.mint)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor(this.card !== null && this.card.kind === 'review'
            ? 'rgba(255,201,120,0.14)' : 'rgba(124,230,195,0.12)')

        if (this.card !== null && this.card.item.highFreq) {
          Text('高频')
            .fontSize(10)
            .fontColor(Palette.violet)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
            .backgroundColor(Palette.violetSoft)
        }
        Blank()
        if (this.card !== null && this.card.kind === 'review') {
          Text(`第 ${this.card.progress.reviewStage + 1} 段 · ${this.card.dueLabel}`)
            .fontSize(10)
            .fontColor(Palette.faint)
        }
      }
      .width('100%')

      // 词形：新词直接给，复习卡藏起来
      Text(this.card === null ? '' : (this.result !== null || !this.card.hidden
        ? this.card.item.word : this.maskedWord()))
        .fontSize(this.card !== null && this.card.hidden && this.result === null ? 34 : 40)
        .fontColor(this.result !== null
          ? (this.result.correct ? Palette.lime : Palette.danger)
          : Palette.ink)
        .fontWeight(FontWeight.Medium)
        .letterSpacing(this.card !== null && this.card.hidden && this.result === null ? 6 : 0)
        .textAlign(TextAlign.Center)
        .width('100%')

      Text(this.card === null ? '' :
        (this.card.item.phoneticUs.length > 0 ? `/${this.card.item.phoneticUs}/` : ''))
        .fontSize(13)
        .fontColor(Palette.muted)
        .width('100%')
        .textAlign(TextAlign.Center)

      Row({ space: 6 }) {
        ForEach(this.posList(), (pos: string) => {
          Text(pos)
            .fontSize(10)
            .fontColor(Palette.mint)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor('rgba(124,230,195,0.10)')
        }, (pos: string, index: number) => `${pos}-${index}`)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)

      Divider()
        .color(Palette.lineSoft)
        .margin({ top: 2, bottom: 2 })

      Column({ space: 7 }) {
        ForEach(this.meaningList(),
          (meaning: string, index: number) => {
            Row({ space: 7 }) {
              Text(`${index + 1}`)
                .fontSize(9)
                .fontColor(Palette.faint)
                .width(12)
                .textAlign(TextAlign.Center)
              Text(meaning)
                .fontSize(14)
                .fontColor(Palette.soft)
                .layoutWeight(1)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
          }, (meaning: string, index: number) => `${index}-${meaning.length}`)
      }
      .width('100%')

      if (this.hintText.length > 0 && this.result === null) {
        Text(`提示：${this.hintText}…`)
          .fontSize(12)
          .fontColor(Palette.amber)
          .width('100%')
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .padding(20)
    .borderRadius(Metrics.radiusCard)
    .backgroundColor(Palette.panel)
    .border({
      width: 1 + this.flash,
      color: this.flash > 0.02 ? this.flashTone : Palette.panelLine
    })
    .shadow(this.flash > 0.02
      ? { radius: 26 * this.flash, color: this.flashTone, offsetX: 0, offsetY: 0 }
      : { radius: 0, color: 'rgba(0,0,0,0)', offsetX: 0, offsetY: 0 })
    .opacity(this.cardOpacity)
    .translate({ y: this.cardShift })
    .scale({ x: this.cardScale, y: this.cardScale })
  }

  @Builder
  InputArea() {
    Column({ space: 12 }) {
      TextInput({ text: this.inputText, placeholder: '在这里拼出这个词' })
        .type(InputType.Normal)
        .enterKeyType(EnterKeyType.Done)
        .caretColor(Palette.lime)
        .fontSize(17)
        .fontColor(Palette.ink)
        .placeholderColor(Palette.faint)
        .textAlign(TextAlign.Center)
        .height(52)
        .borderRadius(16)
        .backgroundColor('rgba(255,255,255,0.05)')
        .border({ width: 1, color: Palette.line })
        .onChange((value: string) => {
          this.inputText = value;
        })
        .onSubmit(() => {
          this.submit();
        })

      Row({ space: 8 }) {
        LightButton({
          label: '提示',
          variant: 'ghost',
          fontSize: 13,
          grow: true,
          onTap: () => {
            this.revealHint();
          }
        })
        LightButton({
          label: '发音',
          variant: 'ghost',
          fontSize: 13,
          grow: true,
          onTap: () => {
            this.speak();
          }
        })
        LightButton({
          label: '跳过',
          variant: 'ghost',
          fontSize: 13,
          grow: true,
          onTap: () => {
            this.skip();
          }
        })
        LightButton({
          label: '认识',
          variant: 'ghost',
          fontSize: 13,
          grow: true,
          onTap: () => {
            this.markKnown();
          }
        })
      }
      .width('100%')

      LightButton({
        label: '对答案',
        variant: 'primary',
        expand: true,
        fontSize: 15,
        onTap: () => {
          this.submit();
        }
      })
    }
  }

  @Builder
  ResultArea() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(this.result === null ? '' : (this.result.correct ? '✓ 拼对了' : '✕ 差一点'))
          .fontSize(16)
          .fontColor(this.result !== null && this.result.correct ? Palette.lime : Palette.danger)
          .fontWeight(FontWeight.Medium)
        Blank()
        if (this.result !== null && this.result.masteredNow) {
          Text('点亮')
            .fontSize(10)
            .fontColor('#14240F')
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(7)
            .backgroundColor(Palette.lime)
        }
        if (this.result !== null && this.result.forgottenNow) {
          Text('回到学习队列')
            .fontSize(10)
            .fontColor(Palette.amber)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .borderRadius(7)
            .backgroundColor('rgba(255,201,120,0.16)')
        }
      }
      .width('100%')

      if (this.result !== null && !this.result.correct) {
        Row({ space: 8 }) {
          Text('正确拼写')
            .fontSize(11)
            .fontColor(Palette.muted)
          Text(this.result.answer)
            .fontSize(19)
            .fontColor(Palette.lime)
            .fontWeight(FontWeight.Medium)
          Blank()
          Text(`你写的「${this.result.input}」`)
            .fontSize(11)
            .fontColor(Palette.faint)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
      }

      Text(this.result === null ? '' : this.result.scheduleLabel)
        .fontSize(12)
        .fontColor(Palette.soft)
        .width('100%')

      LightButton({
        label: this.stats.due > 0 && this.card !== null && this.card.kind !== 'review'
          ? `下一张（还有 ${this.stats.due} 个待复习）` : '下一张',
        variant: 'primary',
        expand: true,
        fontSize: 15,
        onTap: () => {
          this.advance();
        }
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(Metrics.radiusPanel)
    .backgroundColor(Palette.panelSoft)
    .border({ width: 1, color: Palette.lineSoft })
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.EaseOut })
        .combine(TransitionEffect.translate({ y: 16 }))
        .combine(TransitionEffect.scale({ x: 0.98, y: 0.98 })),
      TransitionEffect.OPACITY.animation({ duration: 120, curve: Curve.EaseIn })
    ))
  }

  @Builder
  EmptyState() {
    Column({ space: 12 }) {
      Text('这一组已经清空')
        .fontSize(18)
        .fontColor(Palette.ink)
      Text('换个难度档，或者去词库挑几个词重新开始')
        .fontSize(12)
        .fontColor(Palette.muted)
        .textAlign(TextAlign.Center)
      LightButton({
        label: '看看待复习',
        variant: 'ghost',
        onTap: () => {
          this.loadCard(true);
        }
      })
    }
    .width('100%')
    .padding(28)
    .borderRadius(Metrics.radiusCard)
    .backgroundColor(Palette.panel)
  }

  build() {
    Column({ space: 14 }) {
      this.TopBar()

      if (this.empty || this.card === null) {
        Blank()
        this.EmptyState()
        Blank()
      } else {
        Scroll() {
          Column({ space: 14 }) {
            this.CardFace()

            Divider()
              .color(Palette.lineSoft)

            if (this.result === null) {
              this.InputArea()
            } else {
              this.ResultArea()
            }
          }
          .width('100%')
          .padding({ bottom: 12 })
        }
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .align(Alignment.Top)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: Metrics.padPage, right: Metrics.padPage })
    .alignItems(HorizontalAlign.Start)
  }
}
