import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme/app_theme.dart';
import '../../app/widgets/app_bottom_sheet.dart';
import '../../app/widgets/app_snack_bar.dart';
import '../../app/widgets/color_swatch_dot.dart';
import '../../app/widgets/setting_switch_row.dart';
import '../../core/storage/library_records.dart';
import 'reader_background.dart';
import 'reader_pagination.dart';
import 'reader_settings.dart';

/// 渲染一页正文。
///
/// 每段只裁剪、不重新排版：整段 Text.rich 用与测量时完全相同的宽度/样式/
/// 缩放画出来，再按行偏移把它上移到片段位置。这样断行永远和 TextPainter
/// 的测量一致，不会出现页尾文字被切掉半行。
class ReaderPageContent extends StatelessWidget {
  const ReaderPageContent({
    super.key,
    required this.page,
    required this.textStyle,
    required this.textScaler,
    required this.contentWidth,
    required this.horizontalPadding,
    this.showDialogueHighlight = true,
    this.dialogueHighlightColor = ReaderSettings.defaultDialogueHighlightColor,
    this.dialogueHighlightStyle = DialogueHighlightStyle.marker,
    this.onBubbleTap,
  });

  final ReaderPage page;
  final TextStyle textStyle;
  final TextScaler textScaler;

  /// 可读区宽度（不含左右内边距），首行缩进按它计算。
  final double contentWidth;
  final double horizontalPadding;

  /// 是否画人物对话荧光笔（阅读设置里的开关）。
  final bool showDialogueHighlight;

  /// 对话标记的基色（设置页可自定义）；透明度按纸色明暗与样式在渲染时叠。
  final Color dialogueHighlightColor;

  /// 对话标记的画法：荧光笔底纹 / 下划线 / 波浪线（设置页可切换）。
  final DialogueHighlightStyle dialogueHighlightStyle;

  /// 点段评气泡：回调段落 id，由阅读页打开该段的评论面板。
  final void Function(int paraIndex)? onBubbleTap;

  @override
  Widget build(BuildContext context) {
    // 对话标记色：荧光笔是「面」，浅色纸/夜间纸叠不同透明度；下划线与波浪线
    // 是「线」，要实一些才看得清（线的透明度太低会糊成纸色）。「文本」直接把
    // 命中文字染成用户选的颜色，不叠透明度。
    final isDark = Theme.of(context).colorScheme.brightness == Brightness.dark;
    final highlightColor = dialogueHighlightColor.withValues(
      alpha: switch (dialogueHighlightStyle) {
        DialogueHighlightStyle.marker => isDark ? 0.22 : 0.34,
        DialogueHighlightStyle.underline ||
        DialogueHighlightStyle.wavy => isDark ? 0.90 : 0.85,
        DialogueHighlightStyle.text => 1.0,
      },
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Stack(
        children: [
          for (final fragment in page.fragments)
            _buildFragment(fragment, highlightColor),
        ],
      ),
    );
  }

