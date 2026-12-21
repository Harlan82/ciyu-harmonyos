import {
  AnswerResult, Card, DailyPoint, PassStat, Progress, StageBucket, Stats, WordItem
} from './Types';
import { WordBank } from './WordBank';
import { Store } from './Store';

/**
 * 艾宾浩斯调度器。
 *
 * 九段间隔与网页版完全一致（5m → 30m → 12h → 1d → 2d → 4d → 7d → 15d → 30d），
 * 规则也对齐：
 *   · 新词拼对 5 次视为「记住」，进入复习队列（首次 5 分钟后）
 *   · 复习拼对则推进一段
 *   · 复习拼错则退回第 0 段；连续两次拼错判定「遗忘」，回到新词队列
 *
 * 与网页版不同的两处，都是这次重写要解决的：
 *   1. 手里的卡不作答就不换 —— 到点复习只排队，不会突然打断当前词
 *   2. 每次状态变化立即写库，冷启动不再从零开始
 */
const STAGE_SECONDS: number[] = [
  5 * 60,
  30 * 60,
  12 * 3600,
  24 * 3600,
  2 * 24 * 3600,
  4 * 24 * 3600,
  7 * 24 * 3600,
  15 * 24 * 3600,
  30 * 24 * 3600
];

const STAGE_LABELS: string[] = [
  '5 分钟', '30 分钟', '12 小时', '1 天', '2 天', '4 天', '7 天', '15 天', '30 天'
];

/** 拼对多少次算记住。 */
const MASTERED_AFTER: number = 5;
/** 复习连续拼错多少次判定遗忘。 */
const LAPSE_LIMIT: number = 2;
/** 到期队列的缓存有效期（毫秒）。 */
const DUE_TTL: number = 20000;
/** 难度权重：与原版 DIFFICULTY_WEIGHTS 一致。 */
const TIER_WEIGHT: number[] = [0, 1.0, 1.35, 1.75];
/** 最近作答取多少条来估正确率。 */
const RECENT_WINDOW: number = 30;

export class Scheduler {
  private level: string = 'kaoyan';
  private tier: number = 0;
  private progress: Map<string, Progress> = new Map<string, Progress>();
  private pool: WordItem[] = [];
  private current: Card | null = null;
  /**
   * 刚作答完、但用户还没点「下一张」的那张卡与结果。
   *
   * 页面（StudyView）可能因为父组件重渲染而被销毁重建 —— 重建时如果直接取下一张，
   * 用户就会看到「答对提示一闪就跳词」。把这两个状态放在单例里，
   * 重建后可以原样恢复，作答结果不再丢失。
   */
  private lastCard: Card | null = null;
  private lastResult: AnswerResult | null = null;
  /**
   * 下一张要「续发」的词。
   *
   * 原版 answer 之后不清 current，客户端再取卡时 _pending_card 会把同一个词原样再发，
   * 直到 correct_total 到 5 才换词 —— 也就是「同一个词连着拼 5 次才算记住」。
   * 这里用 repeatItem 复刻这个行为：没点亮就继续练这个词，点了才换。
   */
  private repeatItem: WordItem | null = null;
  private recent: number[] = [];
  private cursorIndex: number = 0;

  private dueCache: WordItem[] = [];
  private dueStamp: number = 0;

  private attemptsToday: number = 0;
  private correctToday: number = 0;
  private newToday: number = 0;
  private streak: number = 0;

  private ready: boolean = false;

  /** 冷启动：把库里的进度读回内存，并恢复今日计数。 */
  async boot(level: string, tier: number): Promise<void> {
    this.level = level;
    this.tier = tier;
    this.progress = await Store.loadProgress();
    const counters = await Store.todayCounters();
    this.attemptsToday = counters[0];
    this.correctToday = counters[1];
    this.streak = await Store.streakDays();
    this.rebuildPool();
    this.ready = true;
  }

  isReady(): boolean {
    return this.ready;
  }

  getLevel(): string {
    return this.level;
  }

  getTier(): number {
    return this.tier;
  }

