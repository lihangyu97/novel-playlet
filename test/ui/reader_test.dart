import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_playlet/app/providers.dart';
import 'package:novel_playlet/app/router.dart';
import 'package:novel_playlet/app/theme/app_theme.dart';
import 'package:novel_playlet/app/widgets/color_swatch_dot.dart';
import 'package:novel_playlet/app/widgets/app_bottom_sheet.dart';
import 'package:novel_playlet/core/backend/backend_transport.dart';
import 'package:novel_playlet/core/storage/library_records.dart';
import 'package:novel_playlet/core/storage/offline/offline_book.dart';
import 'package:novel_playlet/core/storage/offline/offline_book_store.dart';
import 'package:novel_playlet/core/storage/offline/offline_paths.dart';
import 'package:novel_playlet/core/storage/reading_store.dart';
import 'package:novel_playlet/data/api/api_client.dart';
import 'package:novel_playlet/data/models/chapter.dart';
import 'package:novel_playlet/data/models/chapter_content.dart';
import 'package:novel_playlet/data/models/video_source.dart';
import 'package:novel_playlet/features/detail/detail_action_bar.dart';
import 'package:novel_playlet/features/detail/detail_directory_section.dart';
import 'package:novel_playlet/features/detail/detail_page.dart';
import 'package:novel_playlet/features/cache/cache_center_page.dart';
import 'package:novel_playlet/features/cache/cache_providers.dart';
import 'package:novel_playlet/features/cache/offline_downloader.dart';
import 'package:novel_playlet/features/cache/offline_queue.dart';
import 'package:novel_playlet/features/cache/offline_task.dart';
import 'package:novel_playlet/features/reader/reader_background.dart';
import 'package:novel_playlet/features/reader/reader_chapter_cache.dart';
import 'package:novel_playlet/features/reader/reader_controller.dart';
import 'package:novel_playlet/features/reader/reader_bubble.dart';
import 'package:novel_playlet/features/reader/reader_page.dart';
import 'package:novel_playlet/features/reader/reader_pagination.dart'
    as reader_pagination;
import 'package:novel_playlet/features/reader/reader_settings.dart';
import 'package:novel_playlet/features/reader/reader_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'preview_harness.dart';

