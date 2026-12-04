import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 底部弹层的统一遮罩色。
///
/// 比 M3 默认的 `black54` 轻一档：弹层本身已经是不透明底，遮罩再重会把
/// 下层页面压成一片黑，看不出「从哪弹出来的」。
const Color appSheetBarrierColor = Color(0x4D000000);

/// 所有底部弹层统一的屏高占比。
///
/// 0.6 屏高：露出 40% 的底层页面，弹层再高也不会顶到状态栏。想让全站弹层
/// 一起变高/变矮只改这一个值，不要再在调用点传比例——各写一套（0.7 / 0.72 /
/// 0.8）就是以前高度不统一的根源。
const double appSheetHeightFactor = 0.6;

/// 打开一个底部弹层（统一路由参数）。
///
/// 全应用只走这里：透明路由背景（底色和圆角由 [AppBottomSheet] 自己画，
/// 圆角外不会露出 Material 默认白底）+ [appSheetBarrierColor] +
/// 始终 `isScrollControlled`（高弹层可以超过半屏）。
Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool enableDrag = true,
  bool isDismissible = true,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: appSheetBarrierColor,
    enableDrag: enableDrag,
    isDismissible: isDismissible,
    builder: builder,
  );
}

/// 底部弹层的公共骨架：顶部圆角 + 标题区（主标题 / 副标题 / 右上角关闭）+
/// 内容插槽。
///
/// 标题区按「行内元素」排布，等价于 CSS 的 `flex-wrap: wrap`：
///  - 宽度够时主标题和副标题在同一行；
///  - 主标题太长时自己折行（撑满整行）；
///  - 副标题永不折行（`softWrap: false` + 省略号），一行放不下就整块落到
///    下一行、从左边对齐。
/// 实现用 [Wrap]：每个子项先按自身固有宽度参与排布，塞不下的子项自动换行。
///
/// 高度统一由 [appSheetHeightFactor]（0.6 屏高）决定，调用方不再传比例。
/// 内容区固定是标题区之外剩余的高度（`Expanded`），内容超出时由插槽里的
/// 滚动视图自己滚（`ListView` / `SingleChildScrollView`），不要指望弹层被
/// 内容撑高。
///
/// 底部不做安全区补偿：内容一直铺到屏幕底。确实需要给 Home 指示条留白的
/// （例如表单的底部按钮），由内容自己加内边距。
///
/// 内容插槽不自带左右内边距（标题区是 20），需要齐平时由调用方自己加。
class AppBottomSheet extends StatelessWidget {
  const AppBottomSheet({
    super.key,
    this.title,
    required this.child,
    this.subtitle,
    this.backgroundColor,
    this.foregroundColor,
    this.titleStyle,
    this.subtitleStyle,
    this.footer,
    this.showClose = true,
    this.closeTooltip = '关闭',
    this.showDivider = true,
  });

  /// 主标题。过长时允许折行；传 null 时整个标题区不渲染，只保留右上角的
  /// 浮动关闭按钮（给「详情」这类自带封面的弹层用）。
  final String? title;

  /// 副标题（可选）。单行展示，放不下换行到下一行左对齐，不折行。
  final String? subtitle;

  /// 内容插槽。
  final Widget child;

  /// 固定在弹层底部的操作区（比如取色弹层的「取消 / 确定」）。
  ///
  /// 放在内容滚动区之外：0.6 屏高时表单内容会滚，操作按钮始终可见。
  /// 底部同样不做安全区补偿，下内边距由 footer 自己给。
  final Widget? footer;

  /// 底色，默认 `colorScheme.surface`。阅读页按纸色传。
  final Color? backgroundColor;

  /// 前景色（标题/关闭按钮/分割线都从它派生），默认 `colorScheme.onSurface`。
  final Color? foregroundColor;

  final TextStyle? titleStyle;
  final TextStyle? subtitleStyle;

  /// 是否在右上角显示关闭按钮。
  final bool showClose;

  final String closeTooltip;