  setLevel(level: string): void {
    if (this.level === level) {
      return;
    }
    this.level = level;
    this.current = null;
    this.recent = [];
    this.cursorIndex = 0;
    this.dueCache = [];
    this.repeatItem = null;
    this.rebuildPool();
  }

  setTier(tier: number): void {
    if (this.tier === tier) {
      return;
    }
    this.tier = tier;
    this.current = null;
    this.recent = [];
    this.cursorIndex = 0;
    this.dueCache = [];
    this.repeatItem = null;
    this.rebuildPool();
  }

  private rebuildPool(): void {
    this.pool = WordBank.pool(this.level, this.tier);
  }

  poolSize(): number {
    return this.pool.length;
  }

  currentCard(): Card | null {
    return this.current;
  }

  /** 未消费的作答结果：页面重建后据此恢复，而不是直接跳到下一题。 */
  pendingCard(): Card | null {
    return this.lastCard;
  }

  pendingResult(): AnswerResult | null {
    return this.lastResult;
  }

  /** 用户点了「下一张」后调用，丢弃待恢复状态。 */
  consumePending(): void {
    this.lastCard = null;
    this.lastResult = null;
  }

  progressOf(word: string): Progress {
    const found = this.progress.get(word);
    if (found !== undefined) {
      return found;
    }
    const fresh = new Progress();
    fresh.word = word;
    this.progress.set(word, fresh);
    return fresh;
  }

  peekProgress(word: string): Progress | undefined {
    return this.progress.get(word);
  }

  isDue(item: Progress, now: number): boolean {
    return item.learned && item.nextReviewAt > 0 && item.nextReviewAt <= now;
  }

  // ------------------------------------------------------------ 取卡

  /**
   * 取下一张卡。
   * force=false 时，只要手里还有未作答的卡就原样返回 —— 这是「不打断」的关键。
   */
  nextCard(force: boolean): Card | null {
    if (!force && this.current !== null) {
      return this.current;
    }
    if (force) {
      this.consumePending();
      const repeat = this.repeatItem;
      if (repeat !== null) {
        this.repeatItem = null;
        // 同一个词再练一次：词形照常显示，不当作复习卡藏起来
        const again = this.buildCard(repeat, 'learning');
        again.hidden = false;
        return again;
      }
    }
    const now = Date.now();

    const due = this.takeDue(now);
    if (due !== null) {
      return this.buildCard(due, 'review');
    }
    const fresh = this.takeNew();
    if (fresh !== null) {
      return this.buildCard(fresh, 'new');
    }
    const relearn = this.takeAnyLearned(now);
    if (relearn !== null) {
      return this.buildCard(relearn, 'review');
    }
    return null;
  }

  /** 到期复习优先，按到期时间升序。 */
  private takeDue(now: number): WordItem | null {
    if (now - this.dueStamp > DUE_TTL || this.dueCache.length === 0) {
      const list: WordItem[] = [];
      this.pool.forEach((item: WordItem) => {
        const progress = this.progressOf(item.word);
        if (this.isDue(progress, now)) {
          list.push(item);
        }
      });
      list.sort((a: WordItem, b: WordItem) =>
        this.progressOf(a.word).nextReviewAt - this.progressOf(b.word).nextReviewAt);
      this.dueCache = list;
      this.dueStamp = now;
    }
    while (this.dueCache.length > 0) {
      const item = this.dueCache.shift();
      if (item === undefined) {
        break;
      }
      if (!this.recent.includes(item.id)) {
        return item;
      }
    }
    return null;
  }

  /** 未学词：按池内游标推进，避免每张卡都全量过滤。 */
  private takeNew(): WordItem | null {
    const size = this.pool.length;
    if (size === 0) {
      return null;
    }
    for (let guard = 0; guard < size; guard++) {
      const index = this.cursorIndex % size;
      this.cursorIndex = (this.cursorIndex + 1) % size;
      const item = this.pool[index];
      const progress = this.progressOf(item.word);
      if (!progress.learned && !this.recent.includes(item.id)) {
        return item;
      }
    }
    return null;
  }

