import { vibrator } from '@kit.SensorServiceKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 触感反馈。
 *
 * 学习场景里反馈要「短、密、不烦人」，所以固定 12ms 一次点按脉冲。
 * 部分设备/模拟器没有马达，调用会失败 —— 静默忽略，不影响主流程。
 */
export function tapFeedback(enabled: boolean): void {
  if (!enabled) {
    return;
  }
  try {
    vibrator.startVibration({ type: 'time', duration: 12 }, { id: 0, usage: 'touch' })
      .catch((error: BusinessError) => {
        console.warn(`[haptics] ${error.message}`);
      });
  } catch (error) {
    console.warn('[haptics] 不可用');
  }
}

/** 判定正确/错误时更明显的一次反馈。 */
export function verdictFeedback(enabled: boolean, correct: boolean): void {
  if (!enabled) {
    return;
  }
  try {
    vibrator.startVibration({ type: 'time', duration: correct ? 18 : 34 }, { id: 0, usage: 'touch' })
      .catch((error: BusinessError) => {
        console.warn(`[haptics] ${error.message}`);
      });
  } catch (error) {
    console.warn('[haptics] 不可用');
  }
}
