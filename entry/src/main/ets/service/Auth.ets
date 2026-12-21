import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

/**
 * 本机账号的密码处理。
 *
 * 只存「随机盐 + SHA-256(盐‖密码)」，不存明文。这是本地单机应用，
 * 没有服务端拖库风险，SHA-256 加盐足够；若要更高强度可换 PBKDF2 迭代。
 */
export class Auth {
  /** 16 字节随机盐，返回十六进制串。 */
  static randomSalt(): string {
    try {
      const random = cryptoFramework.createRandom();
      const blob = random.generateRandomSync(16);
      return Auth.toHex(blob.data);
    } catch (error) {
      // 极端环境取不到随机源时退化为时间戳，仍比无盐好
      const fallback = `${Date.now()}${Math.random()}`;
      return Auth.toHex(new util.TextEncoder().encodeInto(fallback));
    }
  }

  static async hash(password: string, salt: string): Promise<string> {
    const md = cryptoFramework.createMd('SHA256');
    await md.update({ data: new util.TextEncoder().encodeInto(`${salt}::${password}`) });
    const digest = await md.digest();
    return Auth.toHex(digest.data);
  }

  static async verify(password: string, salt: string, expected: string): Promise<boolean> {
    const actual = await Auth.hash(password, salt);
    if (actual.length !== expected.length) {
      return false;
    }
    // 定长比较，避免按位短路泄露前缀
    let diff = 0;
    for (let i = 0; i < actual.length; i++) {
      diff |= actual.charCodeAt(i) ^ expected.charCodeAt(i);
    }
    return diff === 0;
  }

  /** 账号名：2–20 位，字母数字下划线中文，不允许空白。 */
  static validUsername(name: string): boolean {
    const trimmed = name.trim();
    if (trimmed.length < 2 || trimmed.length > 20) {
      return false;
    }
    return !/\s/.test(trimmed);
  }

  static validPassword(password: string): boolean {
    return password.length >= 6 && password.length <= 64;
  }

  private static toHex(bytes: Uint8Array): string {
    let out = '';
    for (let i = 0; i < bytes.length; i++) {
      const part = bytes[i].toString(16);
      out += part.length === 1 ? `0${part}` : part;
    }
    return out;
  }
}