/// 阅读页预览：分页、工具栏、切章过渡与设置弹层主题作用域。
///
/// 更新基线：`flutter test --update-goldens test/ui/reader_test.dart`。
void main() {
  setUpAll(() async {
    await loadPreviewFont();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 分页计数/重测段数等回归用例只统计当前章显示路径；邻章预排版默认关闭。
    ReaderPage.debugDisablePreparation = true;
  });

  tearDown(() {
    ReaderPage.debugDisablePreparation = false;
  });

  testWidgets('阅读页', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    await expectLater(
      find.byType(ReaderPage),
      matchesGoldenFile('../goldens/reader.png'),
    );
  });

  testWidgets('阅读页-工具栏', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    // 点中间 1/3 呼出工具栏。
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('评论'), findsOneWidget, reason: '工具栏应提供本章评论入口');
    // 顶部：返回 + 书名 + 两个状态文本动作（章节名在底部信息条）。
    expect(find.text('加入书架'), findsOneWidget);
    expect(find.text('缓存小说'), findsOneWidget);
    expect(find.text('剑来'), findsOneWidget, reason: '顶部左侧应显示书名');
    // 底部：上一章/下一章换成日间/夜间切换。
    expect(find.text('上一章'), findsNothing);
    expect(find.text('下一章'), findsNothing);
    expect(find.text('夜间'), findsOneWidget);
    expect(find.text('目录'), findsOneWidget);
    expect(find.text('详情'), findsOneWidget, reason: '目录右边应有详情入口');
    expect(find.text('设置'), findsOneWidget);
    await expectLater(
      find.byType(ReaderPage),
      matchesGoldenFile('../goldens/reader_toolbar.png'),
    );
  });

  testWidgets('阅读页-详情弹层：无标题、保留关闭、只有收藏和缓存', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('详情'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.byType(DetailPage), findsOneWidget);
    expect(find.byTooltip('关闭详情'), findsNothing, reason: '详情弹层不再有关闭叉号');
    expect(
      find.byType(DetailDirectorySection),
      findsNothing,
      reason: '详情弹层里不再重复目录',
    );
    // 高度与其它弹层一致：全站统一的 0.6 屏高。
    expect(
      tester.getSize(find.byType(AppBottomSheet)).height,
      closeTo(844 * appSheetHeightFactor, 1),
    );

    final actionBar = find.byType(DetailActionBar);
    expect(actionBar, findsOneWidget);
    expect(
      find.descendant(
        of: actionBar,
        matching: find.byIcon(Icons.bookmark_add_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: actionBar,
        matching: find.byIcon(Icons.download_outlined),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: actionBar,
        matching: find.byIcon(Icons.menu_book_rounded),
      ),
      findsNothing,
      reason: '弹层里不需要阅读主按钮',
    );

    // 点弹层外的遮罩关闭。
    await tester.tapAt(const Offset(195, 80));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(DetailPage), findsNothing);
  });

  testWidgets('阅读页-目录弹层带常驻可拖动滚动条', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.interactive, isTrue);
    expect(scrollbar.controller, isNotNull);
  });

  testWidgets('阅读页-上一章 sentinel：首页回翻无感切回上一章', (tester) async {
    ReaderPage.debugDisablePreparation = false;
    // 第 1 章长（约 10 页）、第 2 章短：回到第 1 章时旧 PageView 页数更少，
    // 用来回归「信息条 10/10、内容却是第 9 页」的 initialPage 夹取问题。
    final fake = FakePreviewTransport()
      ..chapterParagraphCounts = <String, int>{'c1': 40, 'c2': 2};
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: fake,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final provider = readerSessionProvider(
      const ReaderArgs(bookId: '1', bookTitle: '剑来'),
    );
    // 直接走控制器进第 2 章，等上一章 sentinel 也准备好。
    await container.read(provider.notifier).nextChapter();
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(container.read(provider).contentIndex, 1);

    final pageView = tester.widget<PageView>(find.byType(PageView));
    final delegate = pageView.childrenDelegate as SliverChildBuilderDelegate;
    expect(
      delegate.childCount,
      greaterThan(1),
      reason: '第 2 章 PageView 前面应有上一章最后一页 sentinel',
    );
    expect(
      pageView.controller!.page,
      closeTo(1, 0.01),
      reason: '当前显示页 = 偏移 1 + 第 2 章第 0 页',
    );

    // 点左侧 1/3：滑到上一章 sentinel，落定后切回第 1 章。
    await tester.tapAt(const Offset(40, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(container.read(provider).contentIndex, 0);

    final returned = tester.widget<PageView>(find.byType(PageView));
    final info = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .firstWhere((data) => RegExp(r'^\d+/\d+$').hasMatch(data));
    expect(info, endsWith('/${info.split('/').last}'));
    expect(
      returned.controller!.page,
      closeTo(int.parse(info.split('/').last) - 1, 0.01),
      reason: '回到上一章应停在最后一页，PageController 与信息条一致',
    );
  });

  testWidgets('阅读页-邻章预排版：末页继续翻用 PageView sentinel 无感切章', (tester) async {
    ReaderPage.debugDisablePreparation = false;
    final fake = FakePreviewTransport();
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: fake,
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    // 下一章正文和章评都在当前章停留时提前请求/排好。
    expect(
      fake.calls.any((call) => call.contains('/chapters/c2')),
      isTrue,
      reason: '下一章正文应已预取',
    );
    expect(
      fake.calls.any((call) => call.contains('/chapters/c2/reviews')),
      isTrue,
      reason: '下一章章评应已预取',
    );

    final pageView = tester.widget<PageView>(find.byType(PageView));
    final delegate = pageView.childrenDelegate as SliverChildBuilderDelegate;
    final pageCount = delegate.childCount ?? 0;
    // 下一章第一页已经就绪，PageView 末尾多一个 sentinel。
    expect(pageCount, greaterThan(1), reason: '至少当前章多页 + next sentinel');

    final info = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .firstWhere((data) => RegExp(r'^\d+/\d+$').hasMatch(data));
    final currentPages = int.parse(info.split('/').last);
    expect(
      pageCount,
      currentPages + 1,
      reason: '首章没有上一章 sentinel，末尾应正好多出下一章第一页',
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final provider = readerSessionProvider(
      const ReaderArgs(bookId: '1', bookTitle: '剑来'),
    );
    expect(container.read(provider).contentIndex, 0);

    // 跳到当前章最后一页，再点右侧 1/3：走和普通翻页同一条 PageView 动画，
    // 落定后提交下一章。
    pageView.controller!.jumpToPage(currentPages - 1);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(350, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    expect(container.read(provider).contentIndex, 1);
  });

  testWidgets('阅读页-书名超宽时省略且不挤压右侧按钮', (tester) async {
    const longTitle = '这是一本名字非常非常长的小说标题专门用来验证顶部省略号';
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: longTitle),
      ),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final titleText = tester.widget<Text>(find.text(longTitle));
    expect(titleText.maxLines, 1);
    expect(titleText.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull, reason: '超宽书名不能触发布局溢出');

    // 书名只占返回键与右侧动作之间的宽度，两个状态动作仍完整可点。
    final titleRect = tester.getRect(find.text(longTitle));
    final shelfRect = tester.getRect(find.text('加入书架'));
    expect(titleRect.right, lessThanOrEqualTo(shelfRect.left));
    expect(find.text('缓存小说'), findsOneWidget);
    expect(find.text('加入书架'), findsOneWidget);
  });

  testWidgets('阅读页-加入书架后变只读状态，点已在书架不会移出', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('加入书架'), findsOneWidget);

    await tester.tap(find.text('加入书架'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('加入书架'), findsNothing);
    expect(find.text('已在书架'), findsOneWidget);
    expect(
      await container.read(readingStoreProvider).isOnShelf('1'),
      isTrue,
      reason: '点加入书架应真的写进书架',
    );

    // 已在书架是只读状态：点击不响应、更不能把书移出书架。
    await tester.tap(find.text('已在书架'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('已在书架'), findsOneWidget);
    expect(
      await container.read(readingStoreProvider).isOnShelf('1'),
      isTrue,
      reason: '点已在书架不应移除书架',
    );
  });

  testWidgets('阅读页-日间/夜间切换回到上次选择的浅色纸', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final settingsController = container.read(readerSettingsProvider.notifier);
    // 先选一个浅色纸（设置弹层里的「护眼」）。
    settingsController.setPaper(ReaderPaper.green);
    await tester.pumpAndSettle(const Duration(milliseconds: 100));

    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('夜间'), findsOneWidget);

    await tester.tap(find.text('夜间'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.night);
    expect(find.text('日间'), findsOneWidget);
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
    expect(
      scaffold.backgroundColor,
      ReaderPaper.night.background,
      reason: '夜间底色应为黑色纸',
    );
    await expectLater(
      find.byType(ReaderPage),
      matchesGoldenFile('../goldens/reader_toolbar_night.png'),
    );

    // 切回日间＝回到上次选的浅色纸，不是默认纸。
    await tester.tap(find.text('日间'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.green);
    expect(find.text('夜间'), findsOneWidget);
  });

  testWidgets('阅读页-夜间偏好恢复后日间回到落盘的浅色纸', (tester) async {
    // 上次退出时是夜间、日间记忆是护眼：重进阅读页点「日间」应回护眼，
    // 不能回默认纸色（偏好落盘 reader_day_paper_v1）。
    SharedPreferences.setMockInitialValues({
      'reader_paper_v1': 'night',
      'reader_day_paper_v1': 'green',
    });
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    await container.read(readerSettingsProvider.notifier).restoreFuture;
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.night);

    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('日间'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.green);
  });

  /// 工具栏右下角的「在看」悬浮按钮：工具栏收起时不可见、不拦点击；
  /// 展开后点一下 pin、再点一下取消。
  testWidgets('阅读页-在看悬浮按钮可 pin 与取消', (tester) async {
    final store = ReadingStore();
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      store: store,
    );

    double buttonOpacity() => tester
        .widget<AnimatedOpacity>(
          find.ancestor(
            of: find.byKey(ReaderPinButton.buttonKey),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .opacity;
    expect(buttonOpacity(), 0, reason: '工具栏收起时不显示在看按钮');

    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(buttonOpacity(), 1);

    await tester.tap(find.byKey(ReaderPinButton.buttonKey));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(await store.isPinned(LibraryType.novel, '1'), isTrue);
    expect((await store.pinnedRecords()).single.title, '剑来');

    await tester.tap(find.byKey(ReaderPinButton.buttonKey));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(await store.isPinned(LibraryType.novel, '1'), isFalse);
  });

  testWidgets('阅读页-缓存状态：未缓存显示缓存小说', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('缓存小说'), findsOneWidget);
    expect(find.text('已缓存'), findsNothing);
  });

  testWidgets('阅读页-缓存状态：整本下载完显示已缓存', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      extraOverrides: [
        offlineNovelProvider.overrideWith((ref, bookId) async {
          return OfflineBook(
            bookId: bookId,
            title: '剑来',
            chapters: const [OfflineChapter(id: 'c1', title: '第一章', index: 0)],
            completed: 1,
          );
        }),
      ],
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('已缓存'), findsOneWidget);
    expect(find.text('缓存小说'), findsNothing);
  });

  testWidgets('阅读页-缓存状态：已排队显示缓存中', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    container
        .read(offlineQueueProvider.notifier)
        .enqueue(
          const OfflineQueueJob(
            kind: OfflineTaskKind.novel,
            id: '1',
            title: '剑来',
            cover: '',
            items: <Chapter>[],
          ),
        );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('缓存中'), findsOneWidget);
    expect(find.text('缓存小说'), findsNothing);
  });

  testWidgets('阅读页-点缓存小说开始整本缓存，文案变缓存中', (tester) async {
    final bookStore = _DownloadingBookStore();
    final network = _GatedOfflineNetwork();
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      offlineBookStore: bookStore,
      extraOverrides: [
        offlineNetworkProvider.overrideWithValue(network),
        // 下载器节奏全置 0：用例只关心「点下去后进入下载中」，不等待真实间隔。
        offlineDownloadSettingsProvider.overrideWithValue(
          const OfflineDownloadSettings(
            batchGap: Duration.zero,
            retryDelay: Duration.zero,
            progressInterval: Duration.zero,
            manifestInterval: Duration.zero,
          ),
        ),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('缓存小说'), findsOneWidget);

    await tester.tap(find.text('缓存小说'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(
      container.read(offlineDownloaderProvider)?.id,
      '1',
      reason: '点缓存小说应真的启动整本下载',
    );
    expect(find.text('缓存中'), findsOneWidget);
    expect(find.text('缓存小说'), findsNothing);
  });

  testWidgets('阅读页-顶部状态：已在书架只读、已缓存点击进缓存中心', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      extraOverrides: [
        offlineNovelProvider.overrideWith((ref, bookId) async {
          return OfflineBook(
            bookId: bookId,
            title: '剑来',
            chapters: const [OfflineChapter(id: 'c1', title: '第一章', index: 0)],
            completed: 1,
          );
        }),
      ],
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('加入书架'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('已在书架'), findsOneWidget);
    expect(find.text('已缓存'), findsOneWidget);
    // 「已在书架」是只读态：不渲染任何手势控件，点击也不会触发动作。
    expect(
      find.ancestor(of: find.text('已在书架'), matching: find.byType(TextButton)),
      findsNothing,
    );
    // 「已缓存」是按钮：点了进缓存中心（看已下载内容/删除）。
    expect(
      find.ancestor(of: find.text('已缓存'), matching: find.byType(TextButton)),
      findsOneWidget,
    );
    await tester.tap(find.text('已缓存'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(CacheCenterPage), findsOneWidget);
  });

  testWidgets('阅读页-缓存中点进缓存中心（暂停/失败后能继续）', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    // 模拟「暂停 / 取消后 manifest 只完成一部分」：没有活动任务但也不是
    // 可从头开始的状态，阅读页不能让它成为点不动的死状态。
    container
        .read(offlineQueueProvider.notifier)
        .enqueue(
          const OfflineQueueJob(
            kind: OfflineTaskKind.novel,
            id: '1',
            title: '剑来',
            cover: '',
            items: <Chapter>[],
          ),
        );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('缓存中'), findsOneWidget);

    await tester.tap(find.text('缓存中'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(CacheCenterPage), findsOneWidget);
  });

  testWidgets('阅读页-工具栏收起后必须完全移出屏幕', (tester) async {
    // 带刘海/Home 指示条的真机尺寸：工具栏如果在 SafeArea 里，收起时只会
    // 停在状态栏那条里（真机复现过），这里把它钉死。
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(
            ApiClient(FakePreviewTransport()),
          ),
          readerChapterCacheProvider.overrideWithValue(PreviewChapterCache()),
          // 离线区同样不碰真实磁盘（path_provider 在 widget test 下没有平台实现，
          // 真实 IO 的 Future 不会完成，会让阅读页 bootstrap 挂住）。
          ...previewOfflineOverrides(),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const ReaderPage(
            args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 100));

    // 默认收起：顶部栏底边必须 <= 0，底部栏顶边必须 >= 屏幕高度。
    final topRect = tester.getRect(find.byType(ReaderTopBar));
    final bottomRect = tester.getRect(find.byType(ReaderBottomBar));
    expect(
      topRect.bottom,
      lessThanOrEqualTo(0.5),
      reason: '收起后顶部栏仍露出 ${topRect.bottom}pt',
    );
    expect(
      bottomRect.top,
      greaterThanOrEqualTo(873.5),
      reason: '收起后底部栏仍露出 ${874 - bottomRect.top}pt',
    );
  });

  testWidgets('阅读页-工具栏打开时左右滑动不翻页，压暗遮罩保留', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final indicatorBefore = _pageIndicator(tester);
    expect(indicatorBefore, isNotEmpty, reason: '底部信息条应显示页码');

    // 点中间 1/3 呼出工具栏。
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    // 工具栏打开时横向拖 PageView：手势要留给「收工具栏/点按钮」，不能翻页。
    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(_pageIndicator(tester), indicatorBefore, reason: '工具栏打开时左右滑动不应翻页');

    // 压暗遮罩保留：视觉上压暗正文，但不接收点击（IgnorePointer），
    // 不抢手势，也不影响上面的「不翻页」。
    final scrim = find.byWidgetPredicate(
      (widget) =>
          widget is ColoredBox && widget.color == const Color(0x33000000),
    );
    expect(scrim, findsOneWidget, reason: '工具栏打开时应保留压暗正文的遮罩层');
    final opacity = tester.widget<AnimatedOpacity>(
      find.ancestor(of: scrim, matching: find.byType(AnimatedOpacity)).first,
    );
    expect(opacity.opacity, 1.0, reason: '工具栏打开时遮罩应为可见状态');
    expect(
      find.ancestor(of: scrim, matching: find.byType(IgnorePointer)),
      findsWidgets,
      reason: '遮罩不能抢手势，点击要穿透到正文',
    );
  });

  testWidgets('阅读页-入口带 blockIndex 时恢复到对应页', (tester) async {
    // 假数据每章 18 段，第 9 段一定不在第 1 页。
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(
          bookId: '1',
          bookTitle: '剑来',
          chapterId: 'c1',
          chapterIndex: 0,
          blockIndex: 9,
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    final label = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? '')
        .firstWhere(
          (data) => RegExp(r'^\d+/\d+$').hasMatch(data),
          orElse: () => '',
        );
    expect(label, isNotEmpty, reason: '底部信息条应显示页码');
    final currentPage = int.parse(label.split('/').first);
    expect(currentPage, greaterThan(1), reason: '带 blockIndex 进入不应落在第 1 页');
  });

  testWidgets('阅读页-切章有过渡且底栏章节名更新', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    // 底栏初始显示第 1 章。
    expect(find.textContaining('第一章'), findsWidgets);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final args = const ReaderArgs(bookId: '1', bookTitle: '剑来');
    await container.read(readerSessionProvider(args).notifier).nextChapter();

    // 过渡中点：正文应该处于"未完成"状态（opacity < 1 或存在横向位移）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final transitions = tester
        .widgetList<FractionalTranslation>(find.byType(FractionalTranslation))
        .where((widget) => widget.translation.dx != 0)
        .toList();
    expect(transitions, isNotEmpty, reason: '切章应有一段横向过渡动画');

    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.textContaining('第二章'), findsWidgets);
  });

  testWidgets('阅读页-底栏章节名放宽到 80% 屏宽且页码不被挤动', (tester) async {
    const longTitle = '第一章 这一段章节名故意写得很长很长，用来验证底栏左侧从半屏放宽到八成屏宽后仍然省略';
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: _LongChapterTitleTransport(longTitle: longTitle),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final titleFinder = find.text(longTitle);
    expect(titleFinder, findsOneWidget, reason: '底栏信息条应显示目录里的章节名');
    final pageFinder = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.data != null &&
          RegExp(r'^\d+/\d+$').hasMatch(widget.data!),
    );
    expect(pageFinder, findsOneWidget, reason: '底栏信息条应显示页码');

    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final titleRect = tester.getRect(titleFinder);
    final pageRect = tester.getRect(pageFinder);
    // 旧上限是半屏宽：长章节名到这里就被省略，右侧白白空着一截。
    expect(
      titleRect.width,
      greaterThan(screenWidth * 0.5 + 1),
      reason: '章节名应能用超过半屏的宽度',
    );
    // 新上限是 80% 屏宽，再长也只能到这里。
    expect(
      titleRect.width,
      lessThanOrEqualTo(screenWidth * 0.8 + 0.5),
      reason: '章节名最多占 80% 屏宽',
    );
    // 页码位置不受影响：仍然贴着底栏右内边距（_horizontalPadding = 20）。
    expect(pageRect.right, closeTo(screenWidth - 20, 0.5));
    expect(titleRect.right, lessThan(pageRect.left), reason: '章节名不能盖住页码');
    final titleText = tester.widget<Text>(titleFinder);
    expect(titleText.maxLines, 1);
    expect(titleText.overflow, TextOverflow.ellipsis);
  });

  /// 阅读弹层的主题作用域回归：弹层挂在 root Navigator 上，必须显式包一层
  /// 「纸色对应的 Theme」。否则暗色 App + 浅色纸底时，弹层里会用全局的亮色
  testWidgets('阅读页-设置：字重滑块与底色色块同行', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.text('字重'), findsOneWidget);
    final sliders = find.byType(Slider);
    expect(sliders, findsNWidgets(3));
    final weightSlider = tester.widget<Slider>(sliders.at(2));
    expect(weightSlider.min, 300);
    expect(weightSlider.max, 800);
    expect(weightSlider.divisions, 5);

    // Android 默认跟随全局字重，字重滑块先禁用；关掉跟随后才能单独调。
    expect(find.text('跟随全局字重'), findsOneWidget);
    final followRow = find.ancestor(
      of: find.text('跟随全局字重'),
      matching: find.byType(Row),
    );
    final followSwitch = find.descendant(
      of: followRow,
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(followSwitch).value, isTrue);
    await tester.tap(followSwitch);
    await tester.pump();
    expect(tester.widget<Slider>(sliders.at(2)).onChanged, isNotNull);

    // 底色文案去掉，四个色块和「底色」标题在同一行。
    final sheet = find.byType(ReaderSettingsSheet);
    for (final label in ['白', '纸', '护眼', '夜间']) {
      expect(
        find.descendant(of: sheet, matching: find.text(label)),
        findsNothing,
      );
    }
    final baseY = tester.getCenter(find.text('底色')).dy;
    for (final label in ['白', '纸', '护眼', '夜间']) {
      expect(
        tester.getCenter(find.byTooltip(label)).dy,
        closeTo(baseY, 1),
        reason: '$label 色块应与底色标题同一行',
      );
    }

    // 拖（点）到滑块右侧：提交一次字重。
    final rect = tester.getRect(sliders.at(2));
    await tester.tapAt(Offset(rect.left + rect.width * 0.9, rect.center.dy));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    expect(
      container.read(readerSettingsProvider).fontWeight.value,
      greaterThan(400),
    );
  });

  /// primary 画文字，在纸色上对比度只有 1.5:1（曾出现目录当前章看不清）。
  testWidgets('阅读页-设置弹层（暗色 App + 纸色底）', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      brightness: Brightness.dark,
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final sheetContext = tester.element(find.byType(ReaderSettingsSheet));
    expect(
      Theme.of(sheetContext).colorScheme.brightness,
      Brightness.light,
      reason: '默认纸色是浅色，弹层应该用纸色的浅色 scheme，而不是全局暗色',
    );
    expect(find.text('对话高亮'), findsOneWidget, reason: '设置弹层要有对话高亮开关');
    await expectLater(
      find.byType(ReaderSettingsSheet),
      matchesGoldenFile('../goldens/reader_settings_sheet.png'),
    );
  });

  testWidgets('阅读页-背景图圆球整合进底色行，长按移除', (tester) async {
    // widget test 的 fake async 里 await 真实文件 IO 会卡住，这里用同步版本。
    final dir = Directory.systemTemp.createTempSync('reader-bg-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final image = File('${dir.path}/bg.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );

    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      extraOverrides: [
        readerBackgroundProvider.overrideWith(
          () => _FakeReaderBackground(image.path),
        ),
      ],
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    // 不再有独立的「背景图」行：圆球排在夜间（黑）色块右边。
    expect(find.text('背景图'), findsNothing);
    final swatch = find.byTooltip('背景图 · 点击更换 · 长按移除');
    expect(swatch, findsOneWidget);
    final night = tester.getCenter(find.byTooltip('夜间'));
    expect(
      tester.getCenter(swatch).dx,
      greaterThan(night.dx),
      reason: '背景图圆球应该在黑色（夜间）色块右边',
    );

    await tester.longPress(swatch);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('已移除背景图'), findsOneWidget);
    expect(find.byTooltip('从相册选择背景图'), findsOneWidget);
  });

  testWidgets('阅读页-点纸色退出自定义图，点圆球再设回', (tester) async {
    final dir = Directory.systemTemp.createTempSync('reader-bg-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final image = File('${dir.path}/bg.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );

    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      extraOverrides: [
        readerBackgroundProvider.overrideWith(
          () => _FakeReaderBackground(image.path),
        ),
      ],
    );
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    expect(container.read(readerBackgroundProvider).active, isTrue);
    expect(
      tester
          .widgetList<ColorSwatchDot>(find.byType(ColorSwatchDot))
          .where((dot) => dot.selected),
      isEmpty,
      reason: '自定义图启用时，四个纸色圆点都不该显示选中',
    );

    // 选纸色 = 退出自定义图，图片还留着（圆球变成「设为底色」）。
    await tester.tap(find.byTooltip('白'));
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(container.read(readerBackgroundProvider).active, isFalse);
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.white);
    final inactive = find.byTooltip('已保存的背景图 · 点击设为底色 · 长按移除');
    expect(inactive, findsOneWidget);

    // 再点圆球 = 重新设为底色，不需要重新选图。
    await tester.tap(inactive);
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(container.read(readerBackgroundProvider).active, isTrue);
    expect(find.byTooltip('背景图 · 点击更换 · 长按移除'), findsOneWidget);

    // 工具栏日/夜是临时切换：夜间纯黑并选中夜间色块，但「已启用」保留。
    final settings = container.read(readerSettingsProvider.notifier);
    settings.toggleDayNight();
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.night);
    expect(container.read(readerBackgroundProvider).active, isTrue);
    final nightDot = tester
        .widgetList<ColorSwatchDot>(find.byType(ColorSwatchDot))
        .singleWhere((dot) => dot.selected);
    expect(nightDot.tooltip, '夜间');
    expect(find.byTooltip('背景图（夜间不显示）· 点击更换 · 长按移除'), findsOneWidget);

    settings.toggleDayNight();
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(container.read(readerSettingsProvider).paper, ReaderPaper.white);
    expect(container.read(readerBackgroundProvider).active, isTrue);
    expect(
      tester
          .widgetList<ColorSwatchDot>(find.byType(ColorSwatchDot))
          .where((dot) => dot.selected),
      isEmpty,
      reason: '切回日间后自定义图重新成为当前底色，纸色不应选中',
    );
  });

  testWidgets('阅读页-切章失败保留旧正文，错误降级为可重试提示条', (tester) async {
    final transport = FakePreviewTransport();
    transport.failingChapterIds.add('c2');
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: transport,
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    const args = ReaderArgs(bookId: '1', bookTitle: '剑来');
    // 进入下一章（c2）失败：不能把正在读的正文清掉。
    await container.read(readerSessionProvider(args).notifier).nextChapter();
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(find.byType(ReaderPageContent), findsWidgets, reason: '旧正文应保留');
    expect(find.text('重试'), findsOneWidget);
    expect(find.textContaining('加载失败'), findsOneWidget);

    // 网络恢复后点重试：重试的是失败的那一章，提示条消失、正文换成新章。
    transport.failingChapterIds.remove('c2');
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('重试'), findsNothing);
    expect(find.textContaining('加载失败'), findsNothing);
    expect(find.textContaining('第二章'), findsWidgets);
  });

  testWidgets('阅读页-段评气泡随开关显示/隐藏，点气泡打开评论面板', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    expect(
      find.byType(ReaderParagraphBubble),
      findsWidgets,
      reason: '预览章有段评计数，首屏应该画出气泡',
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    container.read(readerSettingsProvider.notifier).setShowBubbles(false);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(ReaderParagraphBubble), findsNothing);

    container.read(readerSettingsProvider.notifier).setShowBubbles(true);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.byType(ReaderParagraphBubble), findsWidgets);

    // 点第一个气泡：打开该段的评论面板（预览 transport 返回两条段评）。
    await tester.tap(find.byType(ReaderParagraphBubble).first);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.textContaining('条评论'), findsOneWidget);
    expect(find.text('预览段评 1'), findsOneWidget);
  });

  testWidgets('阅读页-关闭段评气泡后不预取评论，点评论入口才请求', (tester) async {
    SharedPreferences.setMockInitialValues({'reader_show_bubbles_v1': false});
    final transport = FakePreviewTransport();
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: transport,
    );
    expect(
      transport.calls.where((call) => call.contains('/reviews')),
      isEmpty,
      reason: '关闭气泡后不应为了计数预取段评',
    );
    expect(find.byType(ReaderParagraphBubble), findsNothing);

    // 打开工具栏 → 点「评论」：这是唯一一次按需请求 idea 列表。
    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('评论'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(
      transport.calls.where(
        (call) => call.contains('/chapters/') && call.contains('/reviews'),
      ),
      isNotEmpty,
    );
    expect(find.textContaining('条评论'), findsOneWidget);
  });

  /// P1-3 回归：段评异步到达触发的第二遍分页只重测带气泡的段。
  ///
  /// fake 后端首章 9 段、段评给了 3 个段的计数；修复前第二遍会把 9 段全部重测，
  /// 有段落测量缓存后只应重测这 3 段。
  testWidgets('阅读页-段评到达的第二遍分页只重测带气泡的段', (tester) async {
    reader_pagination.ReaderPagination.debugResetCounters();
    addTearDown(reader_pagination.ReaderPagination.debugResetCounters);
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    expect(
      reader_pagination.ReaderPagination.debugBuildCount,
      2,
      reason: '首章分页两次：正文到达一次、段评计数到达一次',
    );
    expect(
      reader_pagination.ReaderPagination.debugLastMeasuredParagraphs,
      3,
      reason: '第二遍只重测 3 个带气泡的段（fake 数据共 9 段），其余命中段落缓存',
    );
  });

  /// P1-3 回归：段评结果到达但计数全 0 时，值相等不应让已算好的整章分页作废；
  /// 切章也只新增一次分页（新章的段评结果同样不应触发第二遍）。
  testWidgets('阅读页-段评计数全 0 时到达后不二次分页，切章只新增一次', (tester) async {
    reader_pagination.ReaderPagination.debugResetCounters();
    addTearDown(reader_pagination.ReaderPagination.debugResetCounters);
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: _ZeroCountIdeasTransport(),
    );
    expect(
      reader_pagination.ReaderPagination.debugBuildCount,
      1,
      reason: '段评计数全 0（bubbleCounts 值相等）不应让首章分页作废重排',
    );

    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    await container
        .read(
          readerSessionProvider(const ReaderArgs(bookId: '1', bookTitle: '剑来'))
              .notifier,
        )
        .nextChapter();
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(
      reader_pagination.ReaderPagination.debugBuildCount,
      2,
      reason: '切章只新增一次分页；新章的段评计数同样不应触发第二遍',
    );
  });

  /// P1-4 回归：字号滑块拖动中只更新本地预览，松手才提交 provider（一次重排 +
  /// 一次落盘）。修复前每个 tick 都会让整章分页作废并把 7 个 key 写一遍。
  testWidgets('阅读页-字号拖动中只预览，松手才提交一次', (tester) async {
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final before = container.read(readerSettingsProvider).fontSize;
    var commits = 0;
    final subscription = container.listen(readerSettingsProvider, (
      previous,
      next,
    ) {
      if (previous?.fontSize != next.fontSize) commits++;
    });
    addTearDown(subscription.close);
    final prefs = await SharedPreferences.getInstance();

    await tester.tapAt(const Offset(195, 420));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    final fontSlider = find.byType(Slider).first;
    final gesture = await tester.startGesture(tester.getCenter(fontSlider));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();

    expect(
      tester.widget<Slider>(fontSlider).value,
      isNot(before),
      reason: '拖动中滑块要跟手（本地预览值）',
    );
    expect(
      container.read(readerSettingsProvider).fontSize,
      before,
      reason: '拖动中不能提交 provider，否则每个 tick 都会整章重排',
    );
    expect(commits, 0, reason: '拖动中 provider 一次都不该变');
    expect(prefs.getDouble('reader_font_size_v1'), isNull, reason: '拖动中不落盘');

    await gesture.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 50));

    final committed = container.read(readerSettingsProvider).fontSize;
    expect(committed, isNot(before), reason: '松手后字号应已提交');
    expect(commits, 1, reason: '一次拖动只提交一次（一次重排）');
    expect(
      prefs.getDouble('reader_font_size_v1'),
      committed,
      reason: '松手才落盘一次，且落的是提交值',
    );
  });

  /// P2 回归：关掉「对话高亮」后分页跳过对话扫描/矩形测量；开关切换要重排
  /// 一次（`_PaginationKey` 含该开关），但段落测量缓存命中，重排代价很小。
  testWidgets('阅读页-切对话高亮开关重排一次且关闭后不测对话矩形', (tester) async {
    reader_pagination.ReaderPagination.debugResetCounters();
    addTearDown(reader_pagination.ReaderPagination.debugResetCounters);
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: _DialogueTextTransport(),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    // 首章分页两次：正文到达 + 段评计数到达。
    final buildsBefore = reader_pagination.ReaderPagination.debugBuildCount;
    final dialogueBefore =
        reader_pagination.ReaderPagination.debugDialogueMeasureCount;
    expect(buildsBefore, 2);
    expect(dialogueBefore, greaterThan(0), reason: '开着高亮时要测对话矩形');
    expect(
      find.byKey(const ValueKey('reader-dialogue-highlight')),
      findsWidgets,
    );

    container
        .read(readerSettingsProvider.notifier)
        .setShowDialogueHighlight(false);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(
      reader_pagination.ReaderPagination.debugBuildCount,
      buildsBefore + 1,
      reason: '开关进 _PaginationKey：切换要重排一次',
    );
    expect(
      reader_pagination.ReaderPagination.debugDialogueMeasureCount,
      dialogueBefore,
      reason: '关闭高亮后不应再做 getBoxesForSelection',
    );
    expect(
      find.byKey(const ValueKey('reader-dialogue-highlight')),
      findsNothing,
    );
    expect(
      reader_pagination.ReaderPagination.debugLastMeasuredParagraphs,
      2,
      reason: 'warm 缓存：只有 2 个原本带对话的段需要重测（ranges 从有到无）',
    );

    container
        .read(readerSettingsProvider.notifier)
        .setShowDialogueHighlight(true);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(
      reader_pagination.ReaderPagination.debugBuildCount,
      buildsBefore + 2,
      reason: '再打开要再重排一次',
    );
    expect(
      reader_pagination.ReaderPagination.debugDialogueMeasureCount,
      dialogueBefore,
      reason: '重新打开时段落测量命中缓存，不必再算一遍矩形',
    );
    expect(
      find.byKey(const ValueKey('reader-dialogue-highlight')),
      findsWidgets,
    );
  });

  /// 换样式只重绘，不进分页 key：正文不重排、阅读位置不动，画笔上的 style 跟着换。
  testWidgets('阅读页-切对话高亮样式不重排正文，只换画笔', (tester) async {
    reader_pagination.ReaderPagination.debugResetCounters();
    addTearDown(reader_pagination.ReaderPagination.debugResetCounters);
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: _DialogueTextTransport(),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final buildsBefore = reader_pagination.ReaderPagination.debugBuildCount;
    expect(
      container.read(readerSettingsProvider).dialogueHighlightStyle,
      DialogueHighlightStyle.marker,
    );

    dynamic painterOf() =>
        tester
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('reader-dialogue-highlight')).first,
                )
                .painter
            as dynamic;
    expect(painterOf().style, DialogueHighlightStyle.marker);

    for (final style in [
      DialogueHighlightStyle.underline,
      DialogueHighlightStyle.wavy,
    ]) {
      container
          .read(readerSettingsProvider.notifier)
          .setDialogueHighlightStyle(style);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      expect(
        reader_pagination.ReaderPagination.debugBuildCount,
        buildsBefore,
        reason: '样式只影响绘制，不该触发重新分页',
      );
      expect(painterOf().style, style);
    }
  });

  /// 「文本」画法：不画标记层，命中的对话文字直接染成所选颜色；只改
  /// span 颜色，不触发重新分页。
  testWidgets('阅读页-文本高亮把对话文字染色且不重排', (tester) async {
    reader_pagination.ReaderPagination.debugResetCounters();
    addTearDown(reader_pagination.ReaderPagination.debugResetCounters);
    await pumpPreview(
      tester,
      const ReaderPage(
        args: ReaderArgs(bookId: '1', bookTitle: '剑来'),
      ),
      transport: _DialogueTextTransport(),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ReaderPage)),
    );
    final buildsBefore = reader_pagination.ReaderPagination.debugBuildCount;
    const picked = Color(0xFFE53935);

    container
        .read(readerSettingsProvider.notifier)
        .setDialogueHighlightColor(picked);
    container
        .read(readerSettingsProvider.notifier)
        .setDialogueHighlightStyle(DialogueHighlightStyle.text);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    expect(
      reader_pagination.ReaderPagination.debugBuildCount,
      buildsBefore,
      reason: '文本画法只换 span 颜色，不该重新分页',
    );
    expect(
      find.byKey(const ValueKey('reader-dialogue-highlight')),
      findsNothing,
      reason: '文本画法不再画荧光笔/线标记',
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.textSpan is TextSpan &&
            _containsSpanColor(widget.textSpan! as TextSpan, picked),
      ),
      findsWidgets,
      reason: '命中的对话文字应渲染成所选颜色',
    );
  });
}

