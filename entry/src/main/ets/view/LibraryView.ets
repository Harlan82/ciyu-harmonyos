import { LightButton } from '../component/LightButton';
import { primaryMeaning, Progress, Settings, WordItem } from '../model/Types';
import { WordBank } from '../model/WordBank';
import { scheduler } from '../model/Scheduler';
import { tts } from '../service/Tts';
import { Metrics, Palette } from '../theme/Theme';
import { tapFeedback } from '../util/Haptics';

/** 懒加载数据源：8510 词的列表靠它做增量渲染，避免一次性建满节点。 */
class WordDataSource implements IDataSource {
  private items: WordItem[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): WordItem {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  setItems(items: WordItem[]): void {
    this.items = items;
    this.listeners.forEach((listener: DataChangeListener) => {
      listener.onDataReloaded();
    });
  }

  size(): number {
    return this.items.length;
  }
}

class FilterChip {
  key: string = '';
  label: string = '';
}

/**
 * 词库：检索 + 状态筛选 + 词详情。
 *
 * 8510 词不可能一次性渲染，用 LazyForEach 只为视口内的行建节点；
 * 筛选在内存数组上做，不查库 —— 端上常驻词库的意义就在这里。
 */
@Component
export struct LibraryView {
  @Link settings: Settings;
  @State keyword: string = '';
  @State state: string = 'all';
  @State count: number = 0;
  @State detail: WordItem | null = null;
  @State detailStage: string = '';
  @State detailNext: string = '';
  @State detailLearned: boolean = false;
  private source: WordDataSource = new WordDataSource();
  private searchTimer: number = -1;
  private chips: FilterChip[] = [
    { key: 'all', label: '全部' } as FilterChip,
    { key: 'new', label: '未学' } as FilterChip,
    { key: 'learning', label: '学习中' } as FilterChip,
    { key: 'learned', label: '已学' } as FilterChip,
    { key: 'due', label: '待复习' } as FilterChip
  ];

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    const items = WordBank.filter(this.settings.level, this.keyword, this.state,
      (word: string) => {
        const progress = scheduler.peekProgress(word);
        return progress === undefined ? 0 : progress.learnedAt;
      },
      (word: string) => {
        const progress = scheduler.peekProgress(word);
        return progress === undefined ? 0 : progress.nextReviewAt;
      },
      (word: string) => {
        const progress = scheduler.peekProgress(word);
        return progress === undefined ? 0 : progress.correctTotal;
      },
      1200);
    this.count = items.length;
    this.source.setItems(items);
  }

  /** 未点亮时显示拼对进度，让「背过一次」在列表里看得见。 */
  private progressLabel(word: string): string {
    const progress = scheduler.peekProgress(word);
    if (progress === undefined || progress.learned || progress.correctTotal === 0) {
      return '';
    }
    return `${progress.correctTotal}/5`;
  }

  private openDetail(item: WordItem): void {
    const progress = scheduler.peekProgress(item.word);
    this.detail = item;
    if (progress === undefined || !progress.learned) {
      this.detailLearned = false;
      this.detailStage = '还没开始';
      this.detailNext = '';
    } else {
      this.detailLearned = true;
      this.detailStage = `第 ${progress.reviewStage + 1} 段`;
      this.detailNext = LibraryView.relativeTime(progress.nextReviewAt);
    }
    tapFeedback(this.settings.haptic);
  }

  /** 把时间戳说成人话：差多少 / 过了多少。 */
  static relativeTime(target: number): string {
    if (target <= 0) {
      return '未排期';
    }
    const delta = target - Date.now();
    const abs = Math.abs(delta);
    const minute = 60000;
    const hour = 3600000;
    const day = 86400000;
    let text = '';
    if (abs < minute) {
      text = '不到 1 分钟';
    } else if (abs < hour) {
      text = `${Math.round(abs / minute)} 分钟`;
    } else if (abs < day) {
      text = `${Math.round(abs / hour)} 小时`;
    } else {
      text = `${Math.round(abs / day)} 天`;
    }
    return delta > 0 ? `${text}后` : `已过期 ${text}`;
  }