  /** 全部学完后的兜底：随机复习一个已学词。 */
  private takeAnyLearned(now: number): WordItem | null {
    const learned: WordItem[] = this.pool.filter((item: WordItem) => this.progressOf(item.word).learned);
    if (learned.length === 0) {
      return null;
    }
    const index = Math.floor(Math.random() * learned.length);
    const pick = learned[index];
    if (this.current !== null && this.current.item.id === pick.id && learned.length > 1) {
      const next = learned[(index + 1) % learned.length];
      return next;
    }
    return pick;
  }

  private buildCard(item: WordItem, kind: string): Card {
    const card = new Card();
    card.item = item;
    card.kind = kind;
    card.progress = this.progressOf(item.word);
    card.hidden = kind === 'review';
    card.dueLabel = this.stageLabel(card.progress.reviewStage);
    this.current = card;
    this.recent.push(item.id);
    if (this.recent.length > 12) {
      this.recent.shift();
    }
    return card;
  }

  stageLabel(stage: number): string {
    const safe = Math.min(Math.max(stage, 0), STAGE_LABELS.length - 1);
    return STAGE_LABELS[safe];
  }

  stageLabels(): string[] {
    return STAGE_LABELS;
  }

  /** 当前卡是否是「到点复习」而不是新词。 */
  isReviewCard(): boolean {
    return this.current !== null && this.current.kind === 'review';
  }

  // ------------------------------------------------------------ 作答

  answer(wordId: number, input: string): AnswerResult {
    const result = new AnswerResult();
    const card = this.current;
    if (card === null || card.item.id !== wordId) {
      result.scheduleLabel = '这张卡已经提交过了';
      result.answer = '';
      return result;
    }
    const item = card.item;
    const progress = this.progressOf(item.word);
    const now = Date.now();
    const normalized = input.trim().toLowerCase();
    const correct = normalized.length > 0 && normalized === item.word.toLowerCase();

    result.correct = correct;
    result.wasReview = progress.learned;
    result.input = input;
    result.answer = item.word;

    progress.attempts += 1;
    progress.lastAnswerAt = now;
    this.attemptsToday += 1;

    if (!progress.learned) {
      if (correct) {
        progress.correctTotal = Math.min(MASTERED_AFTER, progress.correctTotal + 1);
        progress.correctStreak += 1;
        this.correctToday += 1;
        if (progress.correctTotal >= MASTERED_AFTER) {
          progress.learnedAt = now;
          progress.reviewStage = 0;
          progress.nextReviewAt = now + STAGE_SECONDS[0] * 1000;
          this.newToday += 1;
          result.masteredNow = true;
          result.scheduleLabel = `点亮了 · ${STAGE_LABELS[0]}后来复习`;
        } else {
          result.scheduleLabel = `再拼对 ${MASTERED_AFTER - progress.correctTotal} 次就能点亮`;
        }
      } else {
        progress.correctStreak = 0;
        progress.wrongTotal += 1;
        result.scheduleLabel = '已排到本组末尾，再见到它时留意拼写';
      }
    } else {
      if (correct) {
        this.correctToday += 1;
        progress.correctStreak += 1;
        progress.reviewCount += 1;
        progress.lapseCount = 0;
        progress.reviewStage = Math.min(progress.reviewStage + 1, STAGE_SECONDS.length - 1);
        progress.nextReviewAt = now + STAGE_SECONDS[progress.reviewStage] * 1000;
        result.scheduleLabel = `巩固成功 · 下次在 ${STAGE_LABELS[progress.reviewStage]}后`;
      } else {
        progress.correctStreak = 0;
        progress.wrongTotal += 1;
        progress.lapseCount += 1;
        progress.reviewStage = 0;
        progress.nextReviewAt = now + STAGE_SECONDS[0] * 1000;
        if (progress.lapseCount >= LAPSE_LIMIT) {
          progress.learnedAt = 0;
          progress.correctTotal = 0;
          progress.nextReviewAt = 0;
          progress.lapseCount = 0;
          result.forgottenNow = true;
          result.scheduleLabel = '连续两次复习拼错 · 已回到学习队列';
        } else {
          result.scheduleLabel = '退回第一段 · 5 分钟后再来';
        }
      }
    }

    result.correctTotal = progress.correctTotal;
    result.reviewStage = progress.reviewStage;

    Store.saveProgress(progress);
    Store.logAttempt(item.word, correct, card.kind);

    // 未点亮就排队续发同一个词；点亮后才换下一个
    // 只在拼对时续发（推进 5 次计数）；拼错则先换词，稍后再回炉，避免死循环。
    this.repeatItem = (correct && !progress.learned) ? item : null;

    // 保留待恢复状态，页面重建时不会误跳到下一词
    this.lastCard = card;
    this.lastResult = result;
    this.current = null;
    this.dueCache = [];
    console.info(`[sched] answer word=${item.word} correct=${correct} ` +
      `today=${this.attemptsToday} mastered=${result.masteredNow} stage=${progress.reviewStage}`);
    return result;
  }