  Widget _buildFragment(ReaderFragment fragment, Color highlightColor) {
    // 与分页测量共用同一个 span 构建函数：首行缩进 / 段评气泡的占位度量
    // 在测量与渲染两侧完全一致，不能各自实现一套。
    //
    // 「文本」画法在 span 里给命中区间着色；其余画法仍在文字下面画 CustomPaint。
    // 两种都只改颜色、不改度量，样式切换不会重新分页。
    final useTextColor =
        showDialogueHighlight &&
        dialogueHighlightStyle == DialogueHighlightStyle.text;
    final block = fragment.block;
    final paraIndex = block.paraIndex;
    final paragraph = buildReaderParagraphSpan(
      text: block.text,
      style: textStyle,
      width: contentWidth,
      textScaler: textScaler,
      bubbleCount: block.bubbleCount,
      bubbleVariant: block.bubbleVariant,
      onBubbleTap: paraIndex == null || onBubbleTap == null
          ? null
          : () => onBubbleTap!(paraIndex),
      highlightRanges: useTextColor
          ? block.dialogueRanges
          : const <TextRange>[],
      highlightColor: useTextColor ? highlightColor : null,
    );
    return Positioned(
      top: fragment.top,
      left: 0,
      right: 0,
      height: fragment.height,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minHeight: fragment.block.height,
          maxHeight: fragment.block.height,
          child: Transform.translate(
            offset: Offset(0, -fragment.sourceTop),
            // StackFit.expand 保证 Text.rich 仍然拿到和测量时一致的紧约束，
            // 底色只是画在文字后面的另一层，不参与排版。
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (showDialogueHighlight &&
                    !useTextColor &&
                    fragment.block.dialogueRects.isNotEmpty)
                  CustomPaint(
                    key: const ValueKey('reader-dialogue-highlight'),
                    painter: _DialogueHighlightPainter(
                      rects: fragment.block.dialogueRects,
                      color: highlightColor,
                      style: dialogueHighlightStyle,
                    ),
                  ),
                Text.rich(
                  paragraph.span,
                  style: textStyle,
                  textAlign: TextAlign.justify,
                  textDirection: TextDirection.ltr,
                  textScaler: textScaler,
                  textHeightBehavior: readerTextHeightBehavior,
                  textWidthBasis: TextWidthBasis.parent,
                  locale: const Locale('zh', 'CN'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 工具栏顶部：返回 + 书名 + 右侧「书架状态 / 缓存状态」两个文本动作。
///
/// 书名与右侧状态动作同字号、占返回键与动作之间的剩余宽度，超宽省略；章节名
/// 在底部常驻信息条里一直可见，不在顶部重复。
class ReaderTopBar extends StatelessWidget {
  const ReaderTopBar({
    super.key,
    this.topInset = 0,
    required this.background,
    required this.foreground,
    required this.onBack,
    this.title = '',
    required this.shelfLabel,
    this.onShelfTap,
    required this.cacheLabel,
    this.onCacheTap,
  });

  /// 状态栏高度：工具栏贴屏幕顶，背景要铺到状态栏后面。
  final double topInset;
  final Color background;
  final Color foreground;
  final VoidCallback onBack;

  /// 书名：和右侧状态动作同字号，占剩余宽度、超宽省略（不挤压右侧按钮）。
  final String title;

  /// 左：`加入书架`（可点）或 `已在书架`（只读状态，点击无响应）。
  final String shelfLabel;
  final VoidCallback? onShelfTap;

  /// 右：`缓存小说`（可点开始下载）/ `缓存中` / `已缓存`（点击进缓存中心）。
  final String cacheLabel;
  final VoidCallback? onCacheTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      child: Container(
        height: 52 + topInset,
        padding: EdgeInsets.only(top: topInset),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: foreground.withValues(alpha: 0.08),
              width: 0.5,
            ),
          ),
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: onBack,
              tooltip: '返回',
              color: foreground,
              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
            ),
            // 书名占返回键与右侧动作之间的全部剩余宽度：右侧动作宽度固定，
            // 书名再长也只会自己省略，不会把按钮挤出屏幕。
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _actionFontSize,
                    height: 1.2,
                    fontWeight: context.appWeight(FontWeight.w500),
                    color: foreground,
                  ),
                ),
              ),
            ),
            _ReaderTextAction(
              label: shelfLabel,
              color: foreground,
              onTap: onShelfTap,
            ),
            _ReaderTextAction(
              label: cacheLabel,
              color: foreground,
              onTap: onCacheTap,
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// 顶部状态动作字号：13 在真机上偏小、20 又太大，取 16 兼顾易读与克制的层级。
const double _actionFontSize = 16;

/// 顶部文字动作：有回调才是按钮，没回调只作状态文案（不可点、压暗一档）。
class _ReaderTextAction extends StatelessWidget {
  const _ReaderTextAction({
    required this.label,
    required this.color,
    this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    if (onTap == null) {
      // 状态文案不接收点击：`已在书架`/`已缓存` 点击必须无响应。
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Text(
          label,
          style: TextStyle(
            fontSize: _actionFontSize,
            height: 1.2,
            // 状态文字要读得清：0.55 在纸色/夜间底上只有 ~3.4:1，低于 WCAG AA。
            color: color.withValues(alpha: 0.7),
          ),
        ),
      );
    }
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // 从主题 labelLarge 派生：textStyle 会整体替换按钮默认文字样式，
        // 直接给 const TextStyle 会丢掉主题字体（自定义字体下中文变豆腐块）。
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: _actionFontSize,
          fontWeight: context.appWeight(FontWeight.w500),
        ),
      ),
      child: Text(label),
    );
  }
}