/// 递归判断 span 树里是否有用指定颜色渲染的文字（文本高亮回归用）。
bool _containsSpanColor(TextSpan span, Color color) {
  if (span.style?.color == color) return true;
  for (final child in span.children ?? const <InlineSpan>[]) {
    if (child is TextSpan && _containsSpanColor(child, color)) return true;
  }
  return false;
}

/// 底部常驻信息条里的页码文案（`n/m`）。
String _pageIndicator(WidgetTester tester) {
  return tester
      .widgetList<Text>(find.byType(Text))
      .map((text) => text.data ?? '')
      .firstWhere(
        (data) => RegExp(r'^\d+/\d+$').hasMatch(data),
        orElse: () => '',
      );
}

/// 只用于「点缓存小说」用例的内存离线区：stats/缺口立即返回，不碰真实磁盘。
class _DownloadingBookStore extends OfflineBookStore {
  _DownloadingBookStore()
    : super(paths: OfflinePaths(rootDirectory: unsupportedDirectory));

  final Map<String, OfflineBook> _books = <String, OfflineBook>{};

  /// 只写内存：真实 store 会落到 path_provider 目录，widget 测试里不会完成。
  @override
  Future<void> begin(OfflineBook book) async {
    _books[book.bookId] = book;
  }

  @override
  Future<OfflineBook?> read(String bookId) async => _books[bookId];

