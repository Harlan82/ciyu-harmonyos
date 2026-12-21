import { curves, promptAction } from '@kit.ArkUI';
import { LightButton } from '../component/LightButton';
import { Account } from '../model/Types';
import { Store } from '../model/Store';
import { Auth } from '../service/Auth';
import { Metrics, Palette } from '../theme/Theme';

/**
 * 输入框。做成 @Component 而不是带参 @Builder —— 带参 @Builder 的参数按值捕获，
 * 内部的 onChange 回调在下一次渲染后可能指向旧闭包，表现为「输入不生效」。
 */
@Component
struct LoginField {
  @Prop hint: string = '';
  @Prop isPassword: boolean = false;
  @Prop value: string = '';
  onInput: (next: string) => void = () => {
  };

  build() {
    TextInput({ text: this.value, placeholder: this.hint })
      .type(this.isPassword ? InputType.Password : InputType.Normal)
      .fontSize(15)
      .fontColor(Palette.ink)
      .placeholderColor(Palette.faint)
      .caretColor(Palette.lime)
      .height(48)
      .borderRadius(14)
      .backgroundColor('rgba(255,255,255,0.05)')
      .border({ width: 1, color: Palette.line })
      .onChange((next: string) => {
        this.onInput(next);
      })
  }
}

/**
 * 登录 / 注册。
 *
 * 纯本地账号：密码加随机盐做 SHA-256 后存本机，学习数据按账号分库
 * （wordisle_<账号>.db），换账号即换一份记录，互不干扰。
 *
 * 没有服务端，所以「忘记密码」不存在——忘了就注册新账号，旧数据文件还在。
 */
@Component
export struct LoginView {
  @State mode: string = 'login';
  @State username: string = '';
  @State password: string = '';
  @State confirm: string = '';
  @State error: string = '';
  @State busy: boolean = false;
  @State suggestions: string[] = [];
  @State entry: number = 0;
  onDone: (username: string) => void = () => {
  };

  aboutToAppear(): void {
    animateTo({ duration: 520, curve: curves.springMotion(0.42, 0.92) }, () => {
      this.entry = 1;
    });
    this.loadSuggestions();
  }

  private async loadSuggestions(): Promise<void> {
    try {
      const list = await Store.listAccounts();
      const names: string[] = [];
      list.forEach((acc: Account) => {
        if (names.length < 3) {
          names.push(acc.username);
        }
      });
      this.suggestions = names;
    } catch (error) {
      this.suggestions = [];
    }
  }

  private switchMode(next: string): void {
    this.mode = next;
    this.error = '';
    this.confirm = '';
  }

  private async submit(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.error = '';
    const name = this.username.trim();
    if (!Auth.validUsername(name)) {
      this.error = '账号需 2–20 位，且不含空格';
      return;
    }
    if (!Auth.validPassword(this.password)) {
      this.error = '密码至少 6 位';
      return;
    }
    this.busy = true;
    try {
      if (this.mode === 'register') {
        if (this.password !== this.confirm) {
          this.error = '两次输入的密码不一致';
          this.busy = false;
          return;
        }
        const salt = Auth.randomSalt();
        const hash = await Auth.hash(this.password, salt);
        const account = new Account();
        account.username = name;
        account.hash = hash;
        account.salt = salt;
        account.createdAt = Date.now();
        account.lastLogin = Date.now();
        const created = await Store.createAccount(account);
        if (!created) {
          this.error = '这个账号已经存在，直接登录吧';
          this.mode = 'login';
          this.busy = false;
          return;
        }
        await Store.touchLogin(name);
        await Store.setMeta('current_user', name);
        promptAction.showToast({ message: `欢迎，${name}`, duration: 1500 });
        this.onDone(name);
        return;
      }
      const account = await Store.findAccount(name);
      if (account === null) {
        this.error = '账号不存在，先注册一个';
        this.busy = false;
        return;
      }
      const ok = await Auth.verify(this.password, account.salt, account.hash);
      if (!ok) {
        this.error = '密码不对';
        this.busy = false;
        return;
      }
      await Store.touchLogin(name);
      await Store.setMeta('current_user', name);
      this.onDone(name);
    } catch (error) {
      this.error = '登录失败：本机存储不可用';
      this.busy = false;
    }
  }