/// 工具栏底部：目录 / 详情 / 评论 / 日间·夜间 / 设置。
///
/// 上一章/下一章不再占按钮位：点击正文左右分区、章边界继续滑动、目录跳章都
/// 能切章；空出来的位置给日间/夜间切换。
class ReaderBottomBar extends StatelessWidget {
  const ReaderBottomBar({
    super.key,
    this.bottomInset = 0,
    required this.background,
    required this.foreground,
    required this.isNight,
    required this.onDirectory,
    required this.onDetail,
    required this.onToggleDayNight,
    required this.onSettings,
    this.onComments,
  });

  /// Home 指示条高度：工具栏贴屏幕底，背景铺到安全区后面。
  final double bottomInset;

  final Color background;
  final Color foreground;

  /// 当前是不是夜间纸：决定切换按钮显示「日间」还是「夜间」。
  final bool isNight;

  final VoidCallback onDirectory;
  final VoidCallback onDetail;
  final VoidCallback onToggleDayNight;
  final VoidCallback onSettings;
  final VoidCallback? onComments;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: foreground.withValues(alpha: 0.08),
              width: 0.5,
            ),
          ),
        ),
        padding: EdgeInsets.only(bottom: 6 + bottomInset),
        child: Row(
          children: [
            _ReaderToolButton(
              icon: Icons.format_list_bulleted_rounded,
              label: '目录',
              color: foreground,
              onTap: onDirectory,
            ),
            _ReaderToolButton(
              icon: Icons.info_outline_rounded,
              label: '详情',
              color: foreground,
              onTap: onDetail,
            ),
            _ReaderToolButton(
              icon: Icons.forum_outlined,
              label: '评论',
              color: foreground,
              onTap: onComments,
            ),
            _ReaderToolButton(
              icon: isNight
                  ? Icons.light_mode_rounded
                  : Icons.dark_mode_rounded,
              label: isNight ? '日间' : '夜间',
              color: foreground,
              onTap: onToggleDayNight,
            ),
            _ReaderToolButton(
              icon: Icons.text_fields_rounded,
              label: '设置',
              color: foreground,
              onTap: onSettings,
            ),
          ],
        ),
      ),
    );
  }
}