  /** 跳过：既不算对，也不算错。 */
  skip(): void {
    this.current = null;
    this.dueCache = [];
    this.repeatItem = null;
    this.consumePending();
  }

  /** 认识这个字：直接进入复习队列，首次排在 12 小时后。 */
  markKnown(wordId: number): boolean {
    const item = WordBank.findById(wordId);
    if (item === undefined) {
      return false;
    }
    const progress = this.progressOf(item.word);
    const now = Date.now();
    if (!progress.learned) {
      this.newToday += 1;
    }
    progress.learnedAt = now;
    progress.correctTotal = MASTERED_AFTER;
    progress.reviewStage = 2;
    progress.nextReviewAt = now + STAGE_SECONDS[2] * 1000;
    progress.lastAnswerAt = now;
    Store.saveProgress(progress);
    this.current = null;
    this.dueCache = [];
    this.repeatItem = null;
    this.consumePending();
    return true;
  }

  /** 提示一个字母：计入 hint 统计，不影响掌握度。 */
  useHint(): string {
    const card = this.current;
    if (card === null) {
      return '';
    }
    const word = card.item.word;
    card.revealCount = Math.min(card.revealCount + 1, word.length);
    const progress = this.progressOf(word);
    progress.hintCount += 1;
    Store.saveProgress(progress);
    return word.substring(0, card.revealCount);
  }

  // ------------------------------------------------------------ 统计

  stats(): Stats {
    const now = Date.now();
    const stats = new Stats();
    stats.total = this.pool.length;
    let learned = 0;
    let learning = 0;
    let due = 0;
    let nextDue = 0;
    this.pool.forEach((item: WordItem) => {
      const progress = this.progressOf(item.word);
      if (!progress.learned && progress.correctTotal > 0) {
        learning += 1;
      }
      if (progress.learned) {
        learned += 1;
        if (this.isDue(progress, now)) {
          due += 1;
        } else if (progress.nextReviewAt > 0) {
          if (nextDue === 0 || progress.nextReviewAt < nextDue) {
            nextDue = progress.nextReviewAt;
          }
        }
      }
    });
    stats.learned = learned;
    stats.learning = learning;
    stats.due = due;
    stats.untouched = stats.total - learned;
    stats.passRate = stats.total === 0 ? 0 : Math.round(learned * 100 / stats.total);
    stats.todayAttempts = this.attemptsToday;
    stats.todayCorrect = this.correctToday;
    stats.todayAccuracy = this.attemptsToday === 0
      ? 0 : Math.round(this.correctToday * 100 / this.attemptsToday);
    stats.todayNew = this.newToday;
    stats.streakDays = this.streak;
    stats.nextDueAt = nextDue;
    return stats;
  }

