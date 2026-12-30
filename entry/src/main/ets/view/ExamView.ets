import { display, promptAction } from '@kit.ArkUI';
import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { LightButton } from '../component/LightButton';
import { RawImage } from '../component/RawImage';
import { ExamBank, ImportResult } from '../model/ExamBank';
import {
  ExamPosition, ExamQuestion, ExamRecord, KINDS, KindOption, Settings, SUBJECTS, SubjectOption, subjectLabel
} from '../model/Types';
import { Store } from '../model/Store';
import { Metrics, Palette } from '../theme/Theme';
import { tapFeedback, verdictFeedback } from '../util/Haptics';

/**
 * 真题练习。
 *
 * 与原版对齐的完整能力：
 *   · 科目（101/201/301/408，未导入的科目保留入口）、年份、题型三个筛选
 *   · 导入题库（JSON，规则与原版一致），导入后立刻可按科目刷
 *   · 错题本按科目统计，答错自动入、答对自动出、也可手动移出
 *   · 材料题（passage）、文本题、扫描图题三种形态共存
 *
 * 交互上专门改了一处：**单选题点下去立刻判分并展开解析**，
 * 不再需要「交卷」这一步；多选题选完再点「确认答案」。
 */
@Component
export struct ExamView {
  @Link settings: Settings;
  @State subject: string = '';
  @State year: number = 0;
  @State kind: string = '';
  @State mode: string = 'practice';
  @State list: ExamQuestion[] = [];
  @State currentQ: ExamQuestion | null = null;
  @State index: number = 0;
  @State selected: string[] = [];
  @State revealed: boolean = false;
  @State correctCount: number = 0;
  @State wrongIds: string[] = [];
  @State loading: boolean = true;
  @State totalWrong: number = 0;
  @State zoom: number = 1;
  @State viewerPath: string = '';
  @State maxImage: number = 320;
  @State importBusy: boolean = false;
  @State subjectCounts: string = '';
  private records: Map<string, ExamRecord> = new Map<string, ExamRecord>();
  private positionTimer: number = -1;

  aboutToAppear(): void {
    try {
      const heightPx = display.getDefaultDisplaySync().height;
      const vp = px2vp(heightPx);
      this.maxImage = Math.max(200, Math.min(420, Math.round(vp * 0.32)));
    } catch (error) {
      this.maxImage = 320;
    }
    this.bootstrap();
  }

  aboutToDisappear(): void {
    this.persistPosition();
  }

  private async bootstrap(): Promise<void> {
    this.records = await Store.loadExamRecords();
    this.wrongIds = await Store.loadWrong();
    this.totalWrong = this.wrongIds.length;
    const raw = await Store.getPosition();
    const position = new ExamPosition();
    if (raw.length > 0) {
      try {
        const parsed = JSON.parse(raw) as ExamPosition;
        position.subject = parsed.subject ?? '';
        position.year = parsed.year ?? 0;
        position.kind = parsed.kind ?? '';
        position.mode = parsed.mode ?? 'practice';
        position.index = parsed.index ?? 0;
        position.qid = parsed.qid ?? '';
      } catch (error) {
        console.warn('[exam] 位置解析失败');
      }
    }
    this.subject = position.subject;
    this.year = position.year;
    this.kind = position.kind;
    this.mode = position.mode === 'wrong' ? 'wrong' : 'practice';
    this.rebuild(position.qid, position.index);
    this.loading = false;
  }

  /** 筛选条件变化后重建列表，尽量停在同一道题上。 */
  private rebuild(preferId: string, fallbackIndex: number): void {
    const list = ExamBank.filter(this.subject, this.year, this.kind,
      this.mode === 'wrong', this.wrongIds);
    this.list = list;
    let index = 0;
    if (preferId.length > 0) {
      for (let i = 0; i < list.length; i++) {
        if (list[i].id === preferId) {
          index = i;
          break;
        }
      }
    } else if (fallbackIndex > 0) {
      index = Math.min(fallbackIndex, Math.max(list.length - 1, 0));
    }
    this.index = index;
    this.currentQ = list.length === 0 ? null : list[index];
    this.restoreAnswer();
    this.refreshSubjectCounts();
  }

  private refreshSubjectCounts(): void {
    const counts = ExamBank.counts();
    const parts: string[] = [];
    SUBJECTS.forEach((item: SubjectOption) => {
      if (item.id.length === 0) {
        return;
      }
      const value = counts.get(item.id);
      parts.push(`${item.id}:${value === undefined ? 0 : value}`);
    });
    this.subjectCounts = parts.join(' · ');
  }

