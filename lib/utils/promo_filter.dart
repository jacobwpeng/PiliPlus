import 'package:PiliPlus/models/common/sponsor_block/promo_mode.dart';
import 'package:PiliPlus/utils/skip_rules/promo_rules.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

/// 动态和评论里的推广识别。设置改了以后调用 [reload]
abstract final class PromoFilter {
  static PromoMode dynMode = Pref.promoDynMode;
  static PromoMode replyMode = Pref.promoReplyMode;

  static PromoMatcher _matcher = _create();
  static Set<int> _whitelist = _whitelistedMids();

  static PromoMatcher _create() => PromoMatcher(
    disabled: Pref.promoDisabledRules.toSet(),
    custom: Pref.promoCustomRules,
    threshold: Pref.promoThreshold,
  );

  /// 空降助手白名单里的 UP 主，他们的动态和评论也不识别
  static Set<int> _whitelistedMids() => {
    for (final rule in Pref.blockUploaderRules)
      if (rule.whitelisted) rule.mid,
  };

  static void reload() {
    dynMode = Pref.promoDynMode;
    replyMode = Pref.promoReplyMode;
    _matcher = _create();
    _whitelist = _whitelistedMids();
  }

  /// 命中的关键词，没有命中时为空
  static Set<String> match(String text, {int? mid}) =>
      mid != null && _whitelist.contains(mid) ? const {} : _matcher.match(text);
}
