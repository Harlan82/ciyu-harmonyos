import { common } from '@kit.AbilityKit';
import { curves, window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { AmbientBackground } from '../component/AmbientBackground';
import { ImmersiveLight } from '../component/ImmersiveLight';
import { ExamBank } from '../model/ExamBank';
import { Settings } from '../model/Types';
import { Store } from '../model/Store';
import { WordBank } from '../model/WordBank';
import { scheduler } from '../model/Scheduler';
import { tts } from '../service/Tts';
import { grip, HandSide } from '../util/GripAwareness';
import { StudyView } from '../view/StudyView';
import { LibraryView } from '../view/LibraryView';
import { MemoryView } from '../view/MemoryView';
import { ExamView } from '../view/ExamView';
import { SettingsView } from '../view/SettingsView';
import { LoginView } from '../view/LoginView';
import { Metrics, Motion, Palette } from '../theme/Theme';

/**
 * 导航条单格宽度（vp）。
 *
 * 必须放在模块作用域：ArkTS 的 struct 不支持 static 成员，
 * 之前写成 NAV_ITEM 取到 undefined，滑块宽度算成 NaN 直接不渲染。
 */
const NAV_ITEM: number = 54;

class TabItem {
  title: string = '';
  hint: string = '';
}

/**
 * 主界面。
 *
 * 五个视图：学习台 / 词库 / 记忆曲线 / 408 真题 / 设置。
 * 浮动导航条跟随智感握姿 —— 左手握持靠左，右手靠右，双手或未检测到则居中。
 *
 * 生命周期上的顺序很重要：先把词库、题库索引进内存，再开库读进度，
 * 最后才让视图渲染，否则首屏会闪一次「0 词」。
 */
@Entry
@Component
struct Index {
  @State active: number = 0;
  @State side: number = HandSide.Unknown;
  @State settings: Settings = new Settings();
  @State ready: boolean = false;
  @State loggedIn: boolean = false;
  @State username: string = '';
  @State bootText: string = '正在展开词库…';
  @State bootError: string = '';
  @State gripLabel: string = '未检测到握持';
  @State wordCount: number = 0;
  @State ttsReady: boolean = false;
  @State navShift: number = 0;
  /** 拖拽中：圆点改由手指位置驱动，松手后吸附到最近一格。 */
  @State dragging: boolean = false;
  @State dragX: number = 0;
  @State dragIndex: number = 0;
  /** 拖拽结束后短暂屏蔽点击，避免松手瞬间的 onClick 把 active 又改掉。 */
  private suppressClickUntil: number = 0;
  private dragStartX: number = 0;
  /** 状态栏高度（vp）。沉浸式布局下必须自己让出来，否则页头被时间/电量压住。 */
  @State topInset: number = 0;
  private controller: TabsController = new TabsController();
  private windowRef: window.Window | null = null;
  // 单字标签：字少才能把字号做大、把单格压窄，滑动位移也更明显
  private tabs: TabItem[] = [
    { title: '学', hint: '' } as TabItem,
    { title: '库', hint: '' } as TabItem,
    { title: '记', hint: '' } as TabItem,
    { title: '考', hint: '' } as TabItem,
    { title: '设', hint: '' } as TabItem
  ];

  aboutToAppear(): void {
    this.boot();
    grip.start((value: HandSide) => {
      this.side = value;
      this.gripLabel = Index.sideText(value);
    });
  }

  aboutToDisappear(): void {
    grip.stop();
    tts.release();
    Store.flush();
  }

  /** 让出一帧：否则整段同步初始化会占满主线程，进度文案根本来不及绘制。 */
  private static yieldFrame(): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, 24);
    });
  }

  static sideText(side: HandSide): string {
    if (side === HandSide.Left) {
      return '左手握持 · 导航靠左';
    }
    if (side === HandSide.Right) {
      return '右手握持 · 导航靠右';
    }
    if (side === HandSide.Both) {
      return '双手握持 · 导航居中';
    }
    return '未检测到握持';
  }

  private async boot(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      this.bootText = '正在载入 8510 个词…';
      await Index.yieldFrame();
      this.wordCount = WordBank.load(context);
      this.bootText = '正在整理真题…';
      await Index.yieldFrame();
      ExamBank.load(context);

      // 账号库先起，拿到「上次登录的人」再决定进主界面还是登录页
      await Store.initAccounts(context);
      const last = await Store.getMeta('current_user');
      if (last.length > 0) {
        const account = await Store.findAccount(last);
        if (account !== null) {
          await this.enterApp(context, last);
          return;
        }
      }
      this.bootText = '就绪';
      this.ready = true;
      this.loggedIn = false;
      this.applyWindow();
    } catch (error) {
      const err = error as BusinessError;
      this.bootError = `${err.message}`;
      console.error(`[boot] ${err.message}`);
    }
  }

  /** 登录成功后进入主界面：按账号切库、读设置、恢复出词池。 */
  private async enterApp(context: common.UIAbilityContext, username: string): Promise<void> {
    try {
      this.bootText = '正在读取学习记录…';
      await Index.yieldFrame();
      await Store.init(context, username);
      // 导入的题目存在库里，必须等 RdbStore 就绪之后再读
      await ExamBank.loadCustom();
      this.settings = await Store.getSettings();
      await scheduler.boot(this.settings.level, this.settings.tier);
      await Index.yieldFrame();
      this.username = username;
      this.loggedIn = true;
      this.bootText = '就绪';
      this.ready = true;
      this.applyWindow();
      if (this.settings.ttsEnabled) {
        tts.init().then((ok: boolean) => {
          this.ttsReady = ok;
        });
      }
    } catch (error) {
      const err = error as BusinessError;
      this.bootError = `${err.message}`;
      console.error(`[enterApp] ${err.message}`);
    }
  }

  /** 退出登录：清掉「上次登录」标记并关掉当前账号的库。 */
  private async logout(): Promise<void> {
    await Store.setMeta('current_user', '');
    await Store.closeStudy();
    this.loggedIn = false;
    this.active = 0;
  }

  /** 窗口侧：沉浸式布局 + 学习模式下保持常亮。 */
  private applyWindow(): void {
    try {
      window.getLastWindow(getContext(this)).then((win: window.Window) => {
        this.windowRef = win;
        win.setWindowLayoutFullScreen(true).catch((error: BusinessError) => {
          console.warn(`[window] ${error.message}`);
        });
        try {
          const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          this.topInset = px2vp(area.topRect.height);
        } catch (error) {
          this.topInset = 0;
        }
        this.applyKeepScreen();
      }).catch((error: BusinessError) => {
        console.warn(`[window] ${error.message}`);
      });
    } catch (error) {
      console.warn('[window] 不可用');
    }
  }

  private applyKeepScreen(): void {
    const win = this.windowRef;
    if (win === null) {
      return;
    }
    const shouldKeep = this.settings.studyMode && this.active === 0;
    win.setWindowKeepScreenOn(shouldKeep).catch((error: BusinessError) => {
      console.warn(`[window] 常亮设置失败: ${error.message}`);
    });
  }

  private navJustify(): FlexAlign {
    if (this.side === HandSide.Left) {
      return FlexAlign.Start;
    }
    if (this.side === HandSide.Right) {
      return FlexAlign.End;
    }
    return FlexAlign.Center;
  }

  private switchTo(index: number): void {
    if (Date.now() < this.suppressClickUntil) {
      return;
    }
    if (this.active === index) {
      return;
    }
    // 滑块的位置由 this.active 推导，所以只要把这次赋值包进 animateTo，
    // position 就会像 CSS transition 一样补间过去。
    animateTo({ duration: 320, curve: curves.springMotion(0.34, 0.86) }, () => {
      this.active = index;
    });
    this.controller.changeIndex(index);
    this.applyKeepScreen();
  }

  @Builder
  Header() {
    Row({ space: 10 }) {
      Row({ space: 3 }) {
        Text('词屿')
          .fontSize(19)
          .fontColor(Palette.lime)
          .fontWeight(FontWeight.Medium)
        Text('· WORD ISLE')
          .fontSize(9)
          .fontColor(Palette.faint)
          .letterSpacing(0.6)
      }
      Blank()
      Text(this.gripLabel)
        .fontSize(10)
        .fontColor(this.side === HandSide.Unknown ? Palette.faint : Palette.mint)
    }
    .width('100%')
    .padding({
      left: Metrics.padPage,
      right: Metrics.padPage,
      top: 10 + this.topInset,
      bottom: 4
    })
  }

  /**
   * 导航条尺寸全部写死，不依赖 onAreaChange 实测。
   *
   * 上一版靠 onAreaChange 拿容器宽度来算滑块位置，实测没回填（navWidth 停在 0），
   * 于是滑块整块不渲染；宽度又用了 100%，撑成一条长条。
   * 现在每格固定 60vp，容器 = 5×60 + 2×5 内边距 = 310vp，
   * 滑块位置 = active × 60，纯算术，任何屏宽都一致。
   */
  private static readonly NAV_ITEM: number = 60;

  private navTotalWidth(): number {
    return NAV_ITEM * this.tabs.length + 8;
  }

  /** 滑块左边缘：容器内边距 4 + 第 active 格 + 格内居中偏移。 */
  private thumbX(): number {
    return 4 + this.active * NAV_ITEM + (NAV_ITEM - 46) / 2;
  }

  /** 第 index 格的圆心。 */
  private itemCenter(index: number): number {
    return 4 + index * NAV_ITEM + NAV_ITEM / 2;
  }

  /** 手指位置 → 圆点左边缘（夹在首尾之间，拖不出胶囊）。 */
  private clampThumb(x: number): number {
    const min = this.itemCenter(0) - 23;
    const max = this.itemCenter(this.tabs.length - 1) - 23;
    return Math.min(Math.max(x - 23, min), max);
  }

  /** 圆点左边缘 → 最近的格子。 */
  private nearestIndex(left: number): number {
    const offset = left - (this.itemCenter(0) - 23);
    const index = Math.round(offset / NAV_ITEM);
    return Math.min(Math.max(index, 0), this.tabs.length - 1);
  }

  /** 当前该高亮哪一格：拖拽时跟手指，否则跟 active。 */
  private selectedIndex(): number {
    return this.dragging ? this.dragIndex : this.active;
  }

  /** 圆点当前左边缘。 */
  private currentThumbX(): number {
    return this.dragging ? this.dragX : this.thumbX();
  }

  /**
   * 导航条触摸处理：按下抓起圆点 → 跟随移动 → 松手吸附。
   * 用 onTouch 而不是 PanGesture，是因为要同时保留点击切页（onTouch 不消费事件）。
   */
  private onNavTouch(event: TouchEvent): void {
    if (event.touches.length === 0) {
      return;
    }
    const x: number = event.touches[0].x;
    if (event.type === TouchType.Down) {
      this.dragging = true;
      this.dragStartX = x;
      this.dragX = this.clampThumb(x);
      this.dragIndex = this.nearestIndex(this.dragX);
      return;
    }
    if (event.type === TouchType.Move) {
      this.dragX = this.clampThumb(x);
      this.dragIndex = this.nearestIndex(this.dragX);
      return;
    }
    // Up / Cancel：吸附到最近一格，圆点从手指位置弹回格心
    if (Math.abs(x - this.dragStartX) > 6) {
      this.suppressClickUntil = Date.now() + 260;
    }
    const target = this.nearestIndex(this.clampThumb(x));
    animateTo({ duration: 280, curve: curves.springMotion(0.36, 0.9) }, () => {
      this.dragging = false;
      this.active = target;
    });
    this.controller.changeIndex(target);
    this.applyKeepScreen();
  }

  /**
   * 导航条。
   *
   * 之前滑块不显示，根因是外层 Stack 同时挂了 backgroundBlurStyle + clip(true)，
   * 第一层子节点被材质层吞掉了。现在拆成三层、且**外层不裁剪**：
   *   1) 材质层：自己裁剪自己
   *   2) 滑块：绝对定位 position({x})，x 由 active 推导
   *   3) 文字层
   * 位置补间走 animateTo（switchTo 里包了一层），等价于 CSS 的
   * position:absolute + transition: transform。
   */
  @Builder
  NavBar() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 1) 材质底
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(32)
        .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, {
          colorMode: ThemeColorMode.DARK,
          scale: 0.9
        })
        .border({ width: 1, color: 'rgba(255,255,255,0.16)' })
        .clip(true)

      // 2) 滑块
      Column()
        .width(46)
        .height(46)
        .borderRadius(23)
        .linearGradient({
          angle: 170,
          colors: [['#E6FFA6', 0], [Palette.lime, 0.5], ['#AEE348', 1]]
        })
        .border({ width: 1, color: 'rgba(255,255,255,0.38)' })
        .shadow({ radius: 12, color: 'rgba(215,255,122,0.5)', offsetX: 0, offsetY: 3 })
        .position({ x: this.currentThumbX(), y: 9 })
        .scale({ x: this.dragging ? 1.08 : 1, y: this.dragging ? 1.08 : 1 })

      // 3) 文字
      Row() {
        ForEach(this.tabs, (tab: TabItem, index: number) => {
          Column() {
            Text(tab.title)
              .fontSize(18)
              .fontColor(this.selectedIndex() === index ? '#14240F' : Palette.soft)
              .fontWeight(this.selectedIndex() === index ? FontWeight.Medium : FontWeight.Normal)
          }
          .width(NAV_ITEM)
          .height(64)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.switchTo(index);
          })
        }, (tab: TabItem, index: number) => `${index}-${tab.title}`)
      }
      .height(64)
      .padding({ left: 4, right: 4 })
    }
    .width(this.navTotalWidth())
    .height(64)
    .shadow({ radius: 24, color: 'rgba(0,0,0,0.38)', offsetX: 0, offsetY: 10 })
    .translate({ x: this.navShift })
    .onTouch((event: TouchEvent) => {
      this.onNavTouch(event);
    })
  }

  @Builder
  BootScreen() {
    Column({ space: 14 }) {
      LoadingProgress()
        .width(38)
        .height(38)
        .color(Palette.lime)
      Text(this.bootError.length > 0 ? '启动遇到问题' : '词屿')
        .fontSize(17)
        .fontColor(Palette.ink)
      Text(this.bootError.length > 0 ? this.bootError : this.bootText)
        .fontSize(11)
        .fontColor(this.bootError.length > 0 ? Palette.danger : Palette.muted)
        .textAlign(TextAlign.Center)
        .padding({ left: 30, right: 30 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      AmbientBackground({ saveEnergy: this.settings.saveEnergy })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])

      if (!this.ready) {
        this.BootScreen()
      } else if (!this.loggedIn) {
        LoginView({
          onDone: (name: string) => {
            const context = getContext(this) as common.UIAbilityContext;
            this.enterApp(context, name);
          }
        })
      } else {
        Column() {
          this.Header()

          Tabs({ barPosition: BarPosition.End, controller: this.controller }) {
            TabContent() {
              StudyView({ settings: $settings })
            }

            TabContent() {
              LibraryView({ settings: $settings })
            }

            TabContent() {
              MemoryView({ settings: $settings })
            }

            TabContent() {
              ExamView({ settings: $settings })
            }

            TabContent() {
              SettingsView({
                settings: $settings,
                username: this.username,
                onLogout: () => {
                  this.logout();
                },
                gripLabel: this.gripLabel,
                ttsAvailable: this.ttsReady,
                onChange: () => {
                  Store.saveSettings(this.settings);
                  this.applyKeepScreen();
                },
                onLevelChange: () => {
                  scheduler.setLevel(this.settings.level);
                  scheduler.setTier(this.settings.tier);
                  Store.saveSettings(this.settings);
                }
              })
            }
          }
          .barHeight(0)
          .scrollable(false)
          .layoutWeight(1)
          // 给悬浮导航条留出空间，内容不会被遮住
          .padding({ bottom: 78 })
          .onChange((index: number) => {
            this.active = index;
            this.applyKeepScreen();
          })
        }
        .width('100%')
        .height('100%')

        Row() {
          this.NavBar()
        }
        .width('100%')
        .padding({ left: Metrics.padPage, right: Metrics.padPage, bottom: 34 })
        .justifyContent(this.navJustify())
        .animation({ duration: Motion.slow, curve: Curve.FastOutSlowIn })
      }

      // 沉浸光感：光随指动，盖在最上层但不吃事件
      ImmersiveLight({ active: this.ready && !this.settings.saveEnergy })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Palette.bgBottom)
  }
}
