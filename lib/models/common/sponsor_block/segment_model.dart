import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:PiliPlus/pages/sponsor_block/block_mixin.dart';
import 'package:PiliPlus/utils/skip_rules/types.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

class SegmentModel implements Comparable<SegmentModel> {
  SegmentModel({
    required this.id,
    required this.uuid,
    required this.category,
    required this.segmentType,
    required this.actionType,
    required this.segment,
    required this.skipType,
    this.isShort = false,
  });

  /// 在这个视频里唯一。番剧自带的片段没有 [uuid]，不能拿它区分
  final String id;
  final String uuid;

  /// 服务器上的类别名，见 [SegmentType.tryParse]
  final String category;
  final SegmentType segmentType;
  final ActionType actionType;
  final (int, int) segment;
  final SkipType skipType;

  /// 短于「最短片段时长」，只在进度条上显示
  final bool isShort;

  /// 「跳过一次」的片段已经处理过
  bool hasSkipped = false;

  /// 整个视频的标签，不是片段
  bool get isFull => actionType == .full || segment == const (0, 0);

  bool get isPoi => actionType == .poi || segmentType == .poi_highlight;

  factory SegmentModel.fromItemModel(
    SegmentItemModel model,
    BlockConfigMixin? config, {
    int index = 0,
  }) {
    final segmentType = SegmentType.tryParse(model.category)!;
    final segment = (model.segment[0], model.segment[1]);
    return SegmentModel(
      id: model.uuid.isEmpty ? '#$index' : model.uuid,
      uuid: model.uuid,
      category: model.category,
      segmentType: segmentType,
      actionType: .tryParse(model.actionType),
      segment: segment,
      skipType: config != null
          ? config.blockSettings[segmentType.index].second
          : Pref.pgcSkipType,
      isShort:
          config != null && !segment.isEq && segment.length < config.blockLimit,
    );
  }

  /// 交给规则引擎的处理方式
  SkipPolicy get policy {
    if (isShort) return .ignore;
    return switch (skipType) {
      .alwaysSkip => .auto,
      // 精彩时刻一打开视频就跳走太突然，只有选「总是跳过」才自动
      .skipOnce => isPoi ? .manual : .auto,
      .skipManually => .manual,
      .showOnly => .mark,
      .disable => .ignore,
    };
  }

  RuleSegment toRule({bool hidden = false}) => RuleSegment(
    id: id,
    start: segment.$1 / 1000,
    end: segment.$2 / 1000,
    policy: policy,
    action: isFull
        ? .full
        : isPoi
        ? .poi
        : actionType == .mute
        ? .mute
        : .skip,
    category: category,
    hidden: hidden,
    onceDone: hasSkipped && (skipType == .skipOnce || isPoi),
  );

  @override
  int compareTo(SegmentModel other) => segment.$1.compareTo(other.segment.$1);
}

extension IntRecordExt on (int, int) {
  bool get isEq => $1 == $2;
  int get length => $2 - $1;
  bool contains(num other) => $1 <= other && other < $2;
}
