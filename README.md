# 词屿 · HarmonyOS 原生版（ArkTS / ArkUI）

> 考研英语背词 + 408 真题刷题，**纯 HarmonyOS 原生应用**：零 WebView，全部界面由 ArkUI 声明式组件与 Canvas 绘制，交互、动画、光效、语音、存储、权限全部走鸿蒙官方 Kit。

- 语言 / 框架：ArkTS + ArkUI（Stage 模型）
- 目标平台：HarmonyOS（`runtimeOS: HarmonyOS`），双产线：`API 26 / HarmonyOS 7.0.0` 与 `compat: API 20 / HarmonyOS 6.0.0`
- 设备形态：`phone` / `tablet` / `2in1`
- 构建工具：DevEco Studio 26（hvigor）

---

## ⚠️ 仅供练习

**本项目仅供个人学习、练习与 HarmonyOS 开发技术交流使用。**

- 不提供任何商业化服务，**禁止用于商业培训、售卖、代刷、付费题库分发**等用途；
- 词库释义与 408 真题扫描图片均整理自公开资料，**版权归原权利人所有**；本项目仅做学习工具的技术实现，不主张对题面与图片的任何权利；
- 如权利人认为内容不当，请提 Issue 联系，会立即移除相关数据；
- 应用内所有学习记录只保存在本机，无服务端、无账号上传、无任何联网请求。

**下载、克隆或运行本项目即视为你已阅读并同意以上说明；请勿将本项目或其数据用于任何考试作弊或商业牟利行为。**

---

## 截图

| 登录 / 注册（本机账号） | 学习台（拼写 + 九段复习） |
|---|---|
| ![登录](docs/screenshots/login.png) | ![学习](docs/screenshots/study.png) |

| 考研 · 真题（408 扫描卷） | 设置（鸿蒙特性开关） |
|---|---|
| ![真题](docs/screenshots/exam.png) | ![设置](docs/screenshots/settings.png) |

---

## 鸿蒙独有 / 原生特性

这些能力不是"把网页包一层"能拿到的，全部依赖 HarmonyOS 的系统 Kit 与设备能力：

| 能力 | 鸿蒙 Kit / API | 在应用里的落点 | 不可用时的降级 |
|---|---|---|---|
| **智感握姿** | `@kit.MultimodalAwarenessKit` `motion.on('holdingHandChanged')` + `ohos.permission.DETECT_GESTURE` | 系统完成传感器融合，应用只拿左右手枚举；底部悬浮导航条自动靠左 / 靠右 / 居中，单手可够 | 设备或模拟器不支持（错误码 801）时保持居中，功能不受影响 |
| **系统语音合成** | `@kit.CoreSpeechKit` `textToSpeech.createEngine`（离线 `online: 0`） | 背词发音，语速 0.5–2.0，引擎按需懒加载 | 语言降级链 `en-US → en-GB → zh-CN`（中文引擎可读英文单词）；全部失败则静默禁用发音 |
| **本机关系型数据库** | `@kit.ArkData` `relationalStore`（RdbStore） | 五张表 `progress` / `attempts` / `exam_record` / `exam_wrong` / `kv`，账号库独立；写操作串行化到 Promise 链，作答 O(1) 落一行 | — |
| **密码学（本机账号）** | `@kit.CryptoArchitectureKit` `cryptoFramework` | 16 字节随机盐 + SHA-256（盐‖密码），定长比较；账号完全留在本机，不上传服务器 | 取不到随机源时退化为时间戳加盐 |
| **系统文件选择器备份** | `@kit.CoreFileKit` `picker.DocumentViewPicker` + `fileIo` | 导出 / 导入 JSON 备份（换机、重装不丢进度），**不申请任何存储权限** | 用户取消则返回"已取消" |
| **触感反馈** | `@kit.SensorServiceKit` `vibrator.startVibration` + `ohos.permission.VIBRATE` | 点按 12ms、答对 18ms、答错 34ms 的短脉冲反馈 | 无马达设备静默忽略 |
| **图像解码** | `@kit.ImageKit` `image.createImageSource` + `createPixelMap` | 直接从 rawfile 读字节解码真题 / 解析图，规避 `$rawfile` 资源 id 缓存导致"题号变了图不变"；PixelMap 用完即 `release()` | 解码失败显示占位 |
| **沉浸式窗口与安全区** | `@kit.ArkUI` `window.getLastWindow` / `setWindowLayoutFullScreen(true)` / `getWindowAvoidArea(TYPE_SYSTEM)` | 全屏沉浸布局，同时手动避让状态栏，页头不被压住 | 读取失败时 `topInset = 0` |
| **学习模式常亮** | `window.setWindowKeepScreenOn` | 进入学习台自动保持屏幕常亮，切走即恢复 | 失败仅打日志 |
| **光随指动（沉浸光感）** | ArkUI `TouchEvent` + `hitTestBehavior(HitTestMode.Transparent)` | 全屏透明光膜跟随触点移动，形成柔光拖尾；**命中测试透明**，光膜收触摸的同时下方按钮照样可点 | 节能模式 / 设置关闭时停用 |
| **原生动效与绘制** | `animateTo` + `curves.springMotion`、`Canvas`、`radialGradient` | 导航滑块弹簧位移、卡片翻转、按钮描光、背景三团漂移柔光 + 24 粒尘埃；柔光用径向渐变圆而非整屏高斯模糊，适配 Mali-G610 等移动 GPU | 节能模式关闭粒子与光效 |
| **最小权限模型** | `module.json5` `requestPermissions` | 只申请 `DETECT_GESTURE`（system_grant / normal，免 ACL，装机即授予）与 `VIBRATE`；无网络、无存储、无定位 | — |
| **双 SDK 兼容产线** | `build-profile.json5` `products` | `default`（API 26 / HarmonyOS 7.0.0）+ `compat`（API 20 / HarmonyOS 6.0.0），同一份源码 | 低版本设备用 `compat` 构建 |