  /**
   * 通过率估算。公式逐项对齐原版 app.py:993-1003。
   *
   * 掌握度不是布尔值：已点亮的词按段位加分、按遗忘次数扣分；
   * 还在学的词按拼对次数给部分分。所以通过率会随着复习推进连续上升，
   * 而不是「点亮一个词跳一格」。
   */
  async passStat(): Promise<PassStat> {
    const stat = new PassStat();
    let totalWeight = 0;
    let masteryWeight = 0;
    let learnedWeight = 0;
    let learned = 0;
    let due = 0;
    const now = Date.now();

    this.pool.forEach((item: WordItem) => {
      const tier = Math.min(Math.max(item.tier, 1), 3);
      const weight = TIER_WEIGHT[tier];
      const progress = this.progressOf(item.word);
      totalWeight += weight;
      if (progress.learned) {
        learned += 1;
        learnedWeight += weight;
        if (this.isDue(progress, now)) {
          due += 1;
        }
        const raw = 0.94 + progress.reviewStage * 0.012 - progress.lapseCount * 0.025;
        masteryWeight += weight * Math.min(Math.max(raw, 0), 1);
      } else if (progress.correctTotal > 0) {
        masteryWeight += weight * Math.min(0.82, 0.16 + progress.correctTotal * 0.13);
      }
    });

    const coverage = totalWeight > 0 ? Math.min(Math.max(masteryWeight / totalWeight, 0), 1) : 0;
    const recent = await Store.recentAccuracy(RECENT_WINDOW);
    const accuracy = recent < 0 ? 0.48 : recent;
    const retention = learned > 0 ? 1 - Math.min(0.28, 0.28 * due / learned) : 1;
    const readiness = 0.8 * coverage + 0.12 * accuracy + 0.08 * retention;
    const passRate = Math.round(Math.min(Math.max(10 + 88 * readiness, 8), 97));

    stat.passRate = passRate;
    stat.coverage = Math.round(coverage * 1000) / 10;
    stat.accuracy = Math.round(accuracy * 100);
    stat.retention = Math.round(retention * 100);
    stat.readiness = Math.round(readiness * 1000) / 10;
    stat.learnedWeight = Math.round(learnedWeight * 10) / 10;
    stat.totalWeight = Math.round(totalWeight * 10) / 10;
    stat.focus = passRate < 45 ? '基础' : (passRate < 68 ? '进阶' : '挑战');

    if (passRate >= 85) {
      stat.band = '稳操胜券';
      stat.hint = '保持现在的复习节奏，别让熟词重新变生。';
    } else if (passRate >= 70) {
      stat.band = '状态正好';
      stat.hint = '已经摸到岸线，补齐挑战词会更稳。';
    } else if (passRate >= 55) {
      stat.band = '渐入佳境';
      stat.hint = '通过率正在上升，再拿下几组高频词。';
    } else if (passRate >= 40) {
      stat.band = '正在起势';
      stat.hint = '航线已经打开，先把基础词变成肌肉记忆。';
    } else {
      stat.band = '刚刚起航';
      stat.hint = '从今天的第一组高频词开始，把握会涨得很快。';
    }
    return stat;
  }

  /** 九段分布。 */
  histogram(): StageBucket[] {
    const buckets: StageBucket[] = [];
    for (let i = 0; i < STAGE_LABELS.length; i++) {
      const bucket = new StageBucket();
      bucket.stage = i;
      bucket.label = STAGE_LABELS[i];
      bucket.count = 0;
      buckets.push(bucket);
    }
    this.pool.forEach((item: WordItem) => {
      const progress = this.progressOf(item.word);
      if (progress.learned) {
        const stage = Math.min(Math.max(progress.reviewStage, 0), STAGE_LABELS.length - 1);
        buckets[stage].count += 1;
      }
    });
    return buckets;
  }

  /** 最近 N 天的正确率曲线。 */
  async dailySeries(days: number): Promise<DailyPoint[]> {
    const raw = await Store.dailySeries(days);
    const points: DailyPoint[] = [];
    const today = new Date();
    for (let i = 0; i < days; i++) {
      const point = new DailyPoint();
      const date = new Date(today.getTime() - (days - 1 - i) * 86400000);
      point.day = `${date.getMonth() + 1}/${date.getDate()}`;
      point.attempts = raw[i][0];
      point.correct = raw[i][1];
      point.accuracy = raw[i][0] === 0 ? 0 : Math.round(raw[i][1] * 100 / raw[i][0]);
      points.push(point);
    }
    return points;
  }

  /** 到期词预览（学习台底部提示用）。 */
  duePreview(limit: number): WordItem[] {
    const now = Date.now();
    const list = this.pool.filter((item: WordItem) => this.isDue(this.progressOf(item.word), now));
    return list.slice(0, limit);
  }
}

export const scheduler: Scheduler = new Scheduler();