  private restoreAnswer(): void {
    const current = this.currentQ;
    if (current === null) {
      this.selected = [];
      this.revealed = false;
      return;
    }
    const record = this.records.get(current.id);
    if (record !== undefined) {
      this.selected = [record.selected];
      this.revealed = true;
    } else {
      this.selected = [];
      this.revealed = false;
    }
  }

  private persistPosition(): void {
    const current = this.currentQ;
    const position = new ExamPosition();
    position.subject = this.subject;
    position.year = this.year;
    position.kind = this.kind;
    position.mode = this.mode;
    position.index = this.index;
    position.qid = current === null ? '' : current.id;
    Store.savePosition(JSON.stringify(position));
  }

  private schedulePersist(): void {
    if (this.positionTimer >= 0) {
      clearTimeout(this.positionTimer);
    }
    this.positionTimer = setTimeout(() => {
      this.persistPosition();
      this.positionTimer = -1;
    }, 400);
  }

  /** 选一个选项。单选题立即判分 —— 这就是「做完一道看一道」的落点。 */
  private pick(option: string): void {
    const current = this.currentQ;
    if (current === null || this.revealed) {
      return;
    }
    tapFeedback(this.settings.haptic);
    if (current.kind === '多选') {
      const at = this.selected.indexOf(option);
      if (at >= 0) {
        this.selected.splice(at, 1);
      } else {
        this.selected.push(option);
      }
      this.selected = this.selected.slice();
      return;
    }
    this.selected = [option];
    this.grade();
  }

  private grade(): void {
    const current = this.currentQ;
    if (current === null || this.selected.length === 0) {
      promptAction.showToast({ message: '先选一个答案', duration: 1200 });
      return;
    }
    if (!current.gradable) {
      this.revealed = true;
      promptAction.showToast({ message: '这道题原始题库缺答案，按「跳过」处理', duration: 1600 });
      return;
    }
    const correct = ExamView.sameSet(this.selected, current.answers);
    this.revealed = true;
    if (correct) {
      this.correctCount += 1;
      Store.setWrong(current.id, false);
    } else {
      Store.setWrong(current.id, true);
    }
    const record = new ExamRecord();
    record.qid = current.id;
    record.selected = this.selected.join('');
    record.correct = correct;
    record.at = Date.now();
    this.records.set(current.id, record);
    Store.saveExamRecord(record);
    Store.loadWrong().then((ids: string[]) => {
      this.wrongIds = ids;
      this.totalWrong = ids.length;
    });
    verdictFeedback(this.settings.haptic, correct);
    this.persistPosition();
  }

  static sameSet(a: string[], b: string[]): boolean {
    if (a.length !== b.length) {
      return false;
    }
    const sortedA = a.slice().sort();
    const sortedB = b.slice().sort();
    for (let i = 0; i < sortedA.length; i++) {
      if (sortedA[i] !== sortedB[i]) {
        return false;
      }
    }
    return true;
  }

  private go(step: number): void {
    const next = this.index + step;
    if (next < 0 || next >= this.list.length) {
      promptAction.showToast({ message: step > 0 ? '已经是最后一题' : '已经是第一题', duration: 1200 });
      return;
    }
    this.index = next;
    this.currentQ = this.list[next];
    this.restoreAnswer();
    this.schedulePersist();
    tapFeedback(this.settings.haptic);
  }

  private switchSubject(value: string): void {
    if (this.subject === value) {
      return;
    }
    this.subject = value;
    this.year = 0;
    this.rebuild('', 0);
    this.persistPosition();
  }

  private switchYear(value: number): void {
    if (this.year === value) {
      return;
    }
    this.year = value;
    this.rebuild('', 0);
    this.persistPosition();
  }

  private switchKind(value: string): void {
    if (this.kind === value) {
      return;
    }
    this.kind = value;
    this.rebuild('', 0);
    this.persistPosition();
  }

  private switchMode(next: string): void {
    if (this.mode === next) {
      return;
    }
    this.mode = next;
    this.rebuild('', 0);
    this.persistPosition();
  }

  private removeWrong(): void {
    const current = this.currentQ;
    if (current === null) {
      return;
    }
    Store.setWrong(current.id, false);
    Store.loadWrong().then((ids: string[]) => {
      this.wrongIds = ids;
      this.totalWrong = ids.length;
      this.rebuild('', this.index);
    });
    promptAction.showToast({ message: '已移出错题本', duration: 1200 });
  }