> 核心理念：**所有鸿蒙专属能力都必须可降级**。握姿、TTS、振动、常亮、解码在模拟器或低端设备上随时可能不可用，代码里统一 `try / catch` + 能力判断，任一能力缺失都不影响背词与刷题主流程。

---

## 功能

### 学习台
- 看着词形拼写，连续拼对 5 次点亮新词；点亮后进入九段艾宾浩斯复习（5m → 30m → 12h → 1d → 2d → 4d → 7d → 15d → 30d）
- 复习卡先藏词形、只给释义回忆；提示逐字母揭示；跳过 / 标记认识 / 发音 / 对答案
- 今日目标环、正确率、连续天数、待复习计数；复习连错 2 次回炉
- **到点复习不打断当前词**：未作答的卡原样保留，复习只排队提示

### 词库
- 8510 词检索（词形 + 释义），状态筛选（全部 / 未学 / 已学 / 待复习），`LazyForEach` 增量渲染
- 词详情面板：记忆阶段、下次复习倒计时、发音、标记认识

### 记忆曲线
- 九段分布柱图（可点选高亮）、七日正确率折线（Canvas 原生绘制）、四项合计指标与解读

### 考研 · 真题
- 408 真题 680 道（2009–2025），年份 / 科目 / 题型筛选
- 题干扫描图 + A–D 选项 + 即时判分 + 解析图，大图查看
- 错题本：答错自动入、答对自动出；支持导入自定义题库（1–5000 道，单选 / 多选）
- **浏览位置持久化**：按 `qid` 存库，退出重进仍停在原题，筛选变化下标漂移也能定位

### 设置
- 词库级别、难度档、每日目标、发音开关与语速、学习模式（常亮屏）、触感反馈、节能模式、备份导出 / 导入、清空数据

### 本机账号
- 注册 / 登录只在本机校验（随机盐 + SHA-256），按账号隔离学习数据；不联网、不上传

---

## 工程结构

