import { textToSpeech } from '@kit.CoreSpeechKit';
import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 发音：系统语音合成（CoreSpeechKit）。
 *
 * 华为设备上的 TTS 引擎与 AOSP 不同，语言包是按需下发的，所以这里做了两件事：
 *   1. 先试英式/美式发音，失败再退回中文引擎 + 英文语境（读单词仍可用）
 *   2. 任何一步失败都只置标记、不抛错 —— 发音缺失不能影响背词主流程
 *
 * 引擎创建有成本（约 200ms），首次用到才初始化。
 */
export class Tts {
  private engine: textToSpeech.TextToSpeechEngine | null = null;
  private language: string = '';
  private initializing: boolean = false;
  private available: boolean = false;
  private ticket: number = 0;

  isAvailable(): boolean {
    return this.available;
  }

  /** 依次尝试候选语言，成功一个就停下。 */
  async init(): Promise<boolean> {
    if (this.engine !== null) {
      return this.available;
    }
    if (this.initializing) {
      return this.available;
    }
    this.initializing = true;
    const candidates: string[] = ['en-US', 'en-GB', 'zh-CN'];
    for (let i = 0; i < candidates.length; i++) {
      const language = candidates[i];
      try {
        const params: textToSpeech.CreateEngineParams = {
          language: language,
          person: 0,
          online: 0
        };
        const engine = await textToSpeech.createEngine(params);
        engine.setListener({
          onStart: (requestId: string, response: textToSpeech.StartResponse) => {
          },
          onComplete: (requestId: string, response: textToSpeech.CompleteResponse) => {
          },
          onStop: (requestId: string, response: textToSpeech.StopResponse) => {
          },
          onError: (requestId: string, errorCode: number, errorMessage: string) => {
            console.warn(`[tts] ${errorCode} ${errorMessage}`);
          }
        });
        this.engine = engine;
        this.language = language;
        this.available = true;
        this.initializing = false;
        return true;
      } catch (error) {
        const err = error as BusinessError;
        console.warn(`[tts] ${language} 不可用: ${err.message}`);
      }
    }
    this.initializing = false;
    this.available = false;
    return false;
  }

  /** 朗读一个单词。rate 为 0.5–2.0，1.0 是正常语速。 */
  speak(word: string, rate: number): void {
    const engine = this.engine;
    if (engine === null || word.length === 0) {
      return;
    }
    this.ticket += 1;
    const extra: Record<string, Object> = {
      'speed': Math.min(Math.max(rate, 0.5), 2.0),
      'volume': 1.0,
      'pitch': 1.0,
      'queueMode': 0
    };
    if (this.language !== 'en-US' && this.language !== 'en-GB') {
      extra['languageContext'] = 'en-US';
    }
    const speakParams: textToSpeech.SpeakParams = {
      requestId: `w${this.ticket}`,
      extraParams: extra
    };
    try {
      engine.speak(word, speakParams);
    } catch (error) {
      const err = error as BusinessError;
      console.warn(`[tts] speak 失败: ${err.message}`);
    }
  }

  stop(): void {
    const engine = this.engine;
    if (engine === null) {
      return;
    }
    try {
      engine.stop();
    } catch (error) {
      console.warn('[tts] stop 失败');
    }
  }

  release(): void {
    const engine = this.engine;
    this.engine = null;
    this.available = false;
    if (engine === null) {
      return;
    }
    try {
      engine.shutdown();
    } catch (error) {
      console.warn('[tts] shutdown 失败');
    }
  }
}

export const tts: Tts = new Tts();