  /// 标题区下方是否画一条发丝分割线。
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final background = backgroundColor ?? theme.colorScheme.surface;
    final foreground = foregroundColor ?? theme.colorScheme.onSurface;
    final hasTitle = title != null && title!.trim().isNotEmpty;
    final effectiveTitleStyle =
        titleStyle ??
        theme.textTheme.titleMedium?.copyWith(
          fontSize: 16,
          fontWeight: context.appWeight(FontWeight.w700),
          height: 1.3,
          color: foreground,
        );
    final effectiveSubtitleStyle =
        subtitleStyle ??
        theme.textTheme.bodySmall?.copyWith(
          height: 1.3,
          color: foreground.withValues(alpha: 0.55),
        );

    // 用 Material 而不是带底色的 Container：弹层里放 ListTile 时，InkWell 需要
    // 最近的 Material 祖先来画底色/水波纹，纯 DecoratedBox 会触发框架断言
    // （"ListTile background color or ink splashes may be invisible"）。
    final sheet = Material(
      color: background,
      // 顶部圆角要不被内容盖住：详情弹层直接铺封面/渐变，必须裁到圆角里。
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppTheme.sheetRadius),
      ),
      // 弹层底色一直铺到屏幕底。底部不做安全区补偿（全站弹层统一贴底），
      // 需要给 Home 指示条留白的内容自己在底部加内边距。
      child: Column(
        mainAxisSize: MainAxisSize.max,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasTitle) ...[
            _TitleBar(
              title: title!,
              subtitle: subtitle,
              titleStyle: effectiveTitleStyle,
              subtitleStyle: effectiveSubtitleStyle,
              foreground: foreground,
              showClose: showClose,
              closeTooltip: closeTooltip,
            ),
            if (showDivider)
              Divider(
                height: 0.5,
                thickness: 0.5,
                color: foreground.withValues(alpha: 0.08),
              ),
            Expanded(child: child),
          ] else
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: child),
                  if (showClose)
                    Positioned(
                      top: 10,
                      right: 12,
                      child: _FloatingCloseButton(tooltip: closeTooltip),
                    ),
                ],
              ),
            ),
          if (footer != null) footer!,
        ],
      ),
    );

    return FractionallySizedBox(
      heightFactor: appSheetHeightFactor,
      child: sheet,
    );
  }
}

/// 无标题弹层右上角的关闭按钮：圆形半透明底，压在封面/图片上也看得清。
class _FloatingCloseButton extends StatelessWidget {
  const _FloatingCloseButton({required this.tooltip});

  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.32),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: () => Navigator.of(context).maybePop(),
        iconSize: 20,
        color: Colors.white,
        icon: const Icon(Icons.close_rounded),
      ),
    );
  }
}

/// 标题区：主标题 + 副标题（行内排布，可折行）+ 右上角关闭。
class _TitleBar extends StatelessWidget {
  const _TitleBar({
    required this.title,
    required this.subtitle,
    required this.titleStyle,
    required this.subtitleStyle,
    required this.foreground,
    required this.showClose,
    required this.closeTooltip,
  });

  final String title;
  final String? subtitle;
  final TextStyle? titleStyle;
  final TextStyle? subtitleStyle;
  final Color foreground;
  final bool showClose;
  final String closeTooltip;

  @override
  Widget build(BuildContext context) {
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    return Padding(
      // 右侧 8 是给 IconButton 自身的内边距让位，让关闭按钮的视觉边距也是 20。
      padding: EdgeInsets.fromLTRB(20, 16, showClose ? 8 : 20, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: titleStyle),
                if (hasSubtitle)
                  Text(
                    subtitle!,
                    // 副标题不折行：放不下就整体换到下一行左对齐。
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: subtitleStyle,
                  ),
              ],
            ),
          ),
          if (showClose)
            IconButton(
              tooltip: closeTooltip,
              onPressed: () => Navigator.of(context).maybePop(),
              iconSize: 20,
              visualDensity: VisualDensity.compact,
              color: foreground.withValues(alpha: 0.7),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    );
  }
}