```
.
├── AppScope/                      应用级配置与图标
├── entry/
│   └── src/main/
│       ├── ets/
│       │   ├── model/
│       │   │   ├── Types.ets           领域类型（WordItem / ExamQuestion / Progress / Settings …）
│       │   │   ├── WordBank.ets        8510 词载入、级别与难度档索引、检索
│       │   │   ├── ExamBank.ets        680 道真题索引、年份分组、错题拾取、导入题库
│       │   │   ├── Scheduler.ets       九段艾宾浩斯调度器（取卡、作答、统计、直方图）
│       │   │   └── Store.ets           RdbStore 持久化 + 本机账号库
│       │   ├── service/
│       │   │   ├── Tts.ets             CoreSpeechKit 语音合成（语言降级链）
│       │   │   ├── Backup.ets          系统文件选择器导出 / 导入 JSON
│       │   │   └── Auth.ets            随机盐 + SHA-256 本机账号
│       │   ├── util/
│       │   │   ├── GripAwareness.ets   智感握姿订阅与降级
│       │   │   └── Haptics.ets         触感反馈
│       │   ├── component/
│       │   │   ├── AmbientBackground.ets  渐变底 + 漂移柔光 + Canvas 粒子
│       │   │   ├── ImmersiveLight.ets     光随指动（全屏光膜，命中测试透明）
│       │   │   ├── LightButton.ets        按下描光 + 光晕按钮
│       │   │   ├── RawImage.ets           rawfile → PixelMap 解码
│       │   │   └── SettingRow.ets         设置项组件
│       │   ├── theme/Theme.ets         设计令牌（颜色 / 圆角 / 时长 / 光感参数）
│       │   ├── view/                   五个主视图 + 登录：Study / Library / Memory / Exam / Settings / Login
│       │   ├── entryability/           EntryAbility
│       │   └── pages/Index.ets         五页 Tab + 悬浮导航 + 启动引导 + 窗口设置
│       ├── resources/
│       │   ├── base/…                  颜色、字符串、图标、启动图
│       │   └── rawfile/
│       │       ├── words.json          8510 词词库（约 2.9MB）
│       │       └── exam/               408 真题索引 + 题干 / 解析扫描图（约 85MB，1600+ 张）
│       └── module.json5                模块与权限声明
├── build-profile.json5                双 product（default API 26 / compat API 20），**不含任何签名配置**
├── oh-package.json5                   依赖（仅测试用 hypium / hamock，运行时零三方依赖）
└── docs/screenshots/                  README 截图
```

---

## 运行与构建

1. 用 DevEco Studio（支持 API 26 的版本）打开本目录。
2. 首次打开等待 hvigor 同步完成。
3. **签名**：本仓库不包含任何证书与密钥。请用自己的华为账号在 `File → Project Structure → Signing Configs` 勾选 *Automatically generate signature*，IDE 会在本地生成 `.p12 / .cer / .p7b` 并写入你本机的 `build-profile.json5`（这些文件已被 `.gitignore` 忽略，**请勿提交**）。
4. 选择 product 后直接 Run：
   - `default`：HarmonyOS 7.0.0（API 26）设备或对应模拟器
   - `compat`：HarmonyOS 6.0.0（API 20）及以上设备 / 模拟器
5. 命令行构建（可选，路径按本机 SDK 调整）：

```bash
hvigorw assembleHap --mode module -p product=default --no-daemon
```

产物位于 `entry/build/default/outputs/default/`。

> 说明：本应用没有联网代码、没有三方运行时依赖，装好即可离线使用。

---

## 数据说明

| 数据 | 位置 | 规模 | 说明 |
|---|---|---|---|
| 词库 | `entry/src/main/resources/rawfile/words.json` | 8510 词，约 2.9MB | 词形 / 音标 / 释义 / 词性 / 频率档 |
| 408 真题 | `entry/src/main/resources/rawfile/exam/` | 680 道，2009–2025，约 85MB | `index.json` + 题干扫描图 + 解析扫描图 |

**再次声明：以上数据仅用于个人学习练习，版权归原权利人所有，请勿商用或二次分发。**

---

## 设计与实现笔记

- **持久化**：作答走"写一行"而不是重算全表；冷启动把 progress 全量读回内存（8510 行），之后全靠内存，避免每次请求全表聚合。
- **出词效率**：难度档在建库时预计算，新词用池内游标推进，到期队列带短时缓存。
- **不打断**：`Scheduler.nextCard(force)`，`force=false` 时手上有未作答卡就直接返回它。
- **光效**：背景柔光用径向渐变圆，省掉整屏高斯模糊；粒子 30fps 上限，节能模式整体停掉。
- **字体与适配**：字体用 `fp` 跟随系统字号，横向行用 `layoutWeight` / 百分比，无写死像素宽度。

---

## 许可

本项目**仅限学习与个人练习使用，禁止商用**，详见 [LICENSE](LICENSE)。再次提醒：题库与扫描图片版权归原权利人，本项目不为其主张任何权利。
