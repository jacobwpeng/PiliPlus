import 'dart:async';
import 'dart:typed_data';

import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/pages/sponsor_block/skip_card.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _Config with BlockConfigMixin {}

class _Controller extends GetxController with BlockMixin {
  final _positions = StreamController<Duration>.broadcast(sync: true);
  final seeks = <double>[];

  Duration _position = .zero;

  @override
  final BlockConfigMixin blockConfig = _Config();
  @override
  final RxString videoLabel = ''.obs;
  @override
  int? uploaderMid = 1;
  @override
  bool isUgc = true;
  @override
  double skipRate = 1;
  @override
  bool skipMuted = false;

  @override
  Player? get player => null;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration>? get bufferStream => null;
  @override
  bool get autoPlay => true;
  @override
  bool get preInitPlayer => false;
  @override
  int? get timeLength => 600 * 1000;
  @override
  int get currPosInMilliseconds => _position.inMilliseconds;
  @override
  bool get skipPaused => false;
  @override
  bool get hasSkipCards => true;
  @override
  void skipSetRate(double rate) => skipRate = rate;
  @override
  void skipSetMuted(bool muted) => skipMuted = muted;

  @override
  Future<void>? onSeek(Duration duration) async {
    seeks.add(duration.inMilliseconds / 1000);
    _position = duration;
  }

  SegmentModel segment(String uuid) => SegmentModel.fromItemModel(
    _item(uuid, uuid == 'A' ? 10 : 40, uuid == 'A' ? 20 : 50),
    blockConfig,
  );

  void at(double seconds) {
    _position = Duration(milliseconds: (seconds * 1000).round());
    _positions.add(_position);
  }

  /// 报告当前位置，跳转后用
  void report() => _positions.add(_position);

  @override
  Widget buildItem(Object item, Animation<double> animation) => switch (item) {
    SkipCard() => TextButton(
      onPressed: () => onTapCard(item),
      child: item is SegmentCard ? Obx(() => Text(item.text)) : Text(item.text),
    ),
    _ => const SizedBox.shrink(),
  };
}

