/**
 * 设计令牌。
 *
 * 视觉基线沿用网页版：深海绿底 + 柠檬绿强调 + 玻璃面板。
 * 但实现方式全部换成 ArkUI 原生能力 —— 渐变、模糊、Canvas、手势，
 * 全程没有 Web 容器，也没有任何 HTML/CSS 参与。
 */

export class Palette {
  static readonly ink: string = '#EEF6EF';
  static readonly soft: string = '#C4D5D0';
  static readonly muted: string = '#8DA39B';
  static readonly faint: string = '#5E736C';

  static readonly lime: string = '#D7FF7A';
  static readonly limeDeep: string = '#A8D94F';
  static readonly mint: string = '#7CE6C3';
  static readonly violet: string = '#B7A4FF';
  static readonly amber: string = '#FFC978';
  static readonly danger: string = '#FF9B93';

  static readonly line: string = 'rgba(213,240,225,0.14)';
  static readonly lineSoft: string = 'rgba(213,240,225,0.08)';

  static readonly bgTop: string = '#1B3C36';
  static readonly bgMid: string = '#0C211D';
  static readonly bgBottom: string = '#060F0D';

  static readonly panel: string = 'rgba(17,36,33,0.66)';
  static readonly panelSolid: string = '#12241F';
  static readonly panelSoft: string = 'rgba(255,255,255,0.05)';
  static readonly panelLine: string = 'rgba(204,236,215,0.16)';

  static readonly limeSoft: string = 'rgba(215,255,122,0.14)';
  static readonly limeLine: string = 'rgba(215,255,122,0.42)';
  static readonly dangerSoft: string = 'rgba(255,155,147,0.14)';
  static readonly violetSoft: string = 'rgba(183,164,255,0.14)';

  static readonly scrim: string = 'rgba(4,10,9,0.72)';
}

export class Metrics {
  static readonly radiusCard: number = 24;
  static readonly radiusPanel: number = 20;
  static readonly radiusChip: number = 12;
  static readonly radiusPill: number = 26;
  static readonly padPage: number = 20;
  static readonly gap: number = 12;
  static readonly navHeight: number = 74;
  static readonly headerHeight: number = 52;
}

export class Motion {
  static readonly snap: number = 110;
  static readonly fast: number = 180;
  static readonly normal: number = 260;
  static readonly slow: number = 420;
  static readonly drift: number = 18000;
}

/**
 * 沉浸光感：一处定义，全局复用。
 *
 * 这里给的是「光随指动」与「光线勾勒」两套参数的统一入口。
 * 当前用原生渐变 + 阴影实现；升级到 API 26 后，把 AmbientLight 里
 * 的实现替换成系统光感组件即可，调用方不用改。
 */
export class LightSpec {
  /** 跟随触点的柔光半径与透明度。 */
  static readonly touchRadius: number = 132;
  static readonly touchAlpha: number = 0.20;
  /** 按下时边缘描光。 */
  static readonly rimAlpha: number = 0.55;
  static readonly rimWidth: number = 1.2;
  /** 强调按钮的呼吸光晕。 */
  static readonly haloRadius: number = 22;
  static readonly haloAlpha: number = 0.42;
}