  @override
  Future<ChapterContent?> readChapter(String bookId, String chapterId) async =>
      null;

  /// 全部章节都还没下：下载器会从头开始，任务进入 running。
  @override
  Future<List<String>> missingChapterIds(
    String bookId,
    List<Chapter> chapters,
  ) async => [for (final chapter in chapters) chapter.id];

  @override
  Future<void> cleanupPartFiles() async {}

  @override
  Future<OfflineStats> stats() async => OfflineStats(
    count: _books.length,
    bytes: 0,
    capBytes: OfflineBookStore.novelCapBytes,
  );
}

/// 卡住第一批正文的假网络：下载停在「进行中」，可以稳定断言「缓存中」。
///
/// 不用 Future.delayed：widget 测试结束时未完成的定时器会直接失败。
class _GatedOfflineNetwork implements OfflineNetwork {
  final Completer<void> _gate = Completer<void>();

  @override
  Future<Map<String, ChapterContent>> chaptersBatch(
    List<Chapter> chapters, {
    Duration timeout = const Duration(seconds: 40),
  }) async {
    await _gate.future;
    return const {};
  }

  @override
  Future<ChapterContent> chapter(String chapterId, {String title = ''}) async =>
      throw UnimplementedError('批量接口已覆盖，用例不需要单章回退');

