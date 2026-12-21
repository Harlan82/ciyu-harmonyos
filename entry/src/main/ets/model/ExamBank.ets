import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { ExamQuestion } from './Types';
import { Store } from './Store';

interface RawQuestion {
  id: string;
  subject?: string;
  year: number;
  number?: number;
  kind?: string;
  question?: string;
  passage?: string;
  options?: Record<string, string>;
  images?: string[];
  answer?: string[];
  explanation?: string;
  analysis_images?: string[];
  source?: string;
}

/** 导入校验结果：成功带条目，失败带原因。 */
export class ImportResult {
  ok: boolean = false;
  imported: number = 0;
  message: string = '';
  rows: relationalStore.ValuesBucket[] = [];
}

/**
 * 题库。
 *
 * 两类题目并存：
 *   · 内置 408（2009–2025，680 道）：题干与解析是扫描图，随包分发
 *   · 导入题库：文本题，按原版规则校验后写库，可覆盖同 id
 *
 * 科目沿用原版编码：101 政治 / 201 英语一 / 301 数学一 / 408 计算机。
 * 其余科目保留入口但默认空着 —— 与原版「占位」一致，导入后自动出现题目。
 */
export class ExamBank {
  private static builtin: ExamQuestion[] = [];
  private static custom: ExamQuestion[] = [];
  private static byId: Map<string, ExamQuestion> = new Map<string, ExamQuestion>();
  private static loaded: boolean = false;

  /** 内置题库：只在启动时读一次。 */
  static load(context: common.UIAbilityContext): number {
    if (ExamBank.loaded) {
      return ExamBank.builtin.length;
    }
    const raw: Uint8Array = context.resourceManager.getRawFileContentSync('exam/index.json');
    const text: string = util.TextDecoder.create('utf-8').decodeToString(raw);
    const parsed = JSON.parse(text) as RawQuestion[];
    const items: ExamQuestion[] = [];
    parsed.forEach((row: RawQuestion) => {
      const item = new ExamQuestion();
      item.id = row.id;
      item.subject = '408';
      item.year = row.year;
      item.number = row.number ?? 0;
      item.kind = row.kind ?? '单选';
      item.question = '';
      item.answers = row.answer ?? [];
      item.gradable = item.answers.length > 0;
      item.builtin = true;
      item.source = row.source ?? '';
      item.images = (row.images ?? []).map((path: string) => `exam/${path}`);
      item.analysisImages = (row.analysis_images ?? []).map((path: string) => `exam/${path}`);

      const options = row.options;
      const keys: string[] = [];
      const texts: string[] = [];
      if (options !== undefined && options !== null) {
        const names: string[] = ['A', 'B', 'C', 'D'];
        names.forEach((name: string) => {
          if (options[name] !== undefined) {
            keys.push(name);
            texts.push(options[name]);
          }
        });
      }
      item.optionKeys = keys.length > 0 ? keys : ['A', 'B', 'C', 'D'];
      item.optionTexts = texts.length > 0 ? texts : ['', '', '', ''];
      items.push(item);
    });
    ExamBank.builtin = items;
    ExamBank.reindex();
    ExamBank.loaded = true;
    return items.length;
  }

  /** 把库里导入的题目读回内存。启动时调用，导入后也调用。 */
  static async loadCustom(): Promise<number> {
    const bodies = await Store.loadCustomBodies();
    const items: ExamQuestion[] = [];
    bodies.forEach((body: string) => {
      try {
        const parsed = JSON.parse(body) as RawQuestion;
        const item = ExamBank.fromImported(parsed);
        if (item !== null) {
          items.push(item);
        }
      } catch (error) {
        console.warn('[exam] 导入题目解析失败，已跳过');
      }
    });
    ExamBank.custom = items;
    ExamBank.reindex();
    return items.length;
  }

  private static fromImported(row: RawQuestion): ExamQuestion | null {
    if (row.id === undefined || row.id.length === 0) {
      return null;
    }
    const item = new ExamQuestion();
    item.id = row.id;
    item.subject = row.subject ?? '408';
    item.year = row.year;
    item.kind = row.kind ?? '单选';
    item.passage = row.passage ?? '';
    item.question = row.question ?? '';
    item.explanation = row.explanation ?? '';
    item.answers = row.answer ?? [];
    item.source = row.source ?? '';
    item.gradable = item.answers.length > 0;
    item.builtin = false;
    item.images = [];
    item.analysisImages = [];
    const options = row.options;
    const keys: string[] = [];
    const texts: string[] = [];
    if (options !== undefined && options !== null) {
      const names: string[] = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'];
      names.forEach((name: string) => {
        if (options[name] !== undefined) {
          keys.push(name);
          texts.push(options[name]);
        }
      });
    }
    item.optionKeys = keys;
    item.optionTexts = texts;
    return item;
  }

  private static reindex(): void {
    const map: Map<string, ExamQuestion> = new Map<string, ExamQuestion>();
    ExamBank.builtin.forEach((item: ExamQuestion) => {
      map.set(item.id, item);
    });
    ExamBank.custom.forEach((item: ExamQuestion) => {
      map.set(item.id, item);
    });
    ExamBank.byId = map;
  }

  static find(id: string): ExamQuestion | undefined {
    return ExamBank.byId.get(id);
  }

  static builtinCount(): number {
    return ExamBank.builtin.length;
  }

  static customCount(): number {
    return ExamBank.custom.length;
  }