class _ReaderToolButton extends StatelessWidget {
  const _ReaderToolButton({
    required this.icon,
    required this.label,
    required this.color,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tint = onTap == null ? color.withValues(alpha: 0.3) : color;
    return Expanded(
      child: InkResponse(
        onTap: onTap,
        radius: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: tint),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(fontSize: 11, height: 1.1, color: tint),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 切章加载时浮在旧正文上的小提示：不做全屏 Loading，避免闪白。
class ReaderLoadingPill extends StatelessWidget {
  const ReaderLoadingPill({
    super.key,
    required this.message,
    required this.foreground,
  });

  final String message;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: foreground.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              valueColor: AlwaysStoppedAnimation<Color>(foreground),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            message,
            style: TextStyle(
              fontSize: 11.5,
              color: foreground.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }
}

/// 阅读设置弹层：字号、行距、底色（含背景图）、对话高亮、段评气泡。
///
/// 字号/行距是分页输入。拖动过程中只更新**本地预览值**（滑块与文案立即跟手，
/// 不碰 provider），松手（`onChangeEnd`）才提交一次：一次整章重排 + 一次落盘。
/// 否则滑块每个 tick 都会让 `_PaginationKey` 失效、整章 TextPainter 重排一次，
/// 并写一整组 SharedPreferences key。
class ReaderSettingsSheet extends ConsumerStatefulWidget {
  const ReaderSettingsSheet({super.key});

  @override
  ConsumerState<ReaderSettingsSheet> createState() =>
      _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends ConsumerState<ReaderSettingsSheet> {
  /// 拖动中的预览值；null = 没在拖，显示 provider 里已提交的值。
  double? _previewFontSize;
  double? _previewLineHeight;
  double? _previewFontWeight;

  void _onFontSizePreview(double value) =>
      setState(() => _previewFontSize = value);

  void _onFontSizeCommit(double value) {
    ref.read(readerSettingsProvider.notifier).setFontSize(value);
    setState(() => _previewFontSize = null);
  }

  void _onLineHeightPreview(double value) =>
      setState(() => _previewLineHeight = value);

  void _onLineHeightCommit(double value) {
    ref.read(readerSettingsProvider.notifier).setLineHeight(value);
    setState(() => _previewLineHeight = null);
  }

  void _onFontWeightPreview(double value) =>
      setState(() => _previewFontWeight = value);

  void _onFontWeightCommit(double value) {
    ref.read(readerSettingsProvider.notifier).setFontWeight(value.round());
    setState(() => _previewFontWeight = null);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(readerSettingsProvider);
    final controller = ref.read(readerSettingsProvider.notifier);
    final effectiveFontWeight = ref.watch(readerEffectiveFontWeightProvider);
    // 全局字重入口只在 Android 出现；iOS 仍保留阅读器自己的滑块。
    final canFollowGlobal =
        Theme.of(context).platform == TargetPlatform.android;
    final followingGlobal = canFollowGlobal && settings.followGlobalFontWeight;
    // 滑块显示预览值（拖动中跟手），文案同步预览，不读 provider 的旧值。
    final fontSize = _previewFontSize ?? settings.fontSize;
    final lineHeight = _previewLineHeight ?? settings.lineHeight;
    final fontWeight =
        _previewFontWeight ?? effectiveFontWeight.value.toDouble();
    final paper = settings.paper;
    // 自定义图启用且当前是日间时，第五个圆球才是当前底色，纸色不显示选中；
    // 夜间实际底色是纯黑，夜间色块照常选中，图片圆球只变暗。
    final customActive = ref.watch(readerBackgroundProvider).active;
    final customSelected = customActive && paper != ReaderPaper.night;
    final foreground = paper.foreground;
    final muted = foreground.withValues(alpha: 0.55);
    // 弹层由阅读页用「纸色对应的 Theme」包着（reader_page._readerTheme），
    // 所以这里的 primary 已按纸色明暗派生，在纸色/夜间底上对比度足够；
    // 不能直接用 AppTheme.accentOf（raw seed）——用户选近白/近黑主题色时
    // 滑块和描边会彻底看不见。
    final highlight = Theme.of(context).colorScheme.primary;
    return AppBottomSheet(
      title: '阅读设置',
      backgroundColor: paper.background,
      foregroundColor: foreground,
      closeTooltip: '关闭阅读设置',
      // 弹层统一 0.6 屏高：字号/行距/字重/底色这几组选项在小屏 + 大字号下
      // 会超过可用高度，用滚动兜住，别把底部内容挤到屏幕外。
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: highlight,
            inactiveTrackColor: foreground.withValues(alpha: 0.14),
            thumbColor: highlight,
            overlayColor: highlight.withValues(alpha: 0.12),
            trackHeight: 2.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SettingRow(
                label: '字号',
                value: '${fontSize.round()}',
                color: muted,
                child: Slider(
                  min: ReaderSettingsController.minFontSize,
                  max: ReaderSettingsController.maxFontSize,
                  divisions: 15,
                  value: fontSize,
                  label: '${fontSize.round()}',
                  onChanged: _onFontSizePreview,
                  onChangeEnd: _onFontSizeCommit,
                ),
              ),
              _SettingRow(
                label: '行距',
                value: lineHeight.toStringAsFixed(2),
                color: muted,
                child: Slider(
                  min: ReaderSettingsController.minLineHeight,
                  max: ReaderSettingsController.maxLineHeight,
                  divisions: 14,
                  value: lineHeight,
                  label: lineHeight.toStringAsFixed(2),
                  onChanged: _onLineHeightPreview,
                  onChangeEnd: _onLineHeightCommit,
                ),
              ),
              _SettingRow(
                label: '字重',
                value: '${fontWeight.round()}',
                color: muted,
                child: Slider(
                  min: ReaderSettingsController.minFontWeight.toDouble(),
                  max: ReaderSettingsController.maxFontWeight.toDouble(),
                  divisions:
                      ReaderSettingsController.fontWeightSteps.length - 1,
                  value: fontWeight,
                  label: '${fontWeight.round()}',
                  onChanged: followingGlobal ? null : _onFontWeightPreview,
                  onChangeEnd: followingGlobal ? null : _onFontWeightCommit,
                ),
              ),
              if (canFollowGlobal)
                SettingSwitchRow(
                  title: '跟随全局字重',
                  subtitle: '关闭后可单独调整阅读器正文',
                  value: settings.followGlobalFontWeight,
                  onChanged: (value) {
                    controller.setFollowGlobalFontWeight(value);
                    setState(() => _previewFontWeight = null);
                  },
                  foreground: foreground,
                  muted: muted,
                ),
              const SizedBox(height: 4),
              // 底色标题 + 四个纸色圆点 + 末尾的背景图圆点同一行；文案
              // （白/纸/护眼/夜间）去掉，只留色块 + 选中勾，读屏仍播报底色名。
              // 窄屏按可用宽度收一点圆点尺寸，避免第五个圆点把行撑破。
              Row(
                children: [
                  Text('底色', style: TextStyle(fontSize: 13, color: muted)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        const gap = 10.0;
                        final slots = ReaderPaper.values.length + 1;
                        final dotSize =
                            ((constraints.maxWidth - gap * (slots - 1)) / slots)
                                .clamp(32.0, 42.0)
                                .toDouble();
                        return Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            for (final option in ReaderPaper.values) ...[
                              if (option != ReaderPaper.values.first)
                                const SizedBox(width: gap),
                              ColorSwatchDot(
                                color: option.background,
                                size: dotSize,
                                tooltip: option.label,
                                selected: option == paper && !customSelected,
                                ringColor: highlight,
                                iconColor: option.foreground,
                                unselectedBorder: foreground.withValues(
                                  alpha: 0.2,
                                ),
                                unselectedBorderWidth: 0.8,
                                onTap: () {
                                  controller.setPaper(option);
                                  // 选纸色 = 退出自定义图；图片保留，点第五个
                                  // 圆球可以再设回来。
                                  unawaited(
                                    ref
                                        .read(readerBackgroundProvider.notifier)
                                        .deactivate(),
                                  );
                                },
                              ),
                            ],
                            const SizedBox(width: gap),
                            _ReaderBackgroundSwatch(
                              size: dotSize,
                              foreground: foreground,
                              ringColor: highlight,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SettingSwitchRow(
                title: '对话高亮',
                subtitle: '给双引号里的人物说话内容加标记',
                value: settings.showDialogueHighlight,
                onChanged: controller.setShowDialogueHighlight,
                foreground: foreground,
                muted: muted,
              ),
              const SizedBox(height: 14),
              SettingSwitchRow(
                title: '段评气泡',
                subtitle: '关闭只隐藏段尾气泡，章末评论仍在',
                value: settings.showBubbles,
                onChanged: controller.setShowBubbles,
                foreground: foreground,
                muted: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.label,
    required this.value,
    required this.color,
    required this.child,
  });

  final String label;
  final String value;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 36,
          child: Text(label, style: TextStyle(fontSize: 13, color: color)),
        ),
        Expanded(child: child),
        SizedBox(
          width: 34,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 12, color: color),
          ),
        ),
      ],
    );
  }
}

/// 给人物对话画标记：荧光笔色带 / 下划线 / 波浪线。
///
/// 矩形来自分页测量时的 `getBoxesForSelection`，和正文共用同一份排版结果，
/// 所以不需要在渲染阶段再跑一次 TextPainter；标记都画在文字下面（荧光笔是
/// 底纹，下划线与波浪线贴文字底部），只影响观感，不改变任何度量。
class _DialogueHighlightPainter extends CustomPainter {
  const _DialogueHighlightPainter({
    required this.rects,
    required this.color,
    required this.style,
  });

  final List<Rect> rects;
  final Color color;
  final DialogueHighlightStyle style;

  /// 下划线 / 波浪线相对行盒高度的位置：略低于基线，不压笔画。
  static const double _lineTopRatio = 0.88;

  @override
  void paint(Canvas canvas, Size size) {
    if (rects.isEmpty) return;
    switch (style) {
      case DialogueHighlightStyle.marker:
        _paintMarker(canvas);
      case DialogueHighlightStyle.underline:
        _paintLine(canvas, wavy: false);
      case DialogueHighlightStyle.wavy:
        _paintLine(canvas, wavy: true);
      case DialogueHighlightStyle.text:
        // 「文本」画法把命中区间的文字直接染色（见 ReaderPageContent），
        // 不在文字下面再画标记。
        break;
    }
  }

  /// 荧光笔：只覆盖文字框的下半部分，圆角收边。
  void _paintMarker(Canvas canvas) {
    final paint = Paint()..color = color;
    for (final rect in rects) {
      if (rect.height <= 0 || rect.width <= 0) continue;
      final top = rect.top + rect.height * 0.52;
      final bottom = rect.bottom - rect.height * 0.04;
      if (bottom <= top) continue;
      final band = Rect.fromLTRB(rect.left - 1, top, rect.right + 1, bottom);
      canvas.drawRRect(
        RRect.fromRectAndRadius(band, Radius.circular((bottom - top) / 2)),
        paint,
      );
    }
  }

  /// 下划线 / 波浪线：贴着文字底部画一条线，跨行时每行各画一段。
  void _paintLine(Canvas canvas, {required bool wavy}) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = wavy ? 1.6 : 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final rect in rects) {
      if (rect.height <= 0 || rect.width <= 0) continue;
      final y = rect.top + rect.height * _lineTopRatio;
      if (!wavy) {
        canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), paint);
        continue;
      }
      canvas.drawPath(_wavePath(rect.left, rect.right, y), paint);
    }
  }

