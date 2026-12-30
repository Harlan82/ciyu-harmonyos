import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { BackupPayload, ExamRecord, Progress, Settings } from '../model/Types';
import { Store } from '../model/Store';

/**
 * 数据备份：导出为一份 JSON，可换机导入。
 *
 * 用系统文件选择器（DocumentViewPicker）落地，不申请存储权限 ——
 * 用户自己选目录、自己选文件，权限边界最干净。
 */
export class Backup {
  /** 导出：返回给用户看的结果文案。 */
  static async export(ctx: common.UIAbilityContext, settings: Settings): Promise<string> {
    try {
      const payload = new BackupPayload();
      payload.version = 1;
      payload.exportedAt = Date.now();
      payload.settings = settings;

      const progressMap = await Store.loadProgress();
      const progressList: Progress[] = [];
      progressMap.forEach((value: Progress) => {
        progressList.push(value);
      });
      payload.progress = progressList;

      const records = await Store.loadExamRecords();
      const recordList: ExamRecord[] = [];
      records.forEach((value: ExamRecord) => {
        recordList.push(value);
      });
      payload.examRecords = recordList;
      payload.wrong = await Store.loadWrong();

      const text = JSON.stringify(payload);
      const options = new picker.DocumentSaveOptions();
      const stamp = new Date();
      const name = `wordisle-${stamp.getFullYear()}${Backup.pad(stamp.getMonth() + 1)}` +
        `${Backup.pad(stamp.getDate())}.json`;
      options.newFileNames = [name];
      options.fileSuffixChoices = ['.json'];
      const view = new picker.DocumentViewPicker(ctx);
      const uris = await view.save(options);
      if (uris.length === 0) {
        return '已取消导出';
      }
      const file: fs.File = await fs.open(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        await fs.write(file.fd, text);
      } finally {
        await fs.close(file);
      }
      return `已导出 ${progressList.length} 条进度 · ${recordList.length} 条刷题记录`;
    } catch (error) {
      const err = error as BusinessError;
      return `导出失败：${err.message}`;
    }
  }

  private static pad(value: number): string {
    return value < 10 ? `0${value}` : `${value}`;
  }

  /** 导入：读回备份并整体覆盖本机数据。 */
  static async import(ctx: common.UIAbilityContext): Promise<string> {
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['.json'];
      const view = new picker.DocumentViewPicker(ctx);
      const uris = await view.select(options);
      if (uris.length === 0) {
        return '已取消导入';
      }
      const stat = fs.statSync(uris[0]);
      if (stat.size <= 0) {
        return '文件为空';
      }
      const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(stat.size);
      const read = fs.readSync(file.fd, buffer);
      fs.closeSync(file);
      const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer, 0, read));
      const payload = JSON.parse(text) as BackupPayload;
      if (payload.progress === undefined || payload.progress.length === 0) {
        return '文件里没有可导入的进度';
      }
      await Store.replaceProgress(payload.progress);
      await Store.clearExam();
      if (payload.examRecords !== undefined) {
        payload.examRecords.forEach((record: ExamRecord) => {
          Store.saveExamRecord(record);
        });
      }
      if (payload.wrong !== undefined) {
        payload.wrong.forEach((qid: string) => {
          Store.setWrong(qid, true);
        });
      }
      return `已导入 ${payload.progress.length} 条进度`;
    } catch (error) {
      const err = error as BusinessError;
      return `导入失败：${err.message}`;
    }
  }
}