  @override
  Future<VideoSource> videoSource(String episodeId, {int? maxHeight}) async =>
      throw UnimplementedError('小说下载不取视频流');

  @override
  Future<OfflineVideoStream> openVideoStream(String url) async =>
      throw UnimplementedError('小说下载不取视频流');
}

/// 段评计数全为 0 的假网络：idea list 返回「有桶但 count=0」。
///
/// 阅读页按值比较分页 key：这种结果与「无段评」在排版上等价，不能触发第二遍
/// 整章分页（修复前按对象身份比较，新实例会让分页作废）。
class _ZeroCountIdeasTransport extends FakePreviewTransport {
  @override
  Future<BackendResponse> send(
    String method,
    String path, {
    String? query,
    Uint8List? body,
    Duration timeout = BackendTransport.defaultTimeout,
  }) async {
    if (path.contains('/chapters/') && path.endsWith('/reviews')) {
      return BackendResponse(
        200,
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'code': 0,
              'data': {
                'item_version': 'v-zero',
                'data': {
                  '0': {'count': 0},
                  '10000': {'count': 0},
                },
              },
            }),
          ),
        ),
        'application/json',
      );
    }
    return super.send(method, path, query: query, body: body, timeout: timeout);
  }
}

/// 正文带对话引号的假网络：验证「对话高亮」开关对分页测量的影响。
///
/// 首章 3 段，其中 0/2 段有对话内容；段评计数沿用 FakePreviewTransport。
class _DialogueTextTransport extends FakePreviewTransport {
  @override
  Future<BackendResponse> send(
    String method,
    String path, {
    String? query,
    Uint8List? body,
    Duration timeout = BackendTransport.defaultTimeout,
  }) async {
    if (path.contains('/chapters/') && !path.endsWith('/reviews')) {
      return BackendResponse(
        200,
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'code': 0,
              'data': {
                'content_decrypted': true,
                'title': '第一章',
                'content': [
                  '<p idx="0">他说：“走吧，天快黑了。”</p>',
                  '<p idx="1">这一段没有对话。</p>',
                  '<p idx="2">“第二段对话”后面还有字。</p>',
                ].join(),
              },
            }),
          ),
        ),
        'application/json',
      );
    }
    return super.send(method, path, query: query, body: body, timeout: timeout);
  }
}

