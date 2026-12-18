import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';

/// 播放页底栏文字的统一样式：以左侧「第 N 集 / 详情 / 评论」为准。
///
/// 字号、字重、颜色和继承策略只在这里写一份，倍速、时间、清晰度、全屏系统状态
/// 等都复用，不再各自手写 12pt/14pt 或不同字重。
///
/// 显式 `inherit: false`：底栏里可点项外面是 `TextButton`（用自己的 Material
/// 样式替换了 `DefaultTextStyle`），只读项（清晰度 / 时间 / 全屏系统状态）是
/// 普通 `Text`（会继承主题 `bodyMedium` 的行高、字距、字体族）。不隔断继承的话，
/// 同一份样式在两种宿主里会解析出不同的行高/字距/字体族——点击与否不该改变
/// 字体样式，所以这里把样式钉成完整、自包含的一份。
TextStyle playerBarTextStyle(BuildContext context, {bool muted = false}) {
  return TextStyle(
    inherit: false,
    fontSize: 13,
    fontWeight: context.appWeight(FontWeight.w500),
    color: muted ? Colors.white70 : Colors.white,
  );
}

/// 播放器控制条上的纯文字选项（选集 / 详情 / 评论 / 相关 / 清晰度 / 倍速）。
///
/// 底栏除了播放/暂停，统一用「和第 N 集一样」的文案样式：13pt、w500、白色，
/// 不画 chip 底色/边框，也不再有倍速的白底高亮——选中态只靠数字本身表达。
/// 点击区仍按 40×40 收，和原来的图标按钮一致，窄屏不会点不准。
///
/// 播放页是黑底视频 + 白色控制条，故意不走 `colorScheme`，避免在深色视频上
/// 出现低对比的 M3 表面色。
class PlayerBarText extends StatelessWidget {
  const PlayerBarText({
    super.key,
    required this.label,
    this.onTap,
    this.tooltip,
    this.muted = false,
  });

  /// 文案（如 `第 3 集`、`详情`、`1.5x`）。
  final String label;

  /// null = 仅展示（如当前清晰度），不响应点击。
  final VoidCallback? onTap;

  /// 无障碍/长按提示，缺省用 [label]。
  final String? tooltip;

  /// 只读信息（清晰度）用略淡的白色，仍与可点项同一套字号。
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final message = tooltip ?? label;
    final style = playerBarTextStyle(context, muted: muted);
    final text = Text(
      label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );

    if (onTap == null) {
      // 只展示：和可点击项保持同样的最小点击区高度，底栏基线不会错位。
      return Tooltip(
        message: message,
        child: Semantics(
          label: message,
          child: Container(
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.center,
            child: text,
          ),
        ),
      );
    }

    return Tooltip(
      message: message,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size(40, 40),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: style,
        ),
        child: text,
      ),
    );
  }
}