  @Builder
  Row_(item: WordItem) {
    Row({ space: 10 }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(item.word)
            .fontSize(16)
            .fontColor(Palette.ink)
            .fontWeight(FontWeight.Medium)
          if (item.highFreq) {
            Text('高频')
              .fontSize(9)
              .fontColor(Palette.violet)
              .padding({ left: 5, right: 5, top: 1, bottom: 1 })
              .borderRadius(4)
              .backgroundColor(Palette.violetSoft)
          }
        }

        Text(primaryMeaning(item))
          .fontSize(12)
          .fontColor(Palette.muted)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.progressLabel(item.word).length > 0) {
        Text(this.progressLabel(item.word))
          .fontSize(9)
          .fontColor(Palette.amber)
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .borderRadius(4)
          .backgroundColor('rgba(255,201,120,0.12)')
      }
      Text(`L${item.tier}`)
        .fontSize(9)
        .fontColor(Palette.faint)
      Text(item.phoneticUs.length > 0 ? `/${item.phoneticUs}/` : '')
        .fontSize(10)
        .fontColor(Palette.faint)
        .maxLines(1)
    }
    .width('100%')
    .padding({ top: 11, bottom: 11, left: 14, right: 14 })
    .borderRadius(14)
    .backgroundColor('rgba(255,255,255,0.035)')
    .border({ width: 1, color: 'rgba(255,255,255,0.05)' })
    .onClick(() => {
      this.openDetail(item);
    })
  }

  @Builder
  DetailPanel() {
    Column({ space: 14 }) {
      Row() {
        Column({ space: 4 }) {
          Text(this.detail === null ? '' : this.detail.word)
            .fontSize(28)
            .fontColor(Palette.ink)
            .fontWeight(FontWeight.Medium)
          Text(this.detail === null ? ''
            : (this.detail.phoneticUs.length > 0 ? `/${this.detail.phoneticUs}/` : ''))
            .fontSize(13)
            .fontColor(Palette.muted)
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        LightButton({
          label: '发音',
          variant: 'ghost',
          fontSize: 13,
          onTap: () => {
            if (this.detail !== null) {
              tts.speak(this.detail.word, this.settings.ttsRate);
            }
          }
        })
      }
      .width('100%')

      Divider().color(Palette.lineSoft)

      Column({ space: 8 }) {
        ForEach(this.detail === null ? [] : this.detail.meanings,
          (meaning: string, index: number) => {
            Row({ space: 8 }) {
              Text(`${index + 1}`)
                .fontSize(10)
                .fontColor(Palette.faint)
                .width(14)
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

      Row({ space: 10 }) {
        Text(this.detailLearned ? '已进入复习' : '还没点亮')
          .fontSize(11)
          .fontColor(this.detailLearned ? Palette.mint : Palette.faint)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(7)
          .backgroundColor(this.detailLearned ? 'rgba(124,230,195,0.12)' : 'rgba(255,255,255,0.05)')
        Text(this.detailStage)
          .fontSize(11)
          .fontColor(Palette.soft)
        if (this.detailNext.length > 0) {
          Text(this.detailNext)
            .fontSize(11)
            .fontColor(Palette.amber)
        }
        Blank()
      }
      .width('100%')

      Row({ space: 10 }) {
        LightButton({
          label: '关闭',
          variant: 'ghost',
          grow: true,
          onTap: () => {
            this.detail = null;
          }
        })
        LightButton({
          label: '标记认识',
          variant: 'primary',
          grow: true,
          onTap: () => {
            if (this.detail !== null) {
              scheduler.markKnown(this.detail.id);
              this.detail = null;
              this.reload();
            }
          }
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding(20)
    .borderRadius({ topLeft: 26, topRight: 26 })
    .backgroundColor(Palette.panelSolid)
    .border({ width: 1, color: Palette.panelLine })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          TextInput({ text: this.keyword, placeholder: '搜词或释义' })
            .type(InputType.Normal)
            .fontSize(14)
            .fontColor(Palette.ink)
            .placeholderColor(Palette.faint)
            .caretColor(Palette.lime)
            .height(42)
            .layoutWeight(1)
            .borderRadius(13)
            .backgroundColor('rgba(255,255,255,0.05)')
            .border({ width: 1, color: Palette.line })
            .onChange((value: string) => {
              this.keyword = value;
              // 输入 250ms 内不再变化才真正过滤，避免每个字符都全库扫一遍
              if (this.searchTimer >= 0) {
                clearTimeout(this.searchTimer);
              }
              this.searchTimer = setTimeout(() => {
                this.reload();
                this.searchTimer = -1;
              }, 250);
            })
          Text(`${this.count}`)
            .fontSize(11)
            .fontColor(Palette.faint)
        }
        .width('100%')

        Row({ space: 7 }) {
          ForEach(this.chips, (chip: FilterChip) => {
            Text(chip.label)
              .fontSize(12)
              .fontColor(this.state === chip.key ? '#14240F' : Palette.soft)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(10)
              .backgroundColor(this.state === chip.key ? Palette.lime : 'rgba(255,255,255,0.05)')
              .onClick(() => {
                this.state = chip.key;
                this.reload();
              })
          }, (chip: FilterChip) => chip.key)
          Blank()
        }
        .width('100%')

        List({ space: 7 }) {
          LazyForEach(this.source, (item: WordItem) => {
            ListItem() {
              this.Row_(item)
            }
          }, (item: WordItem) => `${item.id}`)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .cachedCount(6)
      }
      .width('100%')
      .height('100%')
      .padding({ left: Metrics.padPage, right: Metrics.padPage })

      if (this.detail !== null) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(4,10,9,0.55)')
          .onClick(() => {
            this.detail = null;
          })
        this.DetailPanel()
      }
    }
    .width('100%')
    .height('100%')
  }
}