  build() {
    Column() {
      Blank()

      Column({ space: 6 }) {
        Text('词屿')
          .fontSize(34)
          .fontColor(Palette.lime)
          .fontWeight(FontWeight.Medium)
        Text('· WORD ISLE ·')
          .fontSize(10)
          .fontColor(Palette.faint)
          .letterSpacing(2)
        Text('把每一道题，留在岛上。')
          .fontSize(12)
          .fontColor(Palette.muted)
          .margin({ top: 6 })
      }
      .opacity(this.entry)
      .translate({ y: 18 * (1 - this.entry) })

      Column({ space: 12 }) {
        Row({ space: 0 }) {
          Text('登录')
            .fontSize(13)
            .fontColor(this.mode === 'login' ? '#14240F' : Palette.soft)
            .padding({ left: 18, right: 18, top: 7, bottom: 7 })
            .borderRadius(10)
            .backgroundColor(this.mode === 'login' ? Palette.lime : 'rgba(0,0,0,0)')
            .onClick(() => {
              this.switchMode('login');
            })
          Text('注册')
            .fontSize(13)
            .fontColor(this.mode === 'register' ? '#14240F' : Palette.soft)
            .padding({ left: 18, right: 18, top: 7, bottom: 7 })
            .borderRadius(10)
            .backgroundColor(this.mode === 'register' ? Palette.lime : 'rgba(0,0,0,0)')
            .onClick(() => {
              this.switchMode('register');
            })
        }
        .padding(4)
        .borderRadius(13)
        .backgroundColor('rgba(255,255,255,0.05)')

        LoginField({
          hint: '账号',
          value: this.username,
          onInput: (value: string) => {
            this.username = value;
          }
        })

        LoginField({
          hint: '密码',
          isPassword: true,
          value: this.password,
          onInput: (value: string) => {
            this.password = value;
          }
        })

        if (this.mode === 'register') {
          LoginField({
            hint: '再输一次密码',
            isPassword: true,
            value: this.confirm,
            onInput: (value: string) => {
              this.confirm = value;
            }
          })
        }

        if (this.error.length > 0) {
          Text(this.error)
            .fontSize(11)
            .fontColor(Palette.danger)
            .width('100%')
        }

        LightButton({
          label: this.busy ? '处理中…' : (this.mode === 'register' ? '创建账号并开始' : '进入词屿'),
          variant: 'primary',
          expand: true,
          fontSize: 15,
          onTap: () => {
            this.submit();
          }
        })

        if (this.suggestions.length > 0 && this.mode === 'login') {
          Row({ space: 6 }) {
            Text('最近')
              .fontSize(10)
              .fontColor(Palette.faint)
            ForEach(this.suggestions, (name: string) => {
              Text(name)
                .fontSize(11)
                .fontColor(Palette.soft)
                .padding({ left: 9, right: 9, top: 4, bottom: 4 })
                .borderRadius(8)
                .backgroundColor('rgba(255,255,255,0.05)')
                .onClick(() => {
                  this.username = name;
                })
            }, (name: string) => name)
            Blank()
          }
          .width('100%')
        }

        Text('账号与学习记录只保存在本机，不上传任何服务器')
          .fontSize(10)
          .fontColor(Palette.faint)
          .margin({ top: 2 })
      }
      .width('100%')
      .padding(20)
      .borderRadius(Metrics.radiusCard)
      .backgroundColor(Palette.panel)
      .border({ width: 1, color: Palette.panelLine })
      .margin({ top: 26 })
      .opacity(this.entry)
      .translate({ y: 26 * (1 - this.entry) })

      Blank()
      Blank()
    }
    .width('100%')
    .height('100%')
    .padding({ left: Metrics.padPage + 8, right: Metrics.padPage + 8 })
  }
}
