import 'package:PiliPlus/models/common/enum_with_label.dart';

/// 弹幕里写了时间（例如「空降 7:40」）时怎么做
enum DanmakuSkipMode implements EnumWithLabel {
  off('关闭'),
  manual('显示跳转按钮'),
  auto('自动跳转'),
  ;

  @override
  final String label;
  const DanmakuSkipMode(this.label);
}
