import { motion } from '@kit.MultimodalAwarenessKit';
import { BusinessError } from '@kit.BasicServicesKit';

/** 握持手状态：与系统枚举保持一致。 */
export enum HandSide {
  Unknown = 0,
  Left = 1,
  Right = 2,
  Both = 3
}

/**
 * 智感握姿。
 *
 * 走官方 MultimodalAwarenessKit 的 holdingHandChanged 事件，由系统完成传感器融合，
 * 应用只拿枚举结果（接触不到原始数据，隐私边界清晰）。
 *
 * 必须有降级：该能力只在部分机型开放，未支持时订阅会抛 801；
 * 模拟器一般也不支持。此时保持默认布局，功能不受影响。
 */
export class GripAwareness {
  private side: HandSide = HandSide.Unknown;
  private supported: boolean = false;
  private subscribed: boolean = false;
  private listener: ((status: motion.HoldingHandStatus) => void) | null = null;
  private onChange: (side: HandSide) => void = () => {};

  isSupported(): boolean {
    return this.supported;
  }

  current(): HandSide {
    return this.side;
  }

  start(onChange: (side: HandSide) => void): void {
    this.onChange = onChange;
    if (this.subscribed) {
      return;
    }
    const callback = (status: motion.HoldingHandStatus): void => {
      this.side = GripAwareness.fromStatus(status);
      this.supported = true;
      this.onChange(this.side);
    };
    this.listener = callback;
    try {
      motion.on('holdingHandChanged', callback);
      this.subscribed = true;
    } catch (error) {
      const err = error as BusinessError;
      // 801 = 设备不支持；其余错误同样降级，不影响主流程
      this.supported = false;
      console.info(`[grip] 智感握姿不可用，code=${err.code}，使用默认布局`);
    }
  }

  stop(): void {
    if (!this.subscribed || this.listener === null) {
      return;
    }
    try {
      motion.off('holdingHandChanged', this.listener);
    } catch (error) {
      const err = error as BusinessError;
      console.info(`[grip] 取消订阅失败 code=${err.code}`);
    }
    this.subscribed = false;
    this.listener = null;
  }

  private static fromStatus(status: motion.HoldingHandStatus): HandSide {
    switch (status) {
      case motion.HoldingHandStatus.LEFT_HAND_HELD:
        return HandSide.Left;
      case motion.HoldingHandStatus.RIGHT_HAND_HELD:
        return HandSide.Right;
      case motion.HoldingHandStatus.BOTH_HANDS_HELD:
        return HandSide.Both;
      default:
        return HandSide.Unknown;
    }
  }
}

export const grip: GripAwareness = new GripAwareness();
