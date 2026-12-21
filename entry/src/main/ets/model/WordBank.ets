import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { WordItem } from './Types';

interface RawWord {
  id: number;
  word: string;
  phonetic_us?: string;
  phonetic_uk?: string;
  pos?: string[];
  meanings?: string[];
  levels?: string[];
  level_key?: string;
  level_label?: string;
  zipf?: number;
  is_high_freq?: boolean;
}

/**
 * 词库：启动时把 rawfile/words.json（8510 词）解析进内存并建索引。
 *
 * 端上常驻内存比每次查库快得多，代价约 20MB 堆内存，对 8GB 设备可忽略。
 * 难度档在载入时一次算好（原来每次取卡都要重算 zipf 判据，纯浪费）。
 */
export class WordBank {
  private static items: WordItem[] = [];
  private static byId: Map<number, WordItem> = new Map<number, WordItem>();
  private static byWord: Map<string, WordItem> = new Map<string, WordItem>();
  private static poolCache: Map<string, WordItem[]> = new Map<string, WordItem[]>();
  private static loaded: boolean = false;

  static load(context: common.UIAbilityContext): number {
    if (WordBank.loaded) {
      return WordBank.items.length;
    }
    const raw: Uint8Array = context.resourceManager.getRawFileContentSync('words.json');
    const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
    const parsed = JSON.parse(text) as RawWord[];
    const items: WordItem[] = [];
    parsed.forEach((row: RawWord) => {
      const item = new WordItem();
      item.id = row.id;
      item.word = row.word;
      item.phoneticUs = row.phonetic_us ?? '';
      item.phoneticUk = row.phonetic_uk ?? '';
      item.pos = row.pos ?? [];
      item.meanings = row.meanings ?? [];
      item.levels = row.levels ?? [];
      item.levelKey = row.level_key ?? 'cet4';
      item.levelLabel = row.level_label ?? '';
      item.zipf = row.zipf ?? 0;
      item.highFreq = row.is_high_freq === true;
      item.tier = WordBank.computeTier(item);
      items.push(item);
      WordBank.byId.set(item.id, item);
      WordBank.byWord.set(item.word.toLowerCase(), item);
    });
    WordBank.items = items;
    WordBank.loaded = true;
    return items.length;
  }

  /** 与网页版一致的判据：高频或 zipf≥5 记基础，zipf≥4 进阶，其余冲刺。 */
  private static computeTier(item: WordItem): number {
    if (item.highFreq || item.zipf >= 5.0) {
      return 1;
    }
    if (item.zipf >= 4.0) {
      return 2;
    }
    return 3;
  }

  static all(): WordItem[] {
    return WordBank.items;
  }

  static size(): number {
    return WordBank.items.length;
  }

  static findById(id: number): WordItem | undefined {
    return WordBank.byId.get(id);
  }

  static findByWord(word: string): WordItem | undefined {
    return WordBank.byWord.get(word.trim().toLowerCase());
  }

  static forLevel(level: string): WordItem[] {
    return WordBank.pool(level, 0);
  }

  /** 级别 + 难度档的交集，带缓存。tier=0 表示全部档位。 */
  static pool(level: string, tier: number): WordItem[] {
    const key = `${level}#${tier}`;
    const cached = WordBank.poolCache.get(key);
    if (cached !== undefined) {
      return cached;
    }
    const list = WordBank.items.filter((item: WordItem) =>
      item.levels.includes(level) && (tier === 0 || item.tier === tier));
    WordBank.poolCache.set(key, list);
    return list;
  }

  static tierOf(item: WordItem): number {
    return item.tier;
  }

  /** 词库页筛选：关键词 + 状态。state: all | learned | new | due | forgotten */
  static filter(level: string, keyword: string, state: string,
    learnedOf: (word: string) => number, dueOf: (word: string) => number,
    correctOf: (word: string) => number, limit: number): WordItem[] {
    const pool = WordBank.pool(level, 0);
    const key = keyword.trim().toLowerCase();
    const out: WordItem[] = [];
    for (let i = 0; i < pool.length; i++) {
      const item = pool[i];
      if (key.length > 0) {
        let hit = item.word.toLowerCase().includes(key);
        if (!hit) {
          for (let m = 0; m < item.meanings.length; m++) {
            if (item.meanings[m].includes(key)) {
              hit = true;
              break;
            }
          }
        }
        if (!hit) {
          continue;
        }
      }
      const learnedAt = learnedOf(item.word);
      const dueAt = dueOf(item.word);
      if (state === 'learned' && learnedAt === 0) {
        continue;
      }
      if (state === 'new' && learnedAt > 0) {
        continue;
      }
      if (state === 'due' && !(learnedAt > 0 && dueAt > 0 && dueAt <= Date.now())) {
        continue;
      }
      // 学习中：拼对过但还没点亮。这一档以前没有，导致「背过一次」在词库里看不见。
      if (state === 'learning' && !(learnedAt === 0 && correctOf(item.word) > 0)) {
        continue;
      }
      out.push(item);
      if (out.length >= limit) {
        break;
      }
    }
    return out;
  }
}
