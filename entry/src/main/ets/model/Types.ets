/**
 * 领域类型。
 *
 * 这些类型同时承担两件事：一是在 ArkTS 里做严格类型约束（不允许 any），
 * 二是作为 RDB / JSON 的映射目标。字段统一 camelCase，
 * 与库表的下划线列名在 Store 里显式转换，不依赖任何自动映射。
 */

/** 一个词条。tier 是难度档（1 基础 / 2 进阶 / 3 冲刺），载入时预计算。 */
export class WordItem {
  id: number = 0;
  word: string = '';
  phoneticUs: string = '';
  phoneticUk: string = '';
  pos: string[] = [];
  meanings: string[] = [];
  levels: string[] = [];
  levelKey: string = '';
  levelLabel: string = '';
  zipf: number = 0;
  highFreq: boolean = false;
  tier: number = 1;
}

/** 交互辅助：取首条释义，避免每次调用处判空。 */
export function primaryMeaning(item: WordItem): string {
  return item.meanings.length > 0 ? item.meanings[0] : '';
}

/**
 * 一道真题。
 *
 * 两种来源要能共存：
 *   · 内置 408：题干是扫描图，没有文本；选项只有 A–D 字母
 *   · 导入题库：题干是文本，选项带正文，可能还有材料（passage）
 * 所以图形字段与文本字段都保留，渲染时按有没有内容分别处理。
 */
export class ExamQuestion {
  id: string = '';
  subject: string = '408';
  year: number = 0;
  number: number = 0;
  kind: string = '单选';
  passage: string = '';
  question: string = '';
  optionKeys: string[] = [];
  optionTexts: string[] = [];
  answers: string[] = [];
  images: string[] = [];
  analysisImages: string[] = [];
  explanation: string = '';
  source: string = '';
  builtin: boolean = false;
  /** 原始数据里有 3 道缺答案，不参与判分。 */
  gradable: boolean = false;
}

/** 科目。空字符串代表「全部科目」。 */
export class SubjectOption {
  id: string = '';
  label: string = '';
  hint: string = '';
}

export const SUBJECTS: SubjectOption[] = [
  { id: '', label: '全部', hint: '' } as SubjectOption,
  { id: '101', label: '101', hint: '政治' } as SubjectOption,
  { id: '201', label: '201', hint: '英语一' } as SubjectOption,
  { id: '301', label: '301', hint: '数学一' } as SubjectOption,
  { id: '408', label: '408', hint: '计算机' } as SubjectOption
];

/** 题型。空字符串代表「全部题型」。 */
export class KindOption {
  id: string = '';
  label: string = '';
}

export const KINDS: KindOption[] = [
  { id: '', label: '全部' } as KindOption,
  { id: '单选', label: '单选' } as KindOption,
  { id: '多选', label: '多选' } as KindOption
];

export function subjectLabel(id: string): string {
  for (let i = 0; i < SUBJECTS.length; i++) {
    if (SUBJECTS[i].id === id && id.length > 0) {
      return `${SUBJECTS[i].label} ${SUBJECTS[i].hint}`;
    }
  }
  return id.length === 0 ? '全部科目' : id;
}

/** 每词的记忆状态。reviewStage 对应九段间隔的下标。 */
export class Progress {
  word: string = '';
  attempts: number = 0;
  correctTotal: number = 0;
  correctStreak: number = 0;
  wrongTotal: number = 0;
  learnedAt: number = 0;
  lastAnswerAt: number = 0;
  reviewStage: number = 0;
  nextReviewAt: number = 0;
  reviewCount: number = 0;
  lapseCount: number = 0;
  hintCount: number = 0;

  get learned(): boolean {
    return this.learnedAt > 0;
  }
}

/** 发到界面的一张卡。 */
export class Card {
  item: WordItem = new WordItem();
  kind: string = 'new'; // new | review | relearn
  progress: Progress = new Progress();
  /** 复习卡先藏词形，只给释义，让用户回忆拼写。 */
  hidden: boolean = false;
  dueLabel: string = '';
  /** 已揭开的字母数。 */
  revealCount: number = 0;
}

