import { image } from '@kit.ImageKit';
import { common } from '@kit.AbilityKit';

/**
 * 直接从 rawfile 读图并解码成 PixelMap。
 *
 * 为什么不用 `Image($rawfile(path))`：
 * `$rawfile` 在编译期就被折叠成一个资源描述（id 恒为 -1，真实路径塞在 params 里），
 * 运行时 ArkUI 的图像缓存按这个 id 命中 —— 于是不管 path 怎么变，
 * 拿到的永远是第一次解码的那张图。表现就是「题号变了、图不变」。
 *
 * 这里把字节读出来自己解码，PixelMap 是新对象，状态一变必然重绘。
 * 组件按 path 销毁重建，旧的 PixelMap 在 aboutToDisappear 里释放。
 */
@Component
export struct RawImage {
  @Prop @Watch('onPathChange') path: string = '';
  @Prop maxHeight: number = 320;
  @State private pixel: image.PixelMap | undefined = undefined;
  @State private failed: boolean = false;

  aboutToAppear(): void {
    this.load(this.path);
  }

  aboutToDisappear(): void {
    this.releasePixel();
  }

  onPathChange(): void {
    this.load(this.path);
  }

  private releasePixel(): void {
    const old = this.pixel;
    this.pixel = undefined;
    if (old !== undefined) {
      try {
        old.release();
      } catch (error) {
        console.warn('[rawimage] release 失败');
      }
    }
  }

  private load(path: string): void {
    this.releasePixel();
    this.failed = false;
    if (path.length === 0) {
      return;
    }
    try {
      const context = getContext(this) as common.UIAbilityContext;
      const bytes: Uint8Array = context.resourceManager.getRawFileContentSync(path);
      // 复制成独立缓冲，避免带 offset 的视图传给解码器
      const copy = new Uint8Array(bytes);
      const source = image.createImageSource(copy.buffer);
      source.createPixelMap().then((pixel: image.PixelMap) => {
        this.pixel = pixel;
        this.failed = false;
        source.release();
      }).catch((error: Error) => {
        console.warn(`[rawimage] 解码失败 ${path}: ${error.message}`);
        this.failed = true;
        source.release();
      });
    } catch (error) {
      console.warn(`[rawimage] 读取失败 ${path}`);
      this.failed = true;
    }
  }

  build() {
    if (this.pixel !== undefined) {
      Image(this.pixel)
        .width('100%')
        .constraintSize({ maxHeight: this.maxHeight })
        .objectFit(ImageFit.Contain)
        .borderRadius(12)
        .backgroundColor('rgba(255,255,255,0.04)')
    } else if (this.failed) {
      Column() {
        Text('图片加载失败')
          .fontSize(11)
          .fontColor('#8DA39B')
      }
      .width('100%')
      .height(90)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor('rgba(255,255,255,0.04)')
    } else {
      Column() {
        LoadingProgress()
          .width(24)
          .height(24)
          .color('#D7FF7A')
      }
      .width('100%')
      .height(120)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor('rgba(255,255,255,0.04)')
    }
  }
}
