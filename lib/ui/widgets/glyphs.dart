import 'dart:math' as math;

import 'package:flutter/widgets.dart' show Offset;
import 'package:prism_ui/icons/icons.dart';

/// 应用自己的图标：全部改用 prism_ui 原生的 24 栅格中心线几何基元
///（[GlyphBox] / [GlyphCircle] / [GlyphArc] / [GlyphLink] / [GlyphPolyline] / 中心线 [GlyphPath]），
/// 与 `prism_ui` 内置的 `Glyphs.search`、`Glyphs.chevronForward` 保持完全一致的 1.8px 线条重量与填充过渡。
abstract final class HoboGlyphs {
  static const home = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 10.5, 1.2),
      GlyphVertex(12, 4, 1.5),
      GlyphVertex(20, 10.5, 1.2),
      GlyphVertex(20, 19.5, 2.2),
      GlyphVertex(4, 19.5, 2.2),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(9.5, 19.5),
      GlyphVertex(9.5, 14, 1.2),
      GlyphVertex(14.5, 14, 1.2),
      GlyphVertex(14.5, 19.5),
    ], role: GlyphRole.detail),
  ]);

  static const explore = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPolyline([
      GlyphVertex(15.6, 8.4, 0.5),
      GlyphVertex(13.6, 13.6, 0.5),
      GlyphVertex(8.4, 15.6, 0.5),
      GlyphVertex(10.4, 10.4, 0.5),
    ], closed: true, role: GlyphRole.detail),
  ]);

  static const messages = Glyph([
    GlyphPath(
      'M4 7.2C4 5.4 5.4 4 7.2 4H16.8C18.6 4 20 5.4 20 7.2V14.3C20 16.1 18.6 17.5 16.8 17.5H9.4L5.2 20.5C4.6 20.9 4 20.5 4 19.8Z',
    ),
    GlyphPolyline([
      GlyphVertex(8.2, 9.2),
      GlyphVertex(15.8, 9.2),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8.2, 12.8),
      GlyphVertex(13.2, 12.8),
    ], role: GlyphRole.detail),
  ]);

  static const person = Glyph([
    GlyphCircle(12, 8.2, 3.6),
    GlyphPath(
      'M5 19.5C5.4 15.9 8.3 14.2 12 14.2C15.7 14.2 18.6 15.9 19 19.5Z',
    ),
  ]);

  static const add = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 5),
      GlyphVertex(12, 19),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5, 12),
      GlyphVertex(19, 12),
    ], role: GlyphRole.line),
  ]);

  static const like = Glyph([
    GlyphPath(
      'M12 19.8C12 19.8 4.2 15.1 4.2 9.4C4.2 6.6 6.3 4.6 8.8 4.6C10.4 4.6 11.4 5.4 12 6.5C12.6 5.4 13.6 4.6 15.2 4.6C17.7 4.6 19.8 6.6 19.8 9.4C19.8 15.1 12 19.8 12 19.8Z',
    ),
  ]);

  static const likeOutline = Glyph([
    GlyphPath(
      'M12 19.8C12 19.8 4.2 15.1 4.2 9.4C4.2 6.6 6.3 4.6 8.8 4.6C10.4 4.6 11.4 5.4 12 6.5C12.6 5.4 13.6 4.6 15.2 4.6C17.7 4.6 19.8 6.6 19.8 9.4C19.8 15.1 12 19.8 12 19.8Z',
      role: GlyphRole.line,
    ),
  ]);

  static const comment = Glyph([
    GlyphPath(
      'M4.5 7.5C4.5 5.6 6 4.2 7.8 4.2H16.2C18 4.2 19.5 5.6 19.5 7.5V14.2C19.5 16 18 17.4 16.2 17.4H10L5.6 20.3C5 20.7 4.5 20.3 4.5 19.6Z',
    ),
  ]);

  static const repost = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 11),
      GlyphVertex(4.5, 8.2, 2.2),
      GlyphVertex(18.5, 8.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.2, 5),
      GlyphVertex(18.5, 8.2, 0.3),
      GlyphVertex(15.2, 11.4),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.5, 13),
      GlyphVertex(19.5, 15.8, 2.2),
      GlyphVertex(5.5, 15.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(8.8, 12.6),
      GlyphVertex(5.5, 15.8, 0.3),
      GlyphVertex(8.8, 19),
    ], role: GlyphRole.line),
  ]);

  static const bookmark = Glyph([
    GlyphPolyline([
      GlyphVertex(6.5, 4.2, 1.8),
      GlyphVertex(17.5, 4.2, 1.8),
      GlyphVertex(17.5, 19.8, 0.6),
      GlyphVertex(12, 15.8, 0.8),
      GlyphVertex(6.5, 19.8, 0.6),
    ], closed: true),
  ]);

  static const bookmarkOutline = Glyph([
    GlyphPolyline([
      GlyphVertex(6.5, 4.2, 1.8),
      GlyphVertex(17.5, 4.2, 1.8),
      GlyphVertex(17.5, 19.8, 0.6),
      GlyphVertex(12, 15.8, 0.8),
      GlyphVertex(6.5, 19.8, 0.6),
    ], closed: true, role: GlyphRole.line),
  ]);

  static const more = Glyph([
    GlyphCircle(5.5, 12, 1.65, role: GlyphRole.line, solid: true),
    GlyphCircle(12, 12, 1.65, role: GlyphRole.line, solid: true),
    GlyphCircle(18.5, 12, 1.65, role: GlyphRole.line, solid: true),
  ]);

  static const play = Glyph([
    GlyphPolyline([
      GlyphVertex(7.5, 5.2, 1.4),
      GlyphVertex(19, 12, 1.4),
      GlyphVertex(7.5, 18.8, 1.4),
    ], closed: true),
  ]);

  static const pause = Glyph([
    GlyphBox(6, 5, 10, 19, 1.5),
    GlyphBox(14, 5, 18, 19, 1.5),
  ]);

  static const image = Glyph([
    GlyphBox(3.5, 4.5, 20.5, 19.5, 3),
    GlyphCircle(8.5, 9.2, 1.4, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(4.5, 17.5),
      GlyphVertex(9.8, 12.5, 1),
      GlyphVertex(13.2, 15.6, 0.8),
      GlyphVertex(16.2, 12.2, 1),
      GlyphVertex(19.8, 16.8),
    ], role: GlyphRole.detail),
  ]);

  static const tune = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 7),
      GlyphVertex(8.2, 7),
    ], role: GlyphRole.line),
    GlyphCircle(10.5, 7, 2.2, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.8, 7),
      GlyphVertex(20, 7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4, 17),
      GlyphVertex(11.2, 17),
    ], role: GlyphRole.line),
    GlyphCircle(13.5, 17, 2.2, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.8, 17),
      GlyphVertex(20, 17),
    ], role: GlyphRole.line),
  ]);

  static const wrench = Glyph([
    GlyphPath(
      'M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l2.8-2.8a5.5 5.5 0 0 1-7.4 7.4l-6.4 6.4a2 2 0 1 1-2.8-2.8l6.4-6.4a5.5 5.5 0 0 1 7.4-7.4l-3 2.6Z',
      role: GlyphRole.line,
    ),
  ]);

  static const edit = Glyph([
    GlyphPath(
      'M16.2 4.6L19.4 7.8L9.2 18L5 19L6 14.8Z',
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(13.8, 7),
      GlyphVertex(17, 10.2),
    ], role: GlyphRole.line),
  ]);

  static const delete = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 6.8),
      GlyphVertex(19.5, 6.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.2, 6.8),
      GlyphVertex(9.2, 4.5, 0.8),
      GlyphVertex(14.8, 4.5, 0.8),
      GlyphVertex(14.8, 6.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(6.5, 6.8),
      GlyphVertex(7.3, 19.5, 1.8),
      GlyphVertex(16.7, 19.5, 1.8),
      GlyphVertex(17.5, 6.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(10.2, 10.5),
      GlyphVertex(10.2, 16),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(13.8, 10.5),
      GlyphVertex(13.8, 16),
    ], role: GlyphRole.line),
  ]);

  static const location = Glyph([
    GlyphPath(
      'M12 20.5C12 20.5 18.5 14.6 18.5 9.8C18.5 6.2 15.6 3.5 12 3.5C8.4 3.5 5.5 6.2 5.5 9.8C5.5 14.6 12 20.5 12 20.5Z',
    ),
    GlyphCircle(12, 9.8, 2.4, role: GlyphRole.detail),
  ]);

  static const clock = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPolyline([
      GlyphVertex(12, 7.2),
      GlyphVertex(12, 12, 0.4),
      GlyphVertex(15.4, 14),
    ], role: GlyphRole.detail),
  ]);

  static const logout = Glyph([
    GlyphPolyline([
      GlyphVertex(10.5, 4.5),
      GlyphVertex(5, 4.5, 2),
      GlyphVertex(5, 19.5, 2),
      GlyphVertex(10.5, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(10, 12),
      GlyphVertex(19.2, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.5, 8.2),
      GlyphVertex(19.2, 12, 0.3),
      GlyphVertex(15.5, 15.8),
    ], role: GlyphRole.line),
  ]);

  /// 侧边栏入口：三横线。
  static const menu = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 7),
      GlyphVertex(19.5, 7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 12),
      GlyphVertex(19.5, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 17),
      GlyphVertex(19.5, 17),
    ], role: GlyphRole.line),
  ]);

  /// 刷新：单线几何圆弧 + 右上 L 形箭头（[GlyphRole.line]），
  /// 18px 下与 prism_ui 的 search / chevronForward 保持完全一致的清晰度。
  static const refresh = Glyph([
    GlyphArc(12, 12, 7.8, 0.32, 2 * math.pi - 0.92, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.6, 4.2),
      GlyphVertex(18.6, 8.1, 0.3),
      GlyphVertex(14.7, 8.1),
    ], role: GlyphRole.line),
  ]);

  static const send = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 11.2, 0.6),
      GlyphVertex(19.8, 4.5, 0.6),
      GlyphVertex(13.2, 20, 0.6),
      GlyphVertex(10.5, 13.5, 0.6),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(10.5, 13.5),
      GlyphVertex(19.2, 5.1),
    ], role: GlyphRole.detail),
  ]);

  static const vote = Glyph([
    GlyphBox(4, 4, 20, 20, 3.2),
    GlyphPolyline([
      GlyphVertex(8, 9),
      GlyphVertex(16, 9),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8, 12.5),
      GlyphVertex(13.5, 12.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(8, 16),
      GlyphVertex(11, 16),
    ], role: GlyphRole.detail),
  ]);

  static const trending = Glyph([
    GlyphPolyline([
      GlyphVertex(3.8, 16.8),
      GlyphVertex(9.4, 11.2, 0.6),
      GlyphVertex(13, 14.8, 0.6),
      GlyphVertex(19.8, 7.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15.2, 7.6),
      GlyphVertex(19.8, 7.6, 0.3),
      GlyphVertex(19.8, 12.2),
    ], role: GlyphRole.line),
  ]);

  static const topic = Glyph([
    GlyphPolyline([
      GlyphVertex(10, 4.5),
      GlyphVertex(8, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(16, 4.5),
      GlyphVertex(14, 19.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 9.2),
      GlyphVertex(19.5, 9.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 14.8),
      GlyphVertex(19.5, 14.8),
    ], role: GlyphRole.line),
  ]);

  static const tag = Glyph([
    GlyphPolyline([
      GlyphVertex(4.5, 5.5, 1.6),
      GlyphVertex(11.6, 5.5, 1.2),
      GlyphVertex(19.8, 13.7, 1.6),
      GlyphVertex(13.7, 19.8, 1.6),
      GlyphVertex(5.5, 11.6, 1.2),
    ], closed: true),
    GlyphCircle(9, 9.2, 1.25, role: GlyphRole.detail, solid: true),
  ]);

  static const people = Glyph([
    GlyphCircle(9.2, 8.2, 3.2),
    GlyphPath(
      'M3.5 19C3.9 15.8 6.3 14.3 9.2 14.3C12.1 14.3 14.5 15.8 14.9 19Z',
    ),
    GlyphArc(16, 8.4, 2.7, -math.pi * 0.5, math.pi, role: GlyphRole.line),
    GlyphPath(
      'M16.5 14.6C18.6 15.1 20.1 16.5 20.5 19',
      role: GlyphRole.line,
    ),
  ]);

  static const star = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 3.6, 0.8),
      GlyphVertex(14.6, 9, 0.5),
      GlyphVertex(20.4, 9.8, 0.8),
      GlyphVertex(16.2, 13.9, 0.5),
      GlyphVertex(17.2, 19.7, 0.8),
      GlyphVertex(12, 16.9, 0.5),
      GlyphVertex(6.8, 19.7, 0.8),
      GlyphVertex(7.8, 13.9, 0.5),
      GlyphVertex(3.6, 9.8, 0.8),
      GlyphVertex(9.4, 9, 0.5),
    ], closed: true),
  ]);

  static const info = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphCircle(12, 8.1, 1.05, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12, 11.2),
      GlyphVertex(12, 16.2),
    ], role: GlyphRole.detail),
  ]);

  static const download = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 4.5),
      GlyphVertex(12, 15.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(7.8, 11.2),
      GlyphVertex(12, 15.4, 0.3),
      GlyphVertex(16.2, 11.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.5, 16.5),
      GlyphVertex(4.5, 19.2, 1.4),
      GlyphVertex(19.5, 19.2, 1.4),
      GlyphVertex(19.5, 16.5),
    ], role: GlyphRole.line),
  ]);

  static const moon = Glyph([
    GlyphPath(
      'M19.6 14.6A7.8 7.8 0 0 1 9.4 4.4A8.2 8.2 0 1 0 19.6 14.6Z',
    ),
  ]);

  static const textSize = Glyph([
    GlyphPolyline([
      GlyphVertex(8.5, 5.5),
      GlyphVertex(19.5, 5.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(14, 5.5),
      GlyphVertex(14, 18.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4, 11.2),
      GlyphVertex(10.2, 11.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(7.1, 11.2),
      GlyphVertex(7.1, 18.8),
    ], role: GlyphRole.line),
  ]);

  static const palette = Glyph([
    GlyphPath(
      'M12 3.6C7.4 3.6 3.6 7.4 3.6 12C3.6 16.6 7.4 20.4 12 20.4C13.2 20.4 14 19.5 14 18.5C14 18 13.8 17.5 13.5 17.1C13.2 16.7 13.5 16 14.2 16H16.2C18.6 16 20.4 14.2 20.4 11.8C20.4 7.2 16.6 3.6 12 3.6Z',
    ),
    GlyphCircle(7.8, 10.6, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(10.6, 7.6, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(14.6, 7.8, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(16.8, 11.2, 1.1, role: GlyphRole.detail, solid: true),
  ]);

  static const share = Glyph([
    GlyphCircle(17.5, 6.2, 2.3, role: GlyphRole.line),
    GlyphCircle(6.5, 12, 2.3, role: GlyphRole.line),
    GlyphCircle(17.5, 17.8, 2.3, role: GlyphRole.line),
    GlyphLink(Offset(6.5, 12), Offset(17.5, 6.2), 2.3),
    GlyphLink(Offset(6.5, 12), Offset(17.5, 17.8), 2.3),
  ]);

  static const link = Glyph([
    GlyphPath(
      'M10 15.8H7.8C5.6 15.8 3.8 14.1 3.8 12C3.8 9.9 5.6 8.2 7.8 8.2H10',
      role: GlyphRole.line,
    ),
    GlyphPath(
      'M14 8.2H16.2C18.4 8.2 20.2 9.9 20.2 12C20.2 14.1 18.4 15.8 16.2 15.8H14',
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(8.5, 12),
      GlyphVertex(15.5, 12),
    ], role: GlyphRole.line),
  ]);

  /// 「到外部去」：内置网页的工具栏用它表示「用浏览器打开」。
  static const openExternal = Glyph([
    GlyphPolyline([
      GlyphVertex(11, 5.5),
      GlyphVertex(5.2, 5.5, 2),
      GlyphVertex(5.2, 18.8, 2),
      GlyphVertex(18.5, 18.8, 2),
      GlyphVertex(18.5, 13),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(14.5, 4.8),
      GlyphVertex(19.2, 4.8, 0.3),
      GlyphVertex(19.2, 9.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(11.5, 12.5),
      GlyphVertex(19, 5),
    ], role: GlyphRole.line),
  ]);

  static const camera = Glyph([
    GlyphPolyline([
      GlyphVertex(3.8, 8.2, 2.2),
      GlyphVertex(7.6, 8.2, 0.8),
      GlyphVertex(9.1, 5.4, 1),
      GlyphVertex(14.9, 5.4, 1),
      GlyphVertex(16.4, 8.2, 0.8),
      GlyphVertex(20.2, 8.2, 2.2),
      GlyphVertex(20.2, 18.8, 2.4),
      GlyphVertex(3.8, 18.8, 2.4),
    ], closed: true),
    GlyphCircle(12, 13.4, 3.1, role: GlyphRole.detail),
  ]);

  static const check = Glyph([
    GlyphPolyline([
      GlyphVertex(4.8, 12.5),
      GlyphVertex(9.6, 17.3, 0.4),
      GlyphVertex(19.4, 6.7),
    ], role: GlyphRole.line),
  ]);

  static const top = Glyph([
    GlyphPolyline([
      GlyphVertex(5, 5.2),
      GlyphVertex(19, 5.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 19.2),
      GlyphVertex(12, 9.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(7.6, 13.4),
      GlyphVertex(12, 9, 0.3),
      GlyphVertex(16.4, 13.4),
    ], role: GlyphRole.line),
  ]);

  static const list = Glyph([
    GlyphCircle(5.2, 7, 1.15, role: GlyphRole.line, solid: true),
    GlyphCircle(5.2, 12, 1.15, role: GlyphRole.line, solid: true),
    GlyphCircle(5.2, 17, 1.15, role: GlyphRole.line, solid: true),
    GlyphPolyline([
      GlyphVertex(9.2, 7),
      GlyphVertex(19.5, 7),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.2, 12),
      GlyphVertex(19.5, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9.2, 17),
      GlyphVertex(19.5, 17),
    ], role: GlyphRole.line),
  ]);

  static const grid = Glyph([
    GlyphBox(4.2, 4.2, 10.6, 10.6, 2),
    GlyphBox(13.4, 4.2, 19.8, 10.6, 2),
    GlyphBox(4.2, 13.4, 10.6, 19.8, 2),
    GlyphBox(13.4, 13.4, 19.8, 19.8, 2),
  ]);

  /// 设置里的「平板模式」：横屏圆角框 + 左侧分栏线。
  static const tablet = Glyph([
    GlyphBox(3, 5, 21, 19, 2.8),
    GlyphPolyline([
      GlyphVertex(8.8, 5.5),
      GlyphVertex(8.8, 18.5),
    ], role: GlyphRole.detail),
  ]);

  /// 超话：微博官方双环螺旋钻石轮廓。
  static const superTopic = Glyph([
    GlyphPath(
      'M12 15.1L6.7 9.8L8.3 7.5L15.7 7.5L17.3 9.8L9.8 17.3L2.5 9.8L6.4 4.3L17.6 4.3L21.5 9.8L12 19.7',
      role: GlyphRole.line,
    ),
  ]);

  /// 实况图：外圈点环 + 同心圆环 + 实心中心点。
  static const livePhoto = Glyph([
    GlyphCircle(12, 12, 2.3, solid: true),
    GlyphCircle(12, 12, 5.4, role: GlyphRole.line),
    GlyphCircle(12.0, 2.8, 0.95, solid: true),
    GlyphCircle(16.6, 4.03, 0.95, solid: true),
    GlyphCircle(19.97, 7.4, 0.95, solid: true),
    GlyphCircle(21.2, 12.0, 0.95, solid: true),
    GlyphCircle(19.97, 16.6, 0.95, solid: true),
    GlyphCircle(16.6, 19.97, 0.95, solid: true),
    GlyphCircle(12.0, 21.2, 0.95, solid: true),
    GlyphCircle(7.4, 19.97, 0.95, solid: true),
    GlyphCircle(4.03, 16.6, 0.95, solid: true),
    GlyphCircle(2.8, 12.0, 0.95, solid: true),
    GlyphCircle(4.03, 7.4, 0.95, solid: true),
    GlyphCircle(7.4, 4.03, 0.95, solid: true),
  ]);

  static const volumeOn = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 9.2, 1),
      GlyphVertex(8.2, 9.2, 0.4),
      GlyphVertex(13.2, 5.2, 0.8),
      GlyphVertex(13.2, 18.8, 0.8),
      GlyphVertex(8.2, 14.8, 0.4),
      GlyphVertex(4, 14.8, 1),
    ], closed: true),
    GlyphArc(13.5, 12, 3.6, -math.pi * 0.34, math.pi * 0.68, role: GlyphRole.line),
    GlyphArc(13.5, 12, 6.6, -math.pi * 0.36, math.pi * 0.72, role: GlyphRole.line),
  ]);

  static const volumeOff = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 9.2, 1),
      GlyphVertex(8.2, 9.2, 0.4),
      GlyphVertex(13.2, 5.2, 0.8),
      GlyphVertex(13.2, 18.8, 0.8),
      GlyphVertex(8.2, 14.8, 0.4),
      GlyphVertex(4, 14.8, 1),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(16.2, 9.5),
      GlyphVertex(20.6, 14.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(20.6, 9.5),
      GlyphVertex(16.2, 14.5),
    ], role: GlyphRole.line),
  ]);

  static const fastForward = Glyph([
    GlyphPolyline([
      GlyphVertex(3.8, 6.5, 1),
      GlyphVertex(11.6, 12, 1),
      GlyphVertex(3.8, 17.5, 1),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(12.4, 6.5, 1),
      GlyphVertex(20.2, 12, 1),
      GlyphVertex(12.4, 17.5, 1),
    ], closed: true),
  ]);

  static const fullscreen = Glyph([
    GlyphPolyline([
      GlyphVertex(4.8, 9),
      GlyphVertex(4.8, 4.8, 1.2),
      GlyphVertex(9, 4.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15, 4.8),
      GlyphVertex(19.2, 4.8, 1.2),
      GlyphVertex(19.2, 9),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.2, 15),
      GlyphVertex(19.2, 19.2, 1.2),
      GlyphVertex(15, 19.2),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9, 19.2),
      GlyphVertex(4.8, 19.2, 1.2),
      GlyphVertex(4.8, 15),
    ], role: GlyphRole.line),
  ]);

  static const fullscreenExit = Glyph([
    GlyphPolyline([
      GlyphVertex(9, 4.8),
      GlyphVertex(9, 9, 1.2),
      GlyphVertex(4.8, 9),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.2, 9),
      GlyphVertex(15, 9, 1.2),
      GlyphVertex(15, 4.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(15, 19.2),
      GlyphVertex(15, 15, 1.2),
      GlyphVertex(19.2, 15),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4.8, 15),
      GlyphVertex(9, 15, 1.2),
      GlyphVertex(9, 19.2),
    ], role: GlyphRole.line),
  ]);
}