  /** 导入题库：读 JSON → 校验 → 写库 → 重建列表。 */
  private async importFile(): Promise<void> {
    if (this.importBusy) {
      return;
    }
    this.importBusy = true;
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.json'];
      const context = getContext(this) as common.UIAbilityContext;
      const view = new picker.DocumentViewPicker(context);
      const uris = await view.select(options);
      if (uris.length === 0) {
        this.importBusy = false;
        return;
      }
      const stat: fs.Stat = await fs.stat(uris[0]);
      const buffer: ArrayBuffer = new ArrayBuffer(stat.size);
      const file: fs.File = await fs.open(uris[0], fs.OpenMode.READ_ONLY);
      let read: number;
      try {
        read = await fs.read(file.fd, buffer);
      } finally {
        await fs.close(file);
      }
      const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer, 0, read));
      const parsed = ExamBank.parseImport(text);
      if (!parsed.ok) {
        promptAction.showToast({ message: parsed.message, duration: 2600 });
        this.importBusy = false;
        return;
      }
      await ExamBank.commitImport(parsed.rows);
      this.rebuild('', 0);
      promptAction.showToast({ message: `已导入 ${parsed.imported} 道题`, duration: 2000 });
    } catch (error) {
      const err = error as BusinessError;
      promptAction.showToast({ message: `导入失败：${err.message}`, duration: 2400 });
    }
    this.importBusy = false;
  }

  private optionState(option: string): string {
    const current = this.currentQ;
    if (current === null) {
      return 'idle';
    }
    const chosen = this.selected.indexOf(option) >= 0;
    if (!this.revealed) {
      return chosen ? 'chosen' : 'idle';
    }
    if (current.answers.indexOf(option) >= 0) {
      return 'right';
    }
    return chosen ? 'wrong' : 'muted';
  }

  private optionText(index: number): string {
    const current = this.currentQ;
    if (current === null || index >= current.optionTexts.length) {
      return '';
    }
    return current.optionTexts[index];
  }

  @Builder
  SubjectRow() {
    Row({ space: 6 }) {
      ForEach(SUBJECTS, (item: SubjectOption) => {
        Column({ space: 1 }) {
          Text(item.label)
            .fontSize(12)
            .fontColor(this.subject === item.id ? '#14240F' : Palette.ink)
            .fontWeight(this.subject === item.id ? FontWeight.Medium : FontWeight.Normal)
            .maxLines(1)
          Text(item.hint.length > 0 ? item.hint : '科目')
            .fontSize(8)
            .fontColor(this.subject === item.id ? 'rgba(20,36,15,0.62)' : Palette.faint)
            .maxLines(1)
        }
        .layoutWeight(1)
        .padding({ top: 6, bottom: 6 })
        .borderRadius(11)
        .backgroundColor(this.subject === item.id ? Palette.lime : 'rgba(255,255,255,0.05)')
        .onClick(() => {
          this.switchSubject(item.id);
        })
      }, (item: SubjectOption) => item.id)
    }
    .width('100%')
  }

  @Builder
  FilterRow() {
    Row({ space: 6 }) {
      Scroll() {
        Row({ space: 6 }) {
          Text('全部年份')
            .fontSize(11)
            .fontColor(this.year === 0 ? '#14240F' : Palette.soft)
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(9)
            .backgroundColor(this.year === 0 ? Palette.lime : 'rgba(255,255,255,0.05)')
            .onClick(() => {
              this.switchYear(0);
            })
          ForEach(ExamBank.yearsOf(this.subject), (value: number) => {
            Text(`${value}`)
              .fontSize(11)
              .fontColor(this.year === value ? '#14240F' : Palette.soft)
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(9)
              .backgroundColor(this.year === value ? Palette.lime : 'rgba(255,255,255,0.05)')
              .onClick(() => {
                this.switchYear(value);
              })
          }, (value: number) => `${value}`)
        }
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .layoutWeight(1)
      .align(Alignment.Start)
    }
    .width('100%')

    Row({ space: 6 }) {
      Text('题型')
        .fontSize(10)
        .fontColor(Palette.faint)
      ForEach(KINDS, (item: KindOption) => {
        Text(item.label)
          .fontSize(11)
          .fontColor(this.kind === item.id ? '#14240F' : Palette.soft)
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(9)
          .backgroundColor(this.kind === item.id ? Palette.lime : 'rgba(255,255,255,0.05)')
          .onClick(() => {
            this.switchKind(item.id);
          })
      }, (item: KindOption) => `k-${item.id}`)
      Blank()
      Text(`${this.list.length} 题`)
        .fontSize(10)
        .fontColor(Palette.faint)
    }
    .width('100%')
  }

  private qImages(): string[] {
    return this.currentQ === null ? [] : this.currentQ.images;
  }

  private aImages(): string[] {
    return this.currentQ === null ? [] : this.currentQ.analysisImages;
  }

  /**
   * 题干图。
   *
   * 这里刻意**不给 @Builder 传参数**：ArkUI 里带参 @Builder 的参数按值捕获，
   * 换题时参数变了也不会重建内部节点 —— 表现就是「题号在动、图不动」。
   * 改成无参 builder 直接读 this.currentQ，外层再用题目 id 作 key，
   * 换题即销毁重建整块，不依赖任何缓存推断。
   */
  @Builder
  QuestionImages() {
    if (this.currentQ !== null && this.qImages().length > 0) {
      ForEach([this.currentQ.id], (qid: string) => {
        Column({ space: 8 }) {
          Row() {
            Text('题干')
              .fontSize(10)
              .fontColor(Palette.muted)
            Blank()
            Text(`${this.qImages().length} 张 · 点图放大`)
              .fontSize(10)
              .fontColor(Palette.faint)
          }
          .width('100%')

          ForEach(this.qImages(), (path: string) => {
            Column() {
              RawImage({ path: path, maxHeight: this.maxImage })
            }
            .width('100%')
            .onClick(() => {
              this.viewerPath = path;
              this.zoom = 1;
            })
          }, (path: string) => `${qid}-${path}`)
        }
        .width('100%')
      }, (qid: string) => qid)
    }
  }

  @Builder
  AnalysisImages() {
    if (this.currentQ !== null && this.aImages().length > 0) {
      ForEach([this.currentQ.id], (qid: string) => {
        Column({ space: 8 }) {
          Row() {
            Text('解析')
              .fontSize(10)
              .fontColor(Palette.muted)
            Blank()
            Text(`${this.aImages().length} 张 · 点图放大`)
              .fontSize(10)
              .fontColor(Palette.faint)
          }
          .width('100%')

          ForEach(this.aImages(), (path: string) => {
            Column() {
              RawImage({ path: path, maxHeight: this.maxImage })
            }
            .width('100%')
            .onClick(() => {
              this.viewerPath = path;
              this.zoom = 1;
            })
          }, (path: string) => `${qid}-${path}`)
        }
        .width('100%')
      }, (qid: string) => qid)
    }
  }

  /** 扫描图题的选项没有正文，四个空胶囊看着像错乱，收成一行字母钮。 */
  private letterOnly(): boolean {
    const current = this.currentQ;
    if (current === null) {
      return false;
    }
    if (current.optionTexts.length === 0) {
      return true;
    }
    for (let i = 0; i < current.optionTexts.length; i++) {
      if (current.optionTexts[i].length > 0) {
        return false;
      }
    }
    return true;
  }

  @Builder
  OptionList() {
    if (this.letterOnly()) {
      Row({ space: 8 }) {
        ForEach(this.currentQ === null ? [] : this.currentQ.optionKeys, (option: string) => {
          Column({ space: 2 }) {
            Text(option)
              .fontSize(17)
              .fontColor(this.optionState(option) === 'right' || this.optionState(option) === 'chosen'
                ? '#14240F' : Palette.ink)
              .fontWeight(FontWeight.Medium)
            if (this.optionState(option) === 'right') {
              Text('✓')
                .fontSize(11)
                .fontColor(Palette.mint)
            } else if (this.optionState(option) === 'wrong') {
              Text('✕')
                .fontSize(10)
                .fontColor(Palette.danger)
            }
          }
          .layoutWeight(1)
          .height(56)
          .justifyContent(FlexAlign.Center)
          .borderRadius(15)
          .backgroundColor(this.optionState(option) === 'right' ? 'rgba(215,255,122,0.14)'
            : (this.optionState(option) === 'wrong' ? Palette.dangerSoft
              : (this.optionState(option) === 'chosen' ? 'rgba(215,255,122,0.20)' : 'rgba(255,255,255,0.05)')))
          .border({
            width: 1.2,
            color: this.optionState(option) === 'right' ? Palette.limeLine
              : (this.optionState(option) === 'wrong' ? 'rgba(255,155,147,0.5)' : Palette.lineSoft)
          })
          .onClick(() => {
            this.pick(option);
          })
        }, (option: string) => option)
      }
      .width('100%')
    } else {
    Column({ space: 8 }) {
      ForEach(this.currentQ === null ? [] : this.currentQ.optionKeys, (option: string, pos: number) => {
        Row({ space: 10 }) {
          Stack() {
            Text(option)
              .fontSize(13)
              .fontColor(this.optionState(option) === 'right' || this.optionState(option) === 'chosen'
                ? '#14240F' : Palette.ink)
              .fontWeight(FontWeight.Medium)
          }
          .width(28)
          .height(28)
          .borderRadius(9)
          .backgroundColor(this.badgeFill(option))

          Text(this.optionText(pos).length > 0 ? this.optionText(pos) : ' ')
            .fontSize(13)
            .fontColor(Palette.soft)
            .layoutWeight(1)
            .maxLines(this.optionText(pos).length > 0 ? 6 : 1)

          if (this.optionState(option) === 'right') {
            Text('✓')
              .fontSize(14)
              .fontColor(Palette.lime)
          } else if (this.optionState(option) === 'wrong') {
            Text('✕')
              .fontSize(13)
              .fontColor(Palette.danger)
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .borderRadius(14)
        .backgroundColor(this.optionState(option) === 'right' ? 'rgba(215,255,122,0.12)'
          : (this.optionState(option) === 'wrong' ? Palette.dangerSoft : 'rgba(255,255,255,0.04)'))
        .border({
          width: 1,
          color: this.optionState(option) === 'right' ? Palette.limeLine
            : (this.optionState(option) === 'wrong' ? 'rgba(255,155,147,0.5)' : Palette.lineSoft)
        })
        .onClick(() => {
          this.pick(option);
        })
      }, (option: string) => option)
    }
    .width('100%')
    }
  }

  private badgeFill(option: string): ResourceColor {
    const state = this.optionState(option);
    if (state === 'right' || state === 'chosen') {
      return Palette.lime;
    }
    if (state === 'wrong') {
      return 'rgba(255,155,147,0.28)';
    }
    return 'rgba(255,255,255,0.07)';
  }

  @Builder
  Analysis() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.currentQ === null ? '' : (this.isRight() ? '✓ 答对了' : '✕ 答错了'))
          .fontSize(14)
          .fontColor(this.isRight() ? Palette.lime : Palette.danger)
          .fontWeight(FontWeight.Medium)
        Blank()
        Text(this.currentQ === null ? '' : `答案 ${this.currentQ.answers.join('')}`)
          .fontSize(11)
          .fontColor(Palette.soft)
      }
      .width('100%')

      if (this.currentQ !== null && this.currentQ.explanation.length > 0) {
        Text(this.currentQ.explanation)
          .fontSize(12)
          .fontColor(Palette.soft)
          .width('100%')
      }
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor('rgba(255,255,255,0.04)')
    .border({ width: 1, color: Palette.lineSoft })
  }

  private isRight(): boolean {
    const current = this.currentQ;
    if (current === null) {
      return false;
    }
    return ExamView.sameSet(this.selected, current.answers);
  }

  @Builder
  Body() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.currentQ === null) {
          Column({ space: 10 }) {
            Text(this.mode === 'wrong' ? '错题本还是空的' : this.emptyTitle())
              .fontSize(16)
              .fontColor(Palette.ink)
            Text(this.mode === 'wrong'
              ? '做题时答错的题会自动进这里，答对一次就会移出'
              : '可以换个科目或年份，也可以导入自己整理的题库')
              .fontSize(12)
              .fontColor(Palette.muted)
              .textAlign(TextAlign.Center)
            LightButton({
              label: this.importBusy ? '正在导入…' : '导入题库',
              variant: 'primary',
              onTap: () => {
                this.importFile();
              }
            })
          }
          .width('100%')
          .padding(30)
          .borderRadius(Metrics.radiusCard)
          .backgroundColor(Palette.panel)
        } else {
          Row({ space: 6 }) {
            Text(`${subjectLabel(this.currentQ.subject)} · ${this.currentQ.year} · ${this.currentQ.kind}`)
              .fontSize(11)
              .fontColor(Palette.muted)
            Blank()
            Text(`${this.index + 1} / ${this.list.length}`)
              .fontSize(11)
              .fontColor(Palette.muted)
          }
          .width('100%')

          if (this.currentQ.passage.length > 0) {
            Column({ space: 6 }) {
              Text('材料')
                .fontSize(10)
                .fontColor(Palette.faint)
              Text(this.currentQ.passage)
                .fontSize(12)
                .fontColor(Palette.soft)
                .lineHeight(19)
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor('rgba(255,255,255,0.03)')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.currentQ.question.length > 0) {
            Text(this.currentQ.question)
              .fontSize(14)
              .fontColor(Palette.ink)
              .lineHeight(22)
              .width('100%')
          }

          this.QuestionImages()

          this.OptionList()

          if (this.revealed) {
            this.Analysis()
            this.AnalysisImages()
          }

          Blank().height(6)
        }
      }
      .width('100%')
      .padding({ bottom: 10 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
  }

  private emptyTitle(): string {
    if (this.subject.length === 0) {
      return '还没有可练习的题目';
    }
    return `${subjectLabel(this.subject)} 还没有题目`;
  }

  @Builder
  BottomBar() {
    Row({ space: 10 }) {
      LightButton({
        label: '上一题',
        variant: 'ghost',
        grow: true,
        onTap: () => {
          this.go(-1);
        }
      })
      if (this.currentQ !== null && this.currentQ.kind === '多选' && !this.revealed) {
        LightButton({
          label: '确认答案',
          variant: 'primary',
          grow: true,
          onTap: () => {
            this.grade();
          }
        })
      } else {
        LightButton({
          label: '下一题',
          variant: 'primary',
          grow: true,
          onTap: () => {
            this.go(1);
          }
        })
      }
      if (this.mode === 'wrong' && this.currentQ !== null) {
        LightButton({
          label: '移出',
          variant: 'danger',
          onTap: () => {
            this.removeWrong();
          }
        })
      }
    }
    .width('100%')
    .padding({ top: 8 })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 9 }) {
        Row({ space: 8 }) {
          Text('练习')
            .fontSize(12)
            .fontColor(this.mode === 'practice' ? '#14240F' : Palette.soft)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(10)
            .backgroundColor(this.mode === 'practice' ? Palette.lime : 'rgba(255,255,255,0.05)')
            .onClick(() => {
              this.switchMode('practice');
            })
          Text(`错题本 ${this.totalWrong}`)
            .fontSize(12)
            .fontColor(this.mode === 'wrong' ? '#14240F' : Palette.soft)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(10)
            .backgroundColor(this.mode === 'wrong' ? Palette.lime : 'rgba(255,255,255,0.05)')
            .onClick(() => {
              this.switchMode('wrong');
            })
          Blank()
          LightButton({
            label: this.importBusy ? '导入中' : '导入',
            variant: 'quiet',
            fontSize: 12,
            onTap: () => {
              this.importFile();
            }
          })
        }
        .width('100%')

        this.SubjectRow()
        this.FilterRow()

        if (this.loading) {
          Column({ space: 10 }) {
            LoadingProgress()
              .width(34)
              .height(34)
              .color(Palette.lime)
            Text('正在整理真题索引…')
              .fontSize(11)
              .fontColor(Palette.muted)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          this.Body()
          if (this.list.length > 0) {
            this.BottomBar()
          }
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: Metrics.padPage, right: Metrics.padPage })

      if (this.viewerPath.length > 0) {
        Stack({ alignContent: Alignment.Center }) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('rgba(3,8,7,0.92)')
            .onClick(() => {
              this.viewerPath = '';
            })
          RawImage({ path: this.viewerPath, maxHeight: 2400 })
            .width('100%')
            .scale({ x: this.zoom, y: this.zoom })
            .gesture(
              PinchGesture()
                .onActionUpdate((event: GestureEvent) => {
                  this.zoom = Math.min(Math.max(event.scale, 1), 4);
                })
            )
          Row() {
            Text(`${Math.round(this.zoom * 100)}%`)
              .fontSize(11)
              .fontColor(Palette.soft)
            Blank()
            Text('双指放大 · 点空白关闭')
              .fontSize(10)
              .fontColor(Palette.faint)
          }
          .width('100%')
          .padding({ left: 18, right: 18, bottom: 18 })
          .position({ x: 0, y: '92%' })
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}