  /// 半个波长为一段的二次贝塞尔波浪：控制点交替在上下，拼出连续的波纹。
  ///
  /// 半波 6.4（整波 12.8）、峰谷 ±2.4：波距太密会像锯齿，太疏又不像波浪；
  /// 振幅再大就会顶到上一行/下一行的字。
  static Path _wavePath(double left, double right, double y) {
    const amplitude = 2.4;
    const halfWave = 6.4;
    final path = Path()..moveTo(left, y);
    var x = left;
    var up = true;
    while (x < right) {
      final next = math.min(x + halfWave, right);
      path.quadraticBezierTo(
        (x + next) / 2,
        up ? y - amplitude * 2 : y + amplitude * 2,
        next,
        y,
      );
      up = !up;
      x = next;
    }
    return path;
  }

  @override
  bool shouldRepaint(_DialogueHighlightPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.style != style ||
      oldDelegate.rects != rects;
}

/// 底色行末尾的「背景图」圆球：未启用时点一下设为底色，已启用时点一下换图，
/// 长按移除。
///
/// 不单独占一行、不画删除按钮；有图时直接显示圆形缩略图。夜间纸不铺背景图，
/// 但「已启用」会保留，圆球变暗，切回日间自动恢复。
class _ReaderBackgroundSwatch extends ConsumerStatefulWidget {
  const _ReaderBackgroundSwatch({
    required this.size,
    required this.foreground,
    required this.ringColor,
  });

