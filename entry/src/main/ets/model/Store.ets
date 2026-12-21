import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Account, ExamRecord, Progress, Settings } from './Types';

/**
 * 持久化层：关系型数据库（RdbStore）。
 *
 * 设计取向与网页版一致 —— 学习状态必须落在账户/设备上，不能只留在内存或
 * 按 origin 隔离的 localStorage 里。这里把四类数据分开存：
 *
 *   progress    每词的记忆状态（主键 word）
 *   attempts    每一次作答流水（用于今日统计、7 日趋势、连续天数）
 *   exam_record 题库作答记录（主键 qid）
 *   exam_wrong  错题本（主键 qid）
 *   kv          设置、题库浏览位置等零散键值
 *
 * 所有写操作串行化到一个 Promise 链上，避免并发写同一条记录时报错。
 */
export class Store {
  private static db: relationalStore.RdbStore | null = null;
  private static writeChain: Promise<void> = Promise.resolve();

  static readonly KV_SETTINGS: string = 'settings';
  static readonly KV_EXAM_POS: string = 'exam_position';

  private static requireDb(): relationalStore.RdbStore {
    const db: relationalStore.RdbStore | null = Store.db;
    if (db === null) {
      throw new Error('store 未初始化');
    }
    return db;
  }

  static ready(): boolean {
    return Store.db !== null;
  }

  // ---------------------------------------------------------------- 账号库

  private static accounts: relationalStore.RdbStore | null = null;

