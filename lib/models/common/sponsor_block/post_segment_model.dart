import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';

class PostSegmentModel {
  PostSegmentModel({
    required this.segment,
    required this.category,
    required this.actionType,
    this.aigcKind = .overall,
  });
  Pair<double, double> segment;
  SegmentType category;
  ActionType actionType;

  /// 类别是 AIGC 时具体是哪一项
  AigcKind aigcKind;

  String get apiCategory => category.apiName(aigcKind);
}