  final double size;
  final Color foreground;
  final Color ringColor;

  @override
  ConsumerState<_ReaderBackgroundSwatch> createState() =>
      _ReaderBackgroundSwatchState();
}

class _ReaderBackgroundSwatchState
    extends ConsumerState<_ReaderBackgroundSwatch> {
  /// 相册弹层打开期间禁用按钮，避免连点起两个 picker。
  bool _picking = false;

  /// 启用/停用是异步落盘，防连点。
  bool _activating = false;

  /// 没图先选图；有图但未启用就设成底色；已经启用则换图。
  Future<void> _handleTap() async {
    if (_picking || _activating) return;
    final background = ref.read(readerBackgroundProvider);
    if (!background.hasImage) {
      await _pick();
    } else if (!background.active) {
      await _activate();
    } else {
      await _pick();
    }
  }

  Future<void> _activate() async {
    if (_activating) return;
    _activating = true;
    try {
      await ref.read(readerBackgroundProvider.notifier).activate();
      // 等落盘期间用户可能又点了夜间/纸色，只有仍然启用才切日间。
      if (mounted && ref.read(readerBackgroundProvider).active) {
        _showInDayIfNight();
      }
    } finally {
      _activating = false;
    }
  }

  /// 夜间选图/启用后自动切回日间，否则图看不见，用户会以为没生效。
  void _showInDayIfNight() {
    final settings = ref.read(readerSettingsProvider);
    if (settings.paper == ReaderPaper.night) {
      ref.read(readerSettingsProvider.notifier).setPaper(settings.dayPaper);
    }
  }

  Future<void> _pick() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picked = await ref
          .read(readerBackgroundProvider.notifier)
          .pickFromGallery();
      if (picked && mounted && ref.read(readerBackgroundProvider).active) {
        _showInDayIfNight();
      }
    } on PlatformException catch (error) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        error.code == 'photo_access_denied'
            ? '没有相册权限，请到系统设置里允许访问照片'
            : '打开相册失败，请重试',
      );
    } catch (_) {
      if (!mounted) return;
      showAppSnackBar(context, '选择背景图失败，请重试');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _clear() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      await ref.read(readerBackgroundProvider.notifier).clear();
      if (mounted) showAppSnackBar(context, '已移除背景图');
    } catch (_) {
      if (mounted) showAppSnackBar(context, '移除背景图失败，请重试');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final background = ref.watch(readerBackgroundProvider);
    final isNight =
        ref.watch(readerSettingsProvider).paper == ReaderPaper.night;
    final hasImage = background.hasImage;
    final active = background.active && hasImage;
    // 夜间实际底色是纯黑，图片圆球不显示选中环（但仍保留启用状态）。
    final selected = active && !isNight;
    final size = widget.size;

    Widget content;
    if (_picking) {
      content = SizedBox(
        width: size * 0.4,
        height: size * 0.4,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: widget.foreground,
        ),
      );
    } else if (hasImage) {
      content = ClipOval(
        child: Image.file(
          File(background.filePath!),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 3).round(),
          errorBuilder: (context, error, stackTrace) => Icon(
            Icons.broken_image_outlined,
            size: size * 0.45,
            color: widget.foreground.withValues(alpha: 0.7),
          ),
        ),
      );
    } else {
      content = Icon(
        Icons.add_photo_alternate_outlined,
        size: size * 0.45,
        color: widget.foreground.withValues(alpha: 0.7),
      );
    }

    final borderColor = selected
        ? widget.ringColor
        : widget.foreground.withValues(alpha: 0.2);
    final message = !hasImage
        ? '从相册选择背景图'
        : active
        ? (isNight ? '背景图（夜间不显示）· 点击更换 · 长按移除' : '背景图 · 点击更换 · 长按移除')
        : '已保存的背景图 · 点击设为底色 · 长按移除';
    final semanticLabel = !hasImage
        ? '选择背景图'
        : active
        ? '更换背景图，长按移除'
        : '把已保存的背景图设为底色，长按移除';
    return Tooltip(
      // 长按要留给「移除」；Tooltip 默认也抢长按，这里改成手动触发。
      triggerMode: TooltipTriggerMode.manual,
      message: message,
      child: Semantics(
        button: true,
        label: semanticLabel,
        child: InkResponse(
          onTap: _picking ? null : _handleTap,
          onLongPress: hasImage && !_picking && !_activating ? _clear : null,
          radius: size * 0.68,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: hasImage
                  ? null
                  : widget.foreground.withValues(alpha: 0.06),
              shape: BoxShape.circle,
            ),
            // 描边画在前景：否则圆形缩略图会把 border 整个盖住。
            foregroundDecoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: borderColor, width: selected ? 2 : 0.8),
            ),
            child: Opacity(
              opacity: active && isNight ? 0.45 : 1,
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

/// 阅读页右下角的「在看」悬浮按钮。
///
/// 只在工具栏展开时显示（由阅读页控制显隐与点击穿透）：阅读页整屏都是翻页
/// 点击区，常驻按钮会吃掉右下角"下一页"的手势。点一下 pin、再点取消，
/// 状态来自 [libraryPinnedProvider]，和「我的 → 在看」是同一份数据。
class ReaderPinButton extends ConsumerWidget {
  const ReaderPinButton({
    super.key,
    required this.bookId,
    required this.title,
    required this.cover,
    required this.paper,
  });

  /// 测试 / 无障碍定位。
  static const Key buttonKey = Key('reader-pin-button');

  final String bookId;
  final String title;
  final String cover;
  final ReaderPaper paper;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinnedState = ref.watch(
      libraryPinnedProvider((type: LibraryType.novel, id: bookId)),
    );
    final pinned = pinnedState.value ?? false;
    final foreground = paper.foreground;
    return Tooltip(
      message: pinned ? '取消在看' : '加入在看',
      child: Material(
        key: buttonKey,
        color: paper.background.withValues(alpha: 0.92),
        shape: const CircleBorder(),
        elevation: 2,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => unawaited(_toggle(context, ref, pinned: pinned)),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              size: 21,
              color: pinned
                  ? Theme.of(context).colorScheme.primary
                  : foreground.withValues(alpha: 0.72),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref, {
    required bool pinned,
  }) async {
    try {
      await ref
          .read(readingStoreProvider)
          .togglePin(
            type: LibraryType.novel,
            sourceId: bookId,
            title: title,
            cover: cover,
          );
    } catch (_) {
      if (!context.mounted) return;
      showAppSnackBar(context, pinned ? '取消在看失败，请重试' : '加入在看失败，请重试');
    }
  }
}