SegmentItemModel _item(
  String uuid,
  double start,
  double end, {
  String category = 'sponsor',
  String action = 'skip',
}) => SegmentItemModel(
  uuid: uuid,
  category: category,
  actionType: action,
  segment: [(start * 1000).round(), (end * 1000).round()],
  videoDuration: 600 * 1000,
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 放在内存里：testWidgets 的假时间里写不了文件，会一直等
    GStorage.setting = await Hive.openBox<dynamic>(
      'setting',
      bytes: Uint8List(0),
    );
  });

  tearDownAll(Hive.close);

  late Map<String, Object> settings;
  setUp(() => settings = {SettingBoxKey.enableSponsorBlock: true});

  void skipType(SegmentType type, SkipType value) =>
      settings[SettingBoxKey.blockSettings] = [
        for (final e in SegmentType.values)
          (e == type ? value : SkipType.skipOnce).index,
      ];

  Future<_Controller> open(
    WidgetTester tester,
    List<SegmentItemModel> segments, {
    int? mid = 1,
  }) async {
    await GStorage.setting.clear();
    await GStorage.setting.putAll(settings);
    final controller = _Controller()..uploaderMid = mid;
    addTearDown(controller.onClose);
    await tester.pumpWidget(
      MaterialApp(
        builder: FlutterSmartDialog.init(),
        home: Material(
          child: AnimatedList(
            key: controller.listKey,
            itemBuilder: (context, index, animation) =>
                controller.buildItem(controller.listData[index], animation),
          ),
        ),
      ),
    );
    controller.handleSBData(segments);
    if (controller.blockListener == null) await controller.initSkip();
    await tester.pump();
    return controller;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('默认：跳过一次，给出撤销，再进来改为手动', (tester) async {
    final c = await open(tester, [_item('A', 10, 20)]);
    c
      ..at(9)
      ..at(10);
    expect(c.seeks, [20]);
    c.report();
    await settle(tester);
    expect(find.text('已跳过赞助 · 撤销'), findsOneWidget);
    expect(Pref.blockSkipCount, 1);
    expect(Pref.blockSavedSeconds, 10);

    await tester.tap(find.text('已跳过赞助 · 撤销'));
    expect(c.seeks, [20, 10]);
    c.report();
    await settle(tester);
    c.at(11);
    expect(c.seeks, [20, 10]);

    // 拖走再回来
    c
      ..at(50)
      ..at(12);
    await settle(tester);
    expect(c.seeks, [20, 10]);
    await tester.tap(find.text('跳过: 赞助'));
    expect(c.seeks, [20, 10, 20]);
    c.resetBlock();
    await tester.pumpAndSettle();
  });

  testWidgets('总是跳过：每次进来都跳', (tester) async {
    skipType(.sponsor, .alwaysSkip);
    final c = await open(tester, [_item('A', 10, 20)]);
    c
      ..at(10)
      ..report()
      ..at(50)
      ..at(12);
    expect(c.seeks, [20, 20]);
    c.resetBlock();
    await tester.pumpAndSettle();
  });

  testWidgets('卡片过几秒消失，快捷键仍按最新的卡片处理', (tester) async {
    skipType(.sponsor, .skipManually);
    final c = await open(tester, [_item('A', 10, 60)]);
    c.at(12);
    await settle(tester);
    expect(find.text('跳过: 赞助'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(c.listData, isEmpty);
    expect(c.onSkipShortcut(), isFalse);
    // 同一次经过里不再冒出来
    c.at(13);
    expect(c.listData, isEmpty);

    c
      ..at(100)
      ..at(15);
    expect(c.listData, hasLength(1));
    expect(c.onSkipShortcut(), isTrue);
    expect(c.seeks, [60]);
    c.resetBlock();
    await tester.pumpAndSettle();
  });

  testWidgets('仅显示和太短的片段只在进度条上', (tester) async {
    skipType(.intro, .showOnly);
    settings[SettingBoxKey.blockLimit] = 5.0;
    final c = await open(tester, [
      _item('A', 10, 12),
      _item('B', 20, 40, category: 'intro'),
    ]);
    c
      ..at(11)
      ..at(25);
    expect(c.seeks, isEmpty);
    expect(c.listData, isEmpty);
    expect(c.segmentProgressList, hasLength(2));
  });

  testWidgets('静音片段只静音', (tester) async {
    final c = await open(tester, [_item('M', 10, 12, action: 'mute')]);
    c.at(10);
    await settle(tester);
    expect(c.skipMuted, isTrue);
    expect(c.seeks, isEmpty);
    expect(find.text('已静音: 赞助 · 取消'), findsOneWidget);
    c
      ..at(11)
      ..at(12);
    await tester.pumpAndSettle();
    expect(c.skipMuted, isFalse);
    expect(c.listData, isEmpty);
  });

  testWidgets('快进：换视频时恢复倍速', (tester) async {
    settings[SettingBoxKey.blockSpeedUp] = true;
    final c = await open(tester, [_item('A', 10, 60)]);
    c.at(10);
    await settle(tester);
    expect(c.skipRate, 4);
    expect(find.text('快进中: 赞助 · 跳过'), findsOneWidget);
    c.resetBlock();
    expect(c.skipRate, 1);
    expect(c.listData, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('精彩时刻默认给按钮，不自动跳走', (tester) async {
    final c = await open(tester, [
      _item('P', 90, 90, category: 'poi_highlight', action: 'poi'),
    ]);
    c.at(1);
    await settle(tester);
    expect(c.seeks, isEmpty);
    await tester.tap(find.text('精彩时刻 01:30'));
    expect(c.seeks, [90]);
    c.report();
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('精彩时刻设为自动时只跳一次', (tester) async {
    skipType(.poi_highlight, .alwaysSkip);
    final c = await open(tester, [
      _item('P', 90, 90, category: 'poi_highlight', action: 'poi'),
    ]);
    c
      ..at(1)
      ..report()
      ..at(5)
      ..at(6);
    expect(c.seeks, [90]);
    c.resetBlock();
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('整个视频的标签不跳，AIGC 显示具体哪一项', (tester) async {
    final c = await open(tester, [
      _item('F', 0, 0, action: 'full'),
      _item('G', 0, 0, category: 'aigc_voiceover', action: 'full'),
      _item('X', 1, 2, category: 'something_new'),
    ]);
    expect(c.videoLabel.value, '赞助/恰饭/AIGC配音');
    c
      ..at(0)
      ..at(1);
    expect(c.seeks, isEmpty);
  });

  group('UP 主规则', () {
    testWidgets('白名单里的不跳，信息没加载时先等着', (tester) async {
      settings[SettingBoxKey.blockUploaderRules] = [
        {'mid': 7, 'whitelisted': true},
      ];
      final c = await open(tester, [_item('A', 10, 20)], mid: null);
      expect(c.getFirstSegment(), isNull);
      c.at(10);
      expect(c.seeks, isEmpty);
      c
        ..uploaderMid = 7
        ..at(11);
      expect(c.seeks, isEmpty);
      c
        ..uploaderMid = 8
        ..at(12);
      expect(c.seeks, [20]);
      c.resetBlock();
      await tester.pumpAndSettle();
    });

    testWidgets('没有片段也跳过固定片头，拖回去不再跳', (tester) async {
      settings[SettingBoxKey.blockUploaderRules] = [
        {'mid': 1, 'introSeconds': 15},
      ];
      final c = await open(tester, []);
      c.at(0.2);
      expect(c.seeks, [15]);
      c.report();
      await settle(tester);
      expect(find.text('已跳过片头 · 撤销'), findsOneWidget);
      c
        ..at(100)
        ..at(3);
      expect(c.seeks, [15]);
      c.resetBlock();
      await tester.pumpAndSettle();
    });
  });

  testWidgets('不自动处理的片段，在列表里点「跳过」仍然有效', (tester) async {
    settings[SettingBoxKey.blockUploaderRules] = [
      {'mid': 1, 'whitelisted': true},
    ];
    settings[SettingBoxKey.blockHidden] = ['B'];
    final c = await open(tester, [_item('A', 10, 20), _item('B', 40, 50)]);
    c.at(12);
    expect(c.seeks, isEmpty);
    await c.onSkip(c.segment('A'));
    expect(c.seeks, [20]);
    c
      ..report()
      ..uploaderMid = 2
      ..at(42);
    expect(c.seeks, [20]);
    await c.onSkip(c.segment('B'));
    expect(c.seeks, [20, 50]);
    c.resetBlock();
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('从头打开时直接从开头的片段后面播', (tester) async {
    final c = await open(tester, [
      _item('A', 0, 10),
      _item('B', 10, 15, category: 'intro'),
      _item('C', 30, 40),
    ]);
    expect(c.getFirstSegment(), const Duration(seconds: 15));
    c.at(15);
    await settle(tester);
    expect(c.seeks, isEmpty);
    expect(c.listData, hasLength(2));
    c.resetBlock();
    expect(c.getFirstSegment(), isNull);
    await tester.pumpAndSettle();
  });

  group('弹幕空降', () {
    testWidgets('默认关闭', (tester) async {
      final c = await open(tester, []);
      c.onDanmakuShown('空降 7:40');
      expect(c.listData, isEmpty);
    });

    testWidgets('给出按钮，跳过去后可以返回，同一时间只提示一次', (tester) async {
      settings[SettingBoxKey.blockDmSkip] = 1;
      final c = await open(tester, []);
      await c.onSeek(const Duration(seconds: 30));
      c
        ..onDanmakuShown('哈哈哈')
        ..onDanmakuShown('0:20') // 已经过了
        ..onDanmakuShown('99:59') // 超过视频长度
        ..onDanmakuShown('空降 7:40')
        ..onDanmakuShown('7分40秒');
      await settle(tester);
      expect(c.listData, hasLength(1));
      await tester.tap(find.text('弹幕空降 07:40'));
      await settle(tester);
      expect(c.seeks.last, 460);
      await tester.tap(find.text('返回 00:30'));
      expect(c.seeks.last, 30);
      await tester.pumpAndSettle(const Duration(seconds: 3));
    });

    testWidgets('同时出现很多时间也只给一个，相近的算同一个', (tester) async {
      settings[SettingBoxKey.blockDmSkip] = 1;
      final c = await open(tester, []);
      c
        ..onDanmakuShown('空降 1:36')
        ..onDanmakuShown('跳伞 1:05')
        ..onDanmakuShown('空降 2:03');
      expect(c.listData, hasLength(1));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(c.listData, isEmpty);
      c.onDanmakuShown('空降 1:37');
      expect(c.listData, isEmpty);
      c.onDanmakuShown('空降 2:03');
      expect(c.listData, hasLength(1));
      c.resetBlock();
      await tester.pumpAndSettle();
    });

    testWidgets('自动：不连着跳，返回后改为给按钮', (tester) async {
      settings[SettingBoxKey.blockDmSkip] = 2;
      final c = await open(tester, []);
      c
        ..onDanmakuShown('空降 1:36')
        ..onDanmakuShown('空降 3:00');
      expect(c.seeks, [96]);
      await settle(tester);
      await tester.tap(find.text('返回 00:00'));
      expect(c.seeks, [96, 0]);
      c.onDanmakuShown('空降 3:00');
      expect(c.seeks, [96, 0]);
      await settle(tester);
      expect(find.text('弹幕空降 03:00'), findsOneWidget);
      c.resetBlock();
      await tester.pumpAndSettle(const Duration(seconds: 3));
    });

    testWidgets('附近有标注的片段时不管', (tester) async {
      settings[SettingBoxKey.blockDmSkip] = 2;
      final c = await open(tester, [_item('A', 33, 60)]);
      await c.onSeek(const Duration(seconds: 30));
      c.onDanmakuShown('空降 1:00');
      expect(c.seeks, [30]);
    });
  });

  test('以前保存的设置里没有新类别时，保留原来的', () async {
    await GStorage.setting.clear();
    final old = SegmentType.values.length - 1;
    await GStorage.setting.putAll({
      SettingBoxKey.blockColor: List.filled(old, '123456'),
      SettingBoxKey.blockSettings: List.filled(old, SkipType.disable.index),
    });
    expect(Pref.blockColor.take(old).toSet(), {const Color(0xFF123456)});
    expect(Pref.blockColor.last, SegmentType.aigc.color);
    expect(Pref.blockSettings.first.second, SkipType.disable);
    expect(Pref.blockSettings.last.second, SkipType.skipOnce);
  });
}