/** 一次作答的结果，供界面做反馈动画。 */
export class AnswerResult {
  correct: boolean = false;
  masteredNow: boolean = false;
  forgottenNow: boolean = false;
  wasReview: boolean = false;
  input: string = '';
  answer: string = '';
  correctTotal: number = 0;
  reviewStage: number = 0;
  scheduleLabel: string = '';
}

/** 学习台与记忆页共用的统计。 */
export class Stats {
  total: number = 0;
  learned: number = 0;
  /** 拼对过但还没点亮（correctTotal > 0 且未进入复习）。 */
  learning: number = 0;
  due: number = 0;
  untouched: number = 0;
  passRate: number = 0;
  todayAttempts: number = 0;
  todayCorrect: number = 0;
  todayAccuracy: number = 0;
  todayNew: number = 0;
  streakDays: number = 0;
  nextDueAt: number = 0;
}

/** 九段间隔里的一段。 */
export class StageBucket {
  stage: number = 0;
  label: string = '';
  count: number = 0;
}

/** 一天的学习记录。 */
export class DailyPoint {
  day: string = '';
  attempts: number = 0;
  correct: number = 0;
  accuracy: number = 0;
}

/** 用户设置。存在 kv 表里，键名见 Store 的 KV 常量。 */
export class Settings {
  level: string = 'kaoyan';
  tier: number = 0; // 0 = 全部
  dailyGoal: number = 60;
  ttsEnabled: boolean = true;
  ttsRate: number = 0.85;
  studyMode: boolean = false;
  haptic: boolean = true;
  saveEnergy: boolean = false;
}

/** 题库里的一次作答。 */
export class ExamRecord {
  qid: string = '';
  selected: string = '';
  correct: boolean = false;
  at: number = 0;
}

/** 题库浏览位置。 */
export class ExamPosition {
  subject: string = '';
  year: number = 0; // 0 = 全部年份
  kind: string = '';
  mode: string = 'practice'; // practice | wrong
  index: number = 0;
  qid: string = '';
}

/** 备份文件结构。 */
export class BackupPayload {
  version: number = 1;
  exportedAt: number = 0;
  settings: Settings = new Settings();
  progress: Progress[] = [];
  examRecords: ExamRecord[] = [];
  wrong: string[] = [];
}

/** 词库级别选项。 */
export class LevelOption {
  key: string = '';
  label: string = '';
}

export const LEVELS: LevelOption[] = [
  { key: 'cet4', label: 'CET-4' } as LevelOption,
  { key: 'cet6', label: 'CET-6' } as LevelOption,
  { key: 'kaoyan', label: '考研' } as LevelOption
];

/** 难度档选项。 */
export class TierOption {
  value: number = 0;
  label: string = '';
}

export const TIERS: TierOption[] = [
  { value: 0, label: '全部' } as TierOption,
  { value: 1, label: '基础' } as TierOption,
  { value: 2, label: '进阶' } as TierOption,
  { value: 3, label: '冲刺' } as TierOption
];


/**
 * 通过率估算。
 *
 * 公式与原版逐项对齐（app.py:993-1003）：
 *   coverage  = Σ(难度权重 × 掌握度) / Σ难度权重      权重 1.0 / 1.35 / 1.75
 *   readiness = 0.8×coverage + 0.12×accuracy + 0.08×retention
 *   passRate  = clamp(round(10 + 88×readiness), 8, 97)
 * 它不是"做题正确率"，而是"按当前词汇掌握度推算的考试通过概率"。
 */
export class PassStat {
  passRate: number = 0;
  band: string = '';
  hint: string = '';
  focus: string = '';
  coverage: number = 0;
  accuracy: number = 0;
  retention: number = 0;
  readiness: number = 0;
  learnedWeight: number = 0;
  totalWeight: number = 0;
}

/** 本机账号。密码只存加盐哈希，不存明文。 */
export class Account {
  username: string = '';
  hash: string = '';
  salt: string = '';
  createdAt: number = 0;
  lastLogin: number = 0;
}