  /** 账号库独立于学习数据，切换账号时不需要重开。 */
  static async initAccounts(context: common.UIAbilityContext): Promise<void> {
    if (Store.accounts !== null) {
      return;
    }
    const config: relationalStore.StoreConfig = {
      name: 'wordisle_accounts.db',
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const db = await relationalStore.getRdbStore(context, config);
    await db.execute('CREATE TABLE IF NOT EXISTS account (' +
      'username TEXT PRIMARY KEY, hash TEXT, salt TEXT, ' +
      'created_at INTEGER, last_login INTEGER)');
    await db.execute('CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT)');
    Store.accounts = db;
  }

  private static requireAccounts(): relationalStore.RdbStore {
    const db: relationalStore.RdbStore | null = Store.accounts;
    if (db === null) {
      throw new Error('账号库未初始化');
    }
    return db;
  }

  static async findAccount(username: string): Promise<Account | null> {
    const db = Store.requireAccounts();
    const rs = await db.querySql(
      'SELECT username, hash, salt, created_at, last_login FROM account WHERE username = ?',
      [username]);
    let found: Account | null = null;
    if (rs.goToNextRow()) {
      const acc = new Account();
      acc.username = rs.getString(0);
      acc.hash = rs.getString(1);
      acc.salt = rs.getString(2);
      acc.createdAt = rs.getLong(3);
      acc.lastLogin = rs.getLong(4);
      found = acc;
    }
    rs.close();
    return found;
  }

  static async createAccount(acc: Account): Promise<boolean> {
    const db = Store.requireAccounts();
    const exists = await Store.findAccount(acc.username);
    if (exists !== null) {
      return false;
    }
    await db.execute('INSERT INTO account (username, hash, salt, created_at, last_login) ' +
      'VALUES (?,?,?,?,?)',
      [acc.username, acc.hash, acc.salt, acc.createdAt, acc.lastLogin]);
    return true;
  }

  static async touchLogin(username: string): Promise<void> {
    const db = Store.requireAccounts();
    await db.execute('UPDATE account SET last_login = ? WHERE username = ?',
      [Date.now(), username]);
  }

  static async listAccounts(): Promise<Account[]> {
    const db = Store.requireAccounts();
    const rs = await db.querySql(
      'SELECT username, hash, salt, created_at, last_login FROM account ORDER BY last_login DESC');
    const list: Account[] = [];
    while (rs.goToNextRow()) {
      const acc = new Account();
      acc.username = rs.getString(0);
      acc.hash = rs.getString(1);
      acc.salt = rs.getString(2);
      acc.createdAt = rs.getLong(3);
      acc.lastLogin = rs.getLong(4);
      list.push(acc);
    }
    rs.close();
    return list;
  }

  static async getMeta(key: string): Promise<string> {
    const db = Store.requireAccounts();
    const rs = await db.querySql('SELECT v FROM meta WHERE k = ?', [key]);
    let value = '';
    if (rs.goToNextRow()) {
      value = rs.getString(0);
    }
    rs.close();
    return value;
  }

  static async setMeta(key: string, value: string): Promise<void> {
    const db = Store.requireAccounts();
    await db.execute('INSERT OR REPLACE INTO meta (k, v) VALUES (?,?)', [key, value]);
  }

  /** 切换账号前先把当前库关掉，避免句柄泄漏。 */
  static async closeStudy(): Promise<void> {
    const db = Store.db;
    Store.db = null;
    Store.writeChain = Promise.resolve();
    if (db !== null) {
      try {
        await db.close();
      } catch (error) {
        console.warn('[store] 关库失败');
      }
    }
  }

  /** 最近 N 次作答的正确率（0–1），无记录返回 -1 交由调用方兜底。 */
  static async recentAccuracy(limit: number): Promise<number> {
    const db = Store.requireDb();
    const rs = await db.querySql(
      'SELECT correct FROM attempts ORDER BY ts DESC LIMIT ?', [limit]);
    let total = 0;
    let ok = 0;
    while (rs.goToNextRow()) {
      total += 1;
      if (rs.getLong(0) === 1) {
        ok += 1;
      }
    }
    rs.close();
    return total === 0 ? -1 : ok / total;
  }

  /**
   * 建库建表。重复调用安全。
   *
   * dbKey 用于按账号切库：每个账号一个独立文件（wordisle_<账号>.db），
   * 这样所有既有的读写语句都不用加 user 维度，也天然做到账号间数据隔离。
   */
  static async init(context: common.UIAbilityContext, dbKey: string): Promise<void> {
    if (Store.db !== null) {
      return;
    }
    const name = dbKey.length === 0 ? 'wordisle.db' : `wordisle_${dbKey}.db`;
    const config: relationalStore.StoreConfig = {
      name: name,
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const db = await relationalStore.getRdbStore(context, config);
    await db.execute('CREATE TABLE IF NOT EXISTS progress (' +
      'word TEXT PRIMARY KEY, attempts INTEGER, correct_total INTEGER, ' +
      'correct_streak INTEGER, wrong_total INTEGER, learned_at INTEGER, ' +
      'last_answer_at INTEGER, review_stage INTEGER, next_review_at INTEGER, ' +
      'review_count INTEGER, lapse_count INTEGER, hint_count INTEGER)');
    await db.execute('CREATE TABLE IF NOT EXISTS attempts (' +
      'id INTEGER PRIMARY KEY AUTOINCREMENT, word TEXT, correct INTEGER, ' +
      'mode TEXT, ts INTEGER)');
    await db.execute('CREATE TABLE IF NOT EXISTS exam_record (' +
      'qid TEXT PRIMARY KEY, selected TEXT, correct INTEGER, at INTEGER)');
    await db.execute('CREATE TABLE IF NOT EXISTS exam_wrong (' +
      'qid TEXT PRIMARY KEY, at INTEGER)');
    await db.execute('CREATE TABLE IF NOT EXISTS kv (' +
      'k TEXT PRIMARY KEY, v TEXT)');
    await db.execute('CREATE TABLE IF NOT EXISTS exam_custom (' +
      'id TEXT PRIMARY KEY, subject TEXT, year INTEGER, kind TEXT, body TEXT)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_attempts_ts ON attempts(ts)');
    Store.db = db;
  }

  /** 把写操作排进串行队列。 */
  private static enqueue(task: () => Promise<void>): void {
    Store.writeChain = Store.writeChain.then(task).catch((error: Error) => {
      console.error(`[store] 写入失败: ${error.message}`);
    });
  }

  /** 等待队列清空，退出前保证落盘。 */
  static async flush(): Promise<void> {
    await Store.writeChain;
  }

  // ---------------------------------------------------------------- 进度

  static async loadProgress(): Promise<Map<string, Progress>> {
    const map: Map<string, Progress> = new Map<string, Progress>();
    const db = Store.requireDb();
    const rs = await db.querySql('SELECT word, attempts, correct_total, correct_streak, ' +
      'wrong_total, learned_at, last_answer_at, review_stage, next_review_at, ' +
      'review_count, lapse_count, hint_count FROM progress');
    while (rs.goToNextRow()) {
      const item = new Progress();
      item.word = rs.getString(0);
      item.attempts = rs.getLong(1);
      item.correctTotal = rs.getLong(2);
      item.correctStreak = rs.getLong(3);
      item.wrongTotal = rs.getLong(4);
      item.learnedAt = rs.getLong(5);
      item.lastAnswerAt = rs.getLong(6);
      item.reviewStage = rs.getLong(7);
      item.nextReviewAt = rs.getLong(8);
      item.reviewCount = rs.getLong(9);
      item.lapseCount = rs.getLong(10);
      item.hintCount = rs.getLong(11);
      map.set(item.word, item);
    }
    rs.close();
    return map;
  }

  /** 单条进度落盘（作答后调用，只写这一行，O(1)）。 */
  static saveProgress(item: Progress): void {
    Store.enqueue(async () => {
      const db = Store.requireDb();
      await db.execute('INSERT OR REPLACE INTO progress (word, attempts, correct_total, ' +
        'correct_streak, wrong_total, learned_at, last_answer_at, review_stage, ' +
        'next_review_at, review_count, lapse_count, hint_count) ' +
        'VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
        [item.word, item.attempts, item.correctTotal, item.correctStreak, item.wrongTotal,
          item.learnedAt, item.lastAnswerAt, item.reviewStage, item.nextReviewAt,
          item.reviewCount, item.lapseCount, item.hintCount]);
    });
  }

  static logAttempt(word: string, correct: boolean, mode: string): void {
    const now = Date.now();
    Store.enqueue(async () => {
      const db = Store.requireDb();
      await db.execute('INSERT INTO attempts (word, correct, mode, ts) VALUES (?,?,?,?)',
        [word, correct ? 1 : 0, mode, now]);
    });
  }

  // ---------------------------------------------------------------- 统计

  private static startOfDay(offsetDays: number): number {
    const date = new Date();
    date.setHours(0, 0, 0, 0);
    return date.getTime() + offsetDays * 86400000;
  }

  /** 今日作答数与正确数。 */
  static async todayCounters(): Promise<number[]> {
    const db = Store.requireDb();
    const from = Store.startOfDay(0);
    const rs = await db.querySql(
      'SELECT COUNT(*), SUM(correct) FROM attempts WHERE ts >= ?', [from]);
    let total = 0;
    let ok = 0;
    if (rs.goToNextRow()) {
      total = rs.getLong(0);
      ok = rs.getLong(1);
    }
    rs.close();
    return [total, ok];
  }

  /** 最近 N 天每天的作答量与正确量，按天升序。 */
  static async dailySeries(days: number): Promise<number[][]> {
    const db = Store.requireDb();
    const from = Store.startOfDay(-(days - 1));
    const rs = await db.querySql('SELECT ts, correct FROM attempts WHERE ts >= ? ORDER BY ts', [from]);
    const result: number[][] = [];
    for (let i = 0; i < days; i++) {
      result.push([0, 0]);
    }
    const base = Store.startOfDay(-(days - 1));
    while (rs.goToNextRow()) {
      const ts = rs.getLong(0);
      const ok = rs.getLong(1);
      const index = Math.floor((ts - base) / 86400000);
      if (index >= 0 && index < days) {
        result[index][0] += 1;
        result[index][1] += ok;
      }
    }
    rs.close();
    return result;
  }

  /** 连续学习天数：从今天（或昨天）往回数。 */
  static async streakDays(): Promise<number> {
    const db = Store.requireDb();
    const rs = await db.querySql('SELECT DISTINCT ts FROM attempts ORDER BY ts DESC LIMIT 800');
    const days: number[] = [];
    while (rs.goToNextRow()) {
      const ts = rs.getLong(0);
      const date = new Date(ts);
      date.setHours(0, 0, 0, 0);
      const day = date.getTime();
      if (days.length === 0 || days[days.length - 1] !== day) {
        days.push(day);
      }
    }
    rs.close();
    if (days.length === 0) {
      return 0;
    }
    const today = Store.startOfDay(0);
    let cursor = days[0] === today ? today : (days[0] === today - 86400000 ? today - 86400000 : -1);
    if (cursor < 0) {
      return 0;
    }
    let streak = 0;
    for (let i = 0; i < days.length; i++) {
      if (days[i] === cursor) {
        streak += 1;
        cursor -= 86400000;
      } else {
        break;
      }
    }
    return streak;
  }

  // ---------------------------------------------------------------- 题库

  static async loadExamRecords(): Promise<Map<string, ExamRecord>> {
    const map: Map<string, ExamRecord> = new Map<string, ExamRecord>();
    const db = Store.requireDb();
    const rs = await db.querySql('SELECT qid, selected, correct, at FROM exam_record');
    while (rs.goToNextRow()) {
      const item = new ExamRecord();
      item.qid = rs.getString(0);
      item.selected = rs.getString(1);
      item.correct = rs.getLong(2) === 1;
      item.at = rs.getLong(3);
      map.set(item.qid, item);
    }
    rs.close();
    return map;
  }

  static saveExamRecord(record: ExamRecord): void {
    Store.enqueue(async () => {
      const db = Store.requireDb();
      await db.execute('INSERT OR REPLACE INTO exam_record (qid, selected, correct, at) VALUES (?,?,?,?)',
        [record.qid, record.selected, record.correct ? 1 : 0, record.at]);
    });
  }

  /** 导入的题目：整条 JSON 存 body，字段解析交给 ExamBank。 */
  static async loadCustomBodies(): Promise<string[]> {
    const db = Store.requireDb();
    const rs = await db.querySql('SELECT body FROM exam_custom ORDER BY subject, year, id');
    const list: string[] = [];
    while (rs.goToNextRow()) {
      list.push(rs.getString(0));
    }
    rs.close();
    return list;
  }

  /**
   * 导入是「覆盖 + 追加」语义：同 id 覆盖，其余保留。
   * batchInsert 没有冲突策略参数，所以先按 id 批量删掉旧的，再插新的。
   */
  static async upsertCustom(items: relationalStore.ValuesBucket[]): Promise<number> {
    if (items.length === 0) {
      return 0;
    }
    const db = Store.requireDb();
    for (let i = 0; i < items.length; i += 100) {
      const chunk = items.slice(i, i + 100);
      const args: relationalStore.ValueType[] = [];
      let marks = '';
      for (let k = 0; k < chunk.length; k++) {
        marks += (k === 0 ? '?' : ',?');
        const value = chunk[k]['id'];
        args.push(value === undefined ? '' : value);
      }
      await db.execute(`DELETE FROM exam_custom WHERE id IN (${marks})`, args);
      await db.batchInsert('exam_custom', chunk);
    }
    return items.length;
  }

  static async clearCustom(): Promise<void> {
    const db = Store.requireDb();
    await db.execute('DELETE FROM exam_custom');
  }

  static async loadWrong(): Promise<string[]> {
    const db = Store.requireDb();
    const rs = await db.querySql('SELECT qid FROM exam_wrong ORDER BY at DESC');
    const list: string[] = [];
    while (rs.goToNextRow()) {
      list.push(rs.getString(0));
    }
    rs.close();
    return list;
  }

  static setWrong(qid: string, wrong: boolean): void {
    Store.enqueue(async () => {
      const db = Store.requireDb();
      if (wrong) {
        await db.execute('INSERT OR REPLACE INTO exam_wrong (qid, at) VALUES (?,?)', [qid, Date.now()]);
      } else {
        await db.execute('DELETE FROM exam_wrong WHERE qid = ?', [qid]);
      }
    });
  }

  // ---------------------------------------------------------------- 键值

  private static async kvGetRaw(key: string): Promise<string> {
    const db = Store.requireDb();
    const rs = await db.querySql('SELECT v FROM kv WHERE k = ?', [key]);
    let value = '';
    if (rs.goToNextRow()) {
      value = rs.getString(0);
    }
    rs.close();
    return value;
  }

  static async getSettings(): Promise<Settings> {
    const settings = new Settings();
    try {
      const raw = await Store.kvGetRaw(Store.KV_SETTINGS);
      if (raw.length === 0) {
        return settings;
      }
      const parsed = JSON.parse(raw) as Settings;
      settings.level = parsed.level ?? settings.level;
      settings.tier = parsed.tier ?? settings.tier;
      settings.dailyGoal = parsed.dailyGoal ?? settings.dailyGoal;
      settings.ttsEnabled = parsed.ttsEnabled ?? settings.ttsEnabled;
      settings.ttsRate = parsed.ttsRate ?? settings.ttsRate;
      settings.studyMode = parsed.studyMode ?? settings.studyMode;
      settings.haptic = parsed.haptic ?? settings.haptic;
      settings.saveEnergy = parsed.saveEnergy ?? settings.saveEnergy;
    } catch (error) {
      console.error(`[store] 设置读取失败: ${(error as Error).message}`);
    }
    return settings;
  }

  static saveSettings(settings: Settings): void {
    Store.enqueue(async () => {
      const db = Store.requireDb();
      await db.execute('INSERT OR REPLACE INTO kv (k, v) VALUES (?,?)',
        [Store.KV_SETTINGS, JSON.stringify(settings)]);
    });
  }

  static async getPosition(): Promise<string> {
    try {
      return await Store.kvGetRaw(Store.KV_EXAM_POS);
    } catch (error) {
      return '';
    }
  }

  static savePosition(json: string): void {
    Store.enqueue(async () => {
      const db = Store.requireDb();
      await db.execute('INSERT OR REPLACE INTO kv (k, v) VALUES (?,?)', [Store.KV_EXAM_POS, json]);
    });
  }

  // ---------------------------------------------------------------- 维护

  /** 清空所有学习数据（保留设置）。 */
  static async clearStudy(): Promise<void> {
    const db = Store.requireDb();
    await db.execute('DELETE FROM progress');
    await db.execute('DELETE FROM attempts');
  }

  static async clearExam(): Promise<void> {
    const db = Store.requireDb();
    await db.execute('DELETE FROM exam_record');
    await db.execute('DELETE FROM exam_wrong');
    await db.execute('DELETE FROM kv WHERE k = ?', [Store.KV_EXAM_POS]);
  }

  static async clearAll(): Promise<void> {
    await Store.clearStudy();
    await Store.clearExam();
  }

  /** 导入时整体覆盖进度（分批写，避免一次事务过大）。 */
  static async replaceProgress(items: Progress[]): Promise<void> {
    const db = Store.requireDb();
    await db.execute('DELETE FROM progress');
    for (let i = 0; i < items.length; i += 200) {
      const chunk = items.slice(i, i + 200);
      const rows: relationalStore.ValuesBucket[] = [];
      chunk.forEach((item: Progress) => {
        const row: relationalStore.ValuesBucket = {
          'word': item.word,
          'attempts': item.attempts,
          'correct_total': item.correctTotal,
          'correct_streak': item.correctStreak,
          'wrong_total': item.wrongTotal,
          'learned_at': item.learnedAt,
          'last_answer_at': item.lastAnswerAt,
          'review_stage': item.reviewStage,
          'next_review_at': item.nextReviewAt,
          'review_count': item.reviewCount,
          'lapse_count': item.lapseCount,
          'hint_count': item.hintCount
        } as relationalStore.ValuesBucket;
        rows.push(row);
      });
      await db.batchInsert('progress', rows);
    }
  }
}