  static all(): ExamQuestion[] {
    const list: ExamQuestion[] = [];
    ExamBank.builtin.forEach((item: ExamQuestion) => {
      list.push(item);
    });
    ExamBank.custom.forEach((item: ExamQuestion) => {
      list.push(item);
    });
    return list;
  }

  /**
   * 按科目/年份/题型过滤。
   * wrongOnly 必须显式传入 —— 早先用「wrongIds 为空」判断错题模式，
   * 结果错题本为空时反而退化成全量，列表里全是题、角标却是 0。
   */
  static filter(subject: string, year: number, kind: string,
    wrongOnly: boolean, wrongIds: string[]): ExamQuestion[] {
    const source = ExamBank.all();
    const out: ExamQuestion[] = [];
    for (let i = 0; i < source.length; i++) {
      const item = source[i];
      if (subject.length > 0 && item.subject !== subject) {
        continue;
      }
      if (year > 0 && item.year !== year) {
        continue;
      }
      if (kind.length > 0 && item.kind !== kind) {
        continue;
      }
      if (wrongOnly && wrongIds.indexOf(item.id) < 0) {
        continue;
      }
      out.push(item);
    }
    return out;
  }

  /** 年份列表（受科目约束，避免出现空年份）。 */
  static yearsOf(subject: string): number[] {
    const years: number[] = [];
    ExamBank.all().forEach((item: ExamQuestion) => {
      if (subject.length > 0 && item.subject !== subject) {
        return;
      }
      if (years.indexOf(item.year) < 0) {
        years.push(item.year);
      }
    });
    years.sort((a: number, b: number) => b - a);
    return years;
  }

  /** 各科目题目数，用于科目条上的角标。 */
  static counts(): Map<string, number> {
    const map: Map<string, number> = new Map<string, number>();
    ExamBank.all().forEach((item: ExamQuestion) => {
      const current = map.get(item.subject);
      map.set(item.subject, (current === undefined ? 0 : current) + 1);
    });
    return map;
  }

  static wrongCounts(wrongIds: string[]): Map<string, number> {
    const map: Map<string, number> = new Map<string, number>();
    wrongIds.forEach((id: string) => {
      const item = ExamBank.byId.get(id);
      if (item === undefined) {
        return;
      }
      const current = map.get(item.subject);
      map.set(item.subject, (current === undefined ? 0 : current) + 1);
    });
    return map;
  }

  /**
   * 导入题库：规则与原版一致。
   * 1—5000 道；科目限 101/201/301/408；年份 2009–2025；
   * 题型单选/多选；选项 2–8 个；答案必须落在选项内；单选只能有一个答案。
   */
  static parseImport(text: string): ImportResult {
    const result = new ImportResult();
    let parsed: RawQuestion[] = [];
    try {
      parsed = JSON.parse(text) as RawQuestion[];
    } catch (error) {
      result.message = '不是合法的 JSON 文件';
      return result;
    }
    if (!(parsed instanceof Array) || parsed.length === 0) {
      result.message = '请选择包含 1—5000 道题的 JSON 数组';
      return result;
    }
    if (parsed.length > 5000) {
      result.message = '一次最多导入 5000 道题';
      return result;
    }
    const rows: relationalStore.ValuesBucket[] = [];
    for (let i = 0; i < parsed.length; i++) {
      const row = parsed[i];
      const id = row.id === undefined ? '' : `${row.id}`.trim();
      const subject = row.subject === undefined ? '' : `${row.subject}`;
      const kind = row.kind === undefined ? '' : `${row.kind}`;
      const year = Number(row.year);
      const options = row.options;
      const answer = row.answer;
      const bad = id.length === 0 || id.length > 120
        || ['101', '201', '301', '408'].indexOf(subject) < 0
        || !Number.isInteger(year) || year < 2009 || year > 2025
        || (kind !== '单选' && kind !== '多选')
        || row.question === undefined || `${row.question}`.trim().length === 0
        || `${row.question}`.length > 12000
        || options === undefined || options === null
        || !(answer instanceof Array) || answer.length === 0;
      if (bad) {
        result.message = `第 ${i + 1} 题格式不对：检查编号、科目、年份、题型、选项与答案`;
        return result;
      }
      const keys: string[] = Object.keys(options);
      if (keys.length < 2 || keys.length > 8) {
        result.message = `第 ${i + 1} 题的选项数量应为 2—8 个`;
        return result;
      }
      for (let k = 0; k < keys.length; k++) {
        if (keys[k].length > 8 || options[keys[k]].length > 4000) {
          result.message = `第 ${i + 1} 题的选项过长`;
          return result;
        }
      }
      let answerOk = true;
      for (let a = 0; a < answer.length; a++) {
        if (keys.indexOf(answer[a]) < 0) {
          answerOk = false;
        }
      }
      if (!answerOk || (kind === '单选' && answer.length !== 1)) {
        result.message = `第 ${i + 1} 题的答案不在选项里，或单选出现了多个答案`;
        return result;
      }
      const body: string = JSON.stringify(row);
      const bucket: relationalStore.ValuesBucket = {
        'id': id,
        'subject': subject,
        'year': year,
        'kind': kind,
        'body': body
      } as relationalStore.ValuesBucket;
      rows.push(bucket);
    }
    result.ok = true;
    result.imported = rows.length;
    result.rows = rows;
    return result;
  }

  static async commitImport(rows: relationalStore.ValuesBucket[]): Promise<void> {
    await Store.upsertCustom(rows);
    await ExamBank.loadCustom();
  }
}
