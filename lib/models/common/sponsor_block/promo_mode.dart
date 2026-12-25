import 'package:PiliPlus/models/common/enum_with_label.dart';

/// 动态、评论命中推广关键词时怎么做
enum PromoMode implements EnumWithLabel {
  off('关闭'),
  mark('标记'),
  hide('隐藏'),
  ;

  @override
  final String label;
  const PromoMode(this.label);
}