/// 目录里放一个超长章节名：验证底栏左侧宽度上限从 50% 放宽到 80%。
///
/// 正文/段评沿用 [FakePreviewTransport]，只替换目录，保证页码仍是真实分页结果。
class _LongChapterTitleTransport extends FakePreviewTransport {
  _LongChapterTitleTransport({required this.longTitle});

  final String longTitle;

  @override
  Future<BackendResponse> send(
    String method,
    String path, {
    String? query,
    Uint8List? body,
    Duration timeout = BackendTransport.defaultTimeout,
  }) async {
    if (path.endsWith('/directory')) {
      return BackendResponse(
        200,
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'code': 0,
              'data': {
                'item_data_list': [
                  for (var i = 1; i <= 3; i++)
                    {
                      'item_id': 'c$i',
                      'title': longTitle,
                      'volume_name': '第一卷',
                    },
                ],
              },
            }),
          ),
        ),
        'application/json',
      );
    }
    return super.send(method, path, query: query, body: body, timeout: timeout);
  }
}

/// 预览用：直接给出一个已落盘的背景图路径，不碰 SharedPreferences / 相册。
class _FakeReaderBackground extends ReaderBackgroundController {
  _FakeReaderBackground(this.path);

  final String path;

  @override
  ReaderBackground build() => ReaderBackground(filePath: path, active: true);

  /// UI 测试只关心动作接线；不在这里跑 prefs/删文件的真实 IO
  /// （widget test 的 fake async 会卡住）。
  @override
  Future<void> activate() async {
    state = ReaderBackground(filePath: state.filePath, active: true);
  }

  @override
  Future<void> deactivate() async {
    state = ReaderBackground(filePath: state.filePath, active: false);
  }

  @override
  Future<void> clear() async {
    state = const ReaderBackground();
  }
}
