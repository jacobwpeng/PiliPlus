import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/utils/duration_utils.dart';
import 'package:PiliPlus/utils/skip_rules/engine.dart';
import 'package:get/get.dart';

/// 播放器左侧的提示卡片
sealed class SkipCard {
  String get text;
}

/// 一个片段的卡片，阶段变化时原地更新
class SegmentCard extends SkipCard {
  SegmentCard(this.id, this.title, RuleCard card, {required this.speedUp})
    : card = card.obs;

  final String id;
  final String title;

  /// 用快进代替跳过
  final bool speedUp;
  final Rx<RuleCard> card;

  CardPhase get phase => card.value.phase;

  @override
  String get text => switch (phase) {
    .preview when card.value.automatic =>
      '即将${speedUp ? '快进' : '跳过'}$title · 取消',
    .preview => '不处理$title · 恢复',
    .pending || .speedPaused => '跳过: $title',
    .speeding => '快进中: $title · 跳过',
    .muted => '已静音: $title · 取消',
    .completed => '已${speedUp ? '快进' : '跳过'}$title · 撤销',
  };

  CommandEvent get action =>
      primaryAction(id, phase: phase, automatic: card.value.automatic);
}

/// 跳到精彩时刻
class PoiCard extends SkipCard {
  PoiCard(this.segment);

  final SegmentModel segment;

  @override
  String get text =>
      '精彩时刻 ${DurationUtils.formatDuration(segment.segment.$2 ~/ 1000)}';
}

/// 跳到弹幕里写的时间，或者跳完以后返回
class JumpCard extends SkipCard {
  JumpCard(this.target, {this.isBack = false});

  /// 秒
  final double target;
  final bool isBack;

  @override
  String get text =>
      '${isBack ? '返回' : '弹幕空降'} ${DurationUtils.formatDuration(target.round())}';
}
